#!/usr/bin/env bash
# Throwaway for spoonjoy-apple#869: builds app/ at a release's commit, signs in to a disposable QA account and tries the
# faults of #776 and #818 as a person would. Runs only on a GitHub-hosted Mac.
set -uo pipefail
[[ "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || { echo "Only for a GitHub-hosted Mac"; exit 1; }
root="${GITHUB_WORKSPACE:?}"; t="${RUNNER_TEMP:?}"; out="$t/out"; dd="$t/dd"; see="$t/see"; qa="$root/probe-src/probe/qa.py"
accounts="$t/private/accounts.json"; keep="$t/private/session.json"; aside="$t/private/aside"
app="$dd/Build/Products/BootstrapDebug/Spoonjoy.app"
data="$HOME/Library/Containers/app.spoonjoy/Data/Library/Application Support/Spoonjoy"
session="$data/debug-auth-session.json"; cache="$data/native-durable-cache.json"
mkdir -p "$out" "$aside"; chmod 700 "$t/private"

tools() {
  swiftc -O "$root/probe-src/probe/see.swift" -o "$see" || exit 1
  local c="$t/IndexReader.app/Contents"; mkdir -p "$c/MacOS"
  swiftc -O "$root/probe-src/probe/index.swift" -o "$c/MacOS/IndexReader" || exit 1
  cat > "$c/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>app.spoonjoy</string><key>CFBundleExecutable</key><string>IndexReader</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>
EOF
  codesign --force -s - "$t/IndexReader.app"
  "$see" trusted || { echo "::error::no Accessibility, so nothing could be pressed"; exit 1; }
}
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
build() {
  { echo "Mac build $BUILD, commit $(git -C "$root/app" rev-parse HEAD)"; sw_vers; } | tee "$out/version.txt"
  tools
  (cd "$root/app" && xcodebuild -project Spoonjoy.xcodeproj -scheme "Spoonjoy macOS" -configuration BootstrapDebug \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$dd" ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO \
    CODE_SIGNING_ALLOWED=NO build > "$out/build.log" 2>&1) || { grep -E "error:|FAILED" "$out/build.log" | head -30; exit 1; }
  sign && shasum "$app/Contents/MacOS/Spoonjoy" | tee -a "$out/version.txt"
}

part() { echo; echo "== $1"; }
index() { # label, then read (the default) or plant and its domains
  : > "$t/r.txt"; open -W -n -a "$t/IndexReader.app" --stdout "$t/r.txt" --args "${2:-read}" "${3:-}"
  { echo "-- $1"; cat "$t/r.txt"; } | tee -a "$out/index.txt"
}
result() { # what was tried; the reading just made is the answer
  local n; n="$(sed -n 's/^INDEX.*: \([0-9]*\) entries, error: nil$/\1/p' "$t/r.txt")"
  echo "RESULT Mac $BUILD | $1 | ${n:-UNREAD} entries" | tee -a "$out/results.txt"
}
signed_in() { grep -q '"session"' "$session" 2>/dev/null; }
files() {
  local f
  for f in "$session" "$cache"; do if [[ -f "$f" ]]; then echo "  there: ${f##*/}"; else echo "  gone: ${f##*/}"; fi; done
  if signed_in; then echo "  its file says signed in"; else echo "  its file says signed out"; fi
}
take_away() { [[ ! -f "$1" ]] || mv -f "$1" "$aside/"; }
look() { "$see" look "$out" "$1"; }
await() {
  local end=$((SECONDS + $2))
  while (( SECONDS < end )); do "$see" has "$1" && return 0; sleep 1; done
  echo "  NOT SEEN in $2 s: $1"; return 1
}
stop() {
  osascript -e 'tell application "System Events" to tell process "Spoonjoy" to keystroke "q" using command down' > /dev/null 2>&1
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x Spoonjoy > /dev/null || return 0; sleep 1; done
  echo "  didn't quit when asked, so it was ended"; pkill -9 -x Spoonjoy; sleep 1
}
start() { open -a "$app" --env SPOONJOY_API_BASE_URL=https://spoonjoy-v2-qa.mendelow-studio.workers.dev; sleep "${1:-20}"; }
link() { open -a "$app" "$1"; sleep 6; }
sign_in() {
  await "native password sign-in" 40 || look sign-in-missing
  python3 "$qa" field "$accounts" username > "$t/private/u"; python3 "$qa" field "$accounts" password > "$t/private/p"
  "$see" type "native sign-in email or username" "$t/private/u"
  "$see" type "native sign-in password" "$t/private/p"
  "$see" press "native password sign-in"; sleep 25
}
sign_out() { "$see" key settings; await settings.signout 15; "$see" press settings.signout; sleep 2; "$see" confirm "Sign Out"; }
opened_signed_out() { # what was tried, picture name
  files; index "before opening: $1"; start; look "$2"; files; index "20 s after opening: $1"; result "$1"
}

words() {
  local name w h f
  while read -r name w h; do
    part "the recipe, $name window"; "$see" resize "$w" "$h" < /dev/null; link "spoonjoy://recipes/$recipe" < /dev/null; look "recipe-$name" < /dev/null
    part "cook mode, $name window"; link "spoonjoy://recipes/$recipe/cook" < /dev/null; look "cook-$name" < /dev/null
  done <<< $'wide 1500 900\nnarrow 900 850\ntall 1000 1040'
  for f in "$out"/recipe-*.txt "$out"/cook-*.txt; do
    echo "WORDS Mac $BUILD | ${f##*/} | Step output: $(grep -c 'Step output' "$f") | From an earlier step: $(grep -c 'From an earlier step' "$f")" | tee -a "$out/results.txt"
  done
  link "spoonjoy://recipes/$recipe"; "$see" resize 1500 900
}

spotlight() {
  local ms domains watch
  part "signed in, closed and opened again: the entries must stay"
  index "signed in"; result "signed in"; stop; start; index "signed in, opened again"; result "signed in, opened again"
  domains="$(sed -n 's/^  \(app\.spoonjoy[^ ]*\) |.*/\1/p' "$t/r.txt" | sort -u | head -20)"
  part "left behind, no cache file: the session goes while the app is closed"
  stop; cp "$session" "$keep"; take_away "$session"; take_away "$cache"
  opened_signed_out "left behind, no cache file" left-no-cache
  part "left behind, cache file there"
  stop; cp "$keep" "$session"; start 30; index "signed in again"; result "signed in again, before the next try"
  stop; cp "$session" "$keep"; take_away "$session"
  opened_signed_out "left behind, cache file there" left-with-cache
  part "Sign Out, left to finish"
  stop; cp "$keep" "$session"; start 30; look before-sign-out; index "signed in"; result "signed in, before Sign Out"
  sign_out; sleep 25; look signed-out; files; index "after Sign Out"; result "Sign Out, left to finish"
  for ms in 0 0 50 300 2000; do
    part "Sign Out, app ended $ms ms after the session went"
    sign_in; look "in-before-$ms"; index "signed in"; result "signed in, before the next try"
    "$see" killwhen "$session" "$ms" & watch=$!
    sleep 1; sign_out; wait "$watch"; sleep 2
    opened_signed_out "Sign Out, ended $ms ms after the session went" "ended-$ms"
  done
  part "Sign Out, app ended at once, and its cache file missing"
  sign_in; index "signed in"; result "signed in, before the next try"
  "$see" killwhen "$session" 0 & watch=$!
  sleep 1; sign_out; wait "$watch"; sleep 2; take_away "$cache"
  opened_signed_out "Sign Out, ended at once, no cache file" ended-no-cache
  part "entries an earlier account left, app opened signed out"
  stop; index "planting" plant "${domains:-app.spoonjoy}"$'\n'"app.spoonjoy.recipes.earlier-account"; sleep 3; take_away "$cache"
  opened_signed_out "an earlier account's entries" earlier-account
  part "entries appear while it is open and signed out, then it comes back to the front"
  index "planting" plant "app.spoonjoy.recipes.earlier-account"; sleep 3; index "planted"
  "$see" away; sleep 3; open -a "$app"; sleep 20; index "back in front"; result "back to the front, signed out"
}

walk() {
  python3 "$qa" prepare "$accounts" "$t/ids" | tee "$out/recipe.txt" || exit 1
  # shellcheck disable=SC1091
  source "$t/ids"
  part "sign in"; index "before the first start"; start
  ps -axo pid,command | grep '[S]poonjoy.app/Contents/MacOS/Spoonjoy' | tee -a "$out/version.txt"
  look first-start; ls -la "$data"; sign_in; look signed-in; files
  signed_in || { echo "::error::Sign-in did not happen, or its file can't be read"; exit 1; }
  words; spotlight; stop
  echo; cat "$out/version.txt" "$out/results.txt"
}

# On an Intel Mac without the app: do the parts that press, resize, end and search work at all?
rehearse() {
  local watch
  export BUILD=rehearsal PROBE_APP=TextEdit; tools
  index "empty"; index "planting" plant "app.spoonjoy.recipes.earlier-account"; sleep 3; index "planted"; result "planted one"
  echo hello > "$t/hello.txt"; open -a TextEdit "$t/hello.txt"; sleep 6
  "$see" resize 900 600; if "$see" has "nothing by this name"; then echo "  has is WRONG"; else echo "  has says no, rightly"; fi; look textedit
  echo '{"clientID":"x","session":{}}' > "$t/s.json"; "$see" killwhen "$t/s.json" 50 & watch=$!
  sleep 2; echo '{"clientID":"x"}' > "$t/s.json"; wait "$watch"; sleep 1
  if pgrep -x TextEdit; then echo "  TextEdit still runs: WRONG"; else echo "  TextEdit is gone, rightly"; fi
}
"$1"
