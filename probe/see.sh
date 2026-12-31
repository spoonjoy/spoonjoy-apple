#!/usr/bin/env bash
# Throwaway for spoonjoy-apple#849: builds app/ at a release's commit, signs in to a disposable QA account and tries
# the faults of #734, #750 and #770 as a person would.
set -uo pipefail
root="$GITHUB_WORKSPACE"; t="$RUNNER_TEMP"; out="$t/out"; dd="$t/dd"; see="$t/see"; qa="$root/probe-src/probe/qa.py"
accounts="$t/private/accounts.json"; export HOLD_DIR="$t/hold"; log="$out/requests.log"
mkdir -p "$out" "$t/private" "$HOLD_DIR"; chmod 700 "$t/private"
app="$dd/Build/Products/BootstrapDebug/Spoonjoy.app"

sign() { # The shipped sandbox, without the three entitlements only Apple's signing can grant.
  local ent="$t/ent.plist" k n
  cp "$root/app/Apps/Spoonjoy/macOS/SpoonjoyMac.entitlements" "$ent"
  for k in com.apple.developer.aps-environment com.apple.developer.associated-domains com.apple.developer.applesignin; do
    /usr/libexec/PlistBuddy -c "Delete :$k" "$ent"
  done
  while read -r n; do codesign --force -s - "$n"; done < <(find "$app/Contents" \( -name '*.framework' -o -name '*.dylib' \) -prune)
  while read -r n; do codesign --force -s - --entitlements "$ent" "$n"; done < <(find "$app/Contents" -name '*.appex' -prune)
  codesign --force -s - --entitlements "$ent" "$app" && codesign -d --entitlements - "$app"
}
reader() { # name, bundle id
  local c="$t/$1.app/Contents"; mkdir -p "$c/MacOS"
  swiftc -O "$root/probe-src/probe/reader.swift" -o "$c/MacOS/$1" || return 1
  cat > "$c/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>$2</string><key>CFBundleExecutable</key><string>$1</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/><key>NSRemindersFullAccessUsageDescription</key><string>Reads what the probe sent.</string></dict></plist>
EOF
  codesign --force -s - "$t/$1.app"
}
allow() { # database, service, client, client type
  sudo sqlite3 "$1" "INSERT OR REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version) VALUES ('$2','$3',$4,2,4,1);"
}
read_index() { echo "-- the app's search index"; : > "$t/r.txt"; open -W -n -a "$t/IndexReader.app" --stdout "$t/r.txt" --args spotlight; tee -a "$out/index-$1.txt" < "$t/r.txt"; }
read_reminders() { echo "-- Reminders $1"; : > "$t/r.txt"; open -W -n -a "$t/ListReader.app" --stdout "$t/r.txt" --args reminders; tee "$out/reminders-$1.txt" < "$t/r.txt"; }
spotlight() { "$see" spotlight "$out" "$1" "$2"; }
look() { "$see" look "$out" "$1"; }
quit() { pkill -x Spoonjoy; for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x Spoonjoy > /dev/null || return 0; sleep 1; done; pkill -9 -x Spoonjoy; sleep 1; }
start() { open -a "$app" --env SPOONJOY_API_BASE_URL=http://localhost:8749 --env SPOONJOY_JOURNEY_SYNC_READS=1; sleep 12; }
link() { echo "  link: $1"; open -a "$app" "$1"; sleep 5; }
part() { echo; echo "== $1"; echo "$(date -u +%H:%M:%S) == $1" >> "$log"; }
wait_log() { # text, seconds; looks only after the last == line
  local end=$((SECONDS + $2))
  while (( SECONDS < end )); do
    if awk '/ == /{text=""} {text=text "\n" $0} END{print text}' "$log" | grep -q "$1"; then echo "  saw: $1"; return 0; fi; sleep 0.3
  done
  echo "  NOT SEEN in $2 s: $1"; return 1
}
sign_in_again() { "$see" press settings.signin; sleep 4; sign_in; }
sign_in() {
  python3 "$qa" field "$accounts" username > "$t/private/u"; python3 "$qa" field "$accounts" password > "$t/private/p"
  "$see" type "native sign-in email or username" "$t/private/u"
  "$see" type "native sign-in password" "$t/private/p"
  "$see" press "native password sign-in"; sleep 15
}
front_again() { "$see" away; sleep 2; open -a "$app"; }

build() {
  { git -C "$root/app" rev-parse HEAD; sw_vers; } | tee "$out/version.txt"
  swiftc -O "$root/probe-src/probe/see.swift" -o "$see" && reader IndexReader app.spoonjoy && reader ListReader app.probe.listreader || exit 1
  if ! "$see" trusted; then
    allow "/Library/Application Support/com.apple.TCC/TCC.db" kTCCServiceAccessibility "$see" 1
    allow "/Library/Application Support/com.apple.TCC/TCC.db" kTCCServiceScreenCapture "$see" 1
    "$see" trusted || { echo "::error::no Accessibility, so nothing could be pressed"; exit 1; }
  fi
  allow "$HOME/Library/Application Support/com.apple.TCC/TCC.db" kTCCServiceReminders app.spoonjoy 0
  allow "$HOME/Library/Application Support/com.apple.TCC/TCC.db" kTCCServiceReminders app.probe.listreader 0
  sudo pkill tccd; pkill tccd
  (cd "$root/app" && xcodebuild -project Spoonjoy.xcodeproj -scheme "Spoonjoy macOS" -configuration BootstrapDebug \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$dd" ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO \
    CODE_SIGNING_ALLOWED=NO build > "$out/build.log" 2>&1) || { grep -E "error:|FAILED" "$out/build.log" | head -30; exit 1; }
  sign && shasum "$app/Contents/MacOS/Spoonjoy" | tee -a "$out/version.txt"
}

send() { # recipe id, name of the reading
  link "spoonjoy://recipes/$1"
  "$see" menu recipeDetail.actions "Send to Reminders"; sleep 4
  "$see" allow; sleep 4
  look "$2"; read_reminders "$2"
}

reminders() {
  part "Reminders: whole, brackets, large, each; sent three times"
  open -a Reminders; sleep 8; "$see" shot "$out" reminders-app-first; pkill -x Reminders
  # The app uses a list with this name by itself. These releases' own list picker opens with nothing to press on a Mac.
  : > "$t/r.txt"; open -W -n -a "$t/ListReader.app" --stdout "$t/r.txt" --args make-list; tee "$out/reminders-list.txt" < "$t/r.txt"
  for n in 1 2 3; do send "$counts" "counts-send-$n"; done
  part "Reminders: two recipes with a toe and a tablespoon of garlic; three rounds"
  for n in 1 2 3; do send "$toes1" "toes-bread-$n"; send "$toes2" "toes-soup-$n"; done
  part "Reminders: to taste"
  send "$words" words-send-1; send "$words" words-send-2
  open -a Reminders; sleep 6; "$see" shot "$out" reminders-app-last; pkill -x Reminders
}

words() {
  part "to taste: the recipe"; link "spoonjoy://recipes/$words"; look words-recipe
  part "to taste: the recipe at a bigger scale"; "$see" press recipe.serves; sleep 2; "$see" step recipe.serves.stepper; sleep 2; look words-recipe-scaled; "$see" key escape; sleep 1
  part "to taste: cook mode"; link "spoonjoy://recipes/$words/cook"; look words-cook
  part "to taste: the shopping list"; link "spoonjoy://shopping-list"; look words-shopping
}

round() { # number, kind: plain | sync-first | sync-during
  part "Sign Out $1 ($2): before"
  link "spoonjoy://shopping-list"; sleep 5; look "out-$1-signed-in"; read_index "$1-before"
  spotlight "out-$1-before-item" "quokkashop"; spotlight "out-$1-before-cook" "quokkacook"
  "$see" key settings; sleep 4; "$see" press settings.signout; sleep 2; look "out-$1-asking"
  python3 "$qa" add "$accounts" "quokkashop round $1"
  part "Sign Out $1 ($2): now"
  if [[ "$2" != plain ]]; then touch "$HOLD_DIR/revoke" "$HOLD_DIR/sync"; fi
  if [[ "$2" == sync-first ]]; then front_again; wait_log "held GET .*sync" 20; fi
  "$see" confirm "Sign Out"
  if [[ "$2" != plain ]]; then
    wait_log "held POST /oauth/revoke" 15
    if [[ "$2" == sync-during ]]; then front_again; wait_log "held GET .*sync" 15; fi
    rm -f "$HOLD_DIR/sync"; wait_log "answered GET .*sync" 15; sleep 9
    read_index "$1-waiting"
    rm -f "$HOLD_DIR/revoke"; wait_log "answered POST /oauth/revoke" 15
  fi
  sleep 12; pkill -x Safari; look "out-$1-signed-out"; read_index "$1-after"
  spotlight "out-$1-after-item" "quokkashop"; spotlight "out-$1-after-cook" "quokkacook"
}

walk() {
  : > "$log"
  python3 "$qa" prepare "$accounts" "$t/ids" | tee "$out/recipes.txt" || exit 1
  # shellcheck disable=SC1091
  source "$t/ids"
  python3 "$qa" proxy >> "$log" 2>&1 & local proxy=$!
  part "sign in"; start; ps -axo pid,command | grep '[S]poonjoy.app/Contents/MacOS/Spoonjoy' | tee -a "$out/version.txt"
  look 00-first-start; sign_in; look 01-signed-in
  words
  grep -q "sea salt" "$out/words-recipe.txt" || { echo "::error::the kitchen is still empty, so nothing below would count"; tail -40 "$log"; kill "$proxy"; exit 1; }
  reminders
  if [[ "$BUILD" != 189 ]]; then
    round 1 plain
    for n in 2 3; do sign_in_again; look "in-$n"; round "$n" sync-first; done
    for n in 4 5; do sign_in_again; look "in-$n"; round "$n" sync-during; done
  fi
  quit; kill "$proxy"; echo; cat "$out/version.txt"
}
"$1"
