#!/usr/bin/env bash
# Throwaway for spoonjoy-apple#857: opens Mac 191 and Mac 192, each built from its release's commit, and uses the
# planner as a person would.
set -uo pipefail
root="$GITHUB_WORKSPACE"; t="$RUNNER_TEMP"; see="$t/see"; qa="$root/probe-src/probe/qa.py"
accounts="$t/private/accounts.json"; export HOLD_DIR="$t/hold"
what="$1"; build="${2:-}"; out="$t/out/$build"; log="$out/requests.log"; dd="$t/dd-$build"
mkdir -p "$out" "$t/private" "$HOLD_DIR"; chmod 700 "$t/private"
app="$dd/Build/Products/BootstrapDebug/Spoonjoy.app"
who=1; [[ "$build" == 191 ]] && who=0
d0="$(date +%F)"; d1="$(date -v+1d +%F)"; d2="$(date -v+2d +%F)"; first="$(date -v-7d +%F)"; last="$(date -v+14d +%F)"
[[ "$(date +%u)" == 7 ]] && d1="$d0" # the page ends on Sunday

allow() { # database, service, client, client type
  sudo sqlite3 "$1" "INSERT OR REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version) VALUES ('$2','$3',$4,2,4,1);"
}
driver() {
  sw_vers; if swiftc -O "$root/probe-src/probe/see.swift" -o "$see"; then echo "driver: corrected"; else echo "driver: PROVEN FALLBACK"; swiftc -O "$root/probe-src/probe/see-proven.swift" -o "$see" || exit 1; fi
  if ! "$see" trusted; then
    allow "/Library/Application Support/com.apple.TCC/TCC.db" kTCCServiceAccessibility "$see" 1
    allow "/Library/Application Support/com.apple.TCC/TCC.db" kTCCServiceScreenCapture "$see" 1
    sudo pkill tccd; pkill tccd; sleep 2
    "$see" trusted || { echo "::error::no Accessibility, so nothing could be pressed"; exit 1; }
  fi
}
sign() { # The shipped sandbox, without the three entitlements only Apple's signing can grant.
  local ent="$t/ent.plist" k n
  cp "$root/app-$build/Apps/Spoonjoy/macOS/SpoonjoyMac.entitlements" "$ent"
  for k in com.apple.developer.aps-environment com.apple.developer.associated-domains com.apple.developer.applesignin; do
    /usr/libexec/PlistBuddy -c "Delete :$k" "$ent"
  done
  while read -r n; do codesign --force -s - "$n"; done < <(find "$app/Contents" \( -name '*.framework' -o -name '*.dylib' \) -prune)
  while read -r n; do codesign --force -s - --entitlements "$ent" "$n"; done < <(find "$app/Contents" -name '*.appex' -prune)
  codesign --force -s - --entitlements "$ent" "$app"
}
make_app() {
  git -C "$root/app-$build" rev-parse HEAD | tee "$out/version.txt"
  (cd "$root/app-$build" && xcodebuild -project Spoonjoy.xcodeproj -scheme "Spoonjoy macOS" -configuration BootstrapDebug \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$dd" ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO \
    CODE_SIGNING_ALLOWED=NO build > "$out/build.log" 2>&1) || { grep -E "error:|FAILED" "$out/build.log" | head -30; exit 1; }
  sign && shasum "$app/Contents/MacOS/Spoonjoy" | tee -a "$out/version.txt"
}

look() { "$see" look "$out" "$1"; }
press() { "$see" press "$@"; sleep 2; }
menu() { "$see" menu "$@"; sleep 2; }
words() { printf '%s' "$2" > "$t/words"; "$see" type "$1" "$t/words"; }
part() { echo; echo "== $1"; echo "$(date -u +%H:%M:%S) == $1" >> "$log"; }
server() { python3 "$qa" server "$accounts" "$who" "$first" "$last"; }
link() { echo "  link: $1"; open -a "$app" "$1"; sleep 5; }
online() { python3 "$qa" proxy >> "$log" 2>&1 & proxy=$!; sleep 2; curl -s -o /dev/null -w '  the way to QA: %{http_code}\n' http://localhost:8749/api/v1/plan; "$see" allow; }
offline() { kill "$proxy"; wait "$proxy" 2>/dev/null; sleep 1; curl -s -o /dev/null -w '  the way to QA: %{http_code}\n' --max-time 5 http://localhost:8749/api/v1/plan; return 0; }
quit() { pkill -x Spoonjoy; for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x Spoonjoy > /dev/null || return 0; sleep 1; done; pkill -9 -x Spoonjoy; sleep 1; }
start() {
  open -a "$app" --env SPOONJOY_API_BASE_URL=http://localhost:8749; sleep 12; "$see" allow
  ps -axo pid,command | grep '[S]poonjoy.app/Contents/MacOS/Spoonjoy' | tee -a "$out/version.txt"
}
sign_in() {
  python3 "$qa" field "$accounts" "$who" username > "$t/private/u"; python3 "$qa" field "$accounts" "$who" password > "$t/private/p"
  "$see" type "native sign-in email or username" "$t/private/u"
  "$see" type "native sign-in password" "$t/private/p"
  press "native password sign-in"; sleep 15
}
open_app() {
  : > "$log"
  python3 "$qa" prepare "$accounts" "$who" "$t/ids" || exit 1
  # shellcheck disable=SC1091
  source "$t/ids"
  part "Mac $build, first start"; online; start; look 00-first-start; sign_in; look 01-signed-in
  if grep -q "native password sign-in" "$out/01-signed-in.txt"; then
    "$see" allow; sign_in; look 01-signed-in
    ! grep -q "native password sign-in" "$out/01-signed-in.txt" || { echo "::error::couldn't sign in, so the planner wasn't tried"; exit 1; }
  fi
  if grep -q "0 recipes and" "$out/01-signed-in.txt"; then
    sleep 20; look 01-signed-in
    ! grep -q "0 recipes and" "$out/01-signed-in.txt" || { echo "::error::the recipes never reached the app, so the planner wasn't tried"; exit 1; }
  fi
}

before() {
  open_app
  part "Plan in the sidebar"; press Plan; look 02-after-plan
  part "a link to the plan"; link "spoonjoy://plan"; look 03-plan-link
  part "the recipe's More menu"; link "spoonjoy://recipes/$stew"; menu recipeDetail.actions "Plan this meal"; look 04-recipe-menu
  part "sign out"; "$see" key settings; sleep 4; press settings.signout; "$see" confirm "Sign Out"; sleep 12; look 05-signed-out
  quit; offline
}

plan() {
  # Nothing of 191's is carried over: a clean Mac's folders, and an account of its own.
  mv "$HOME/Library/Containers/app.spoonjoy" "$t/191-container" 2>/dev/null && echo "191's folder is set aside"
  open_app
  part "Plan in the sidebar"; press Plan; look 02-plan
  part "a recipe tonight, for five"; press "plan.add.$d0"; look 03-pick; press plan.pickRecipe "Bean Stew"; "$see" step plan.serves 1; look 04-form; press plan.save; sleep 6; look 05-stew; server
  part "a note tomorrow"; press "plan.add.$d1"; press Note; words plan.note.title "Quokka leftovers"; words plan.note.text "Use up the quokka rice"; look 06-note-form; press plan.save; sleep 6; look 07-note; server
  part "a recipe from its own More menu"; link "spoonjoy://recipes/$soup"; menu recipeDetail.actions "Plan this meal"; look 08-from-recipe; press plan.save; sleep 6; link "spoonjoy://plan"; look 09-soup; server
  part "shop for the week"; press plan.shop; sleep 8; look 10-shopped; press plan.openList; sleep 3; look 11-list; server
  link "spoonjoy://plan"; press plan.shop; look 12-shop-again; server
  part "move the stew to another day, as lunch"; menu plan.meal.more Move "Bean Stew"; "$see" date plan.day "$d2"; menu plan.mealType Lunch; look 13-move; press plan.move; sleep 6; look 14-moved; server
  part "remove the soup, which is on the list"; menu plan.meal.more Remove "Leek Soup"; look 15-asks; "$see" confirm Remove; sleep 6; look 16-soup-gone; server
  part "next week, and back"; press plan.nextWeek; sleep 4; look 17-next-week; press plan.thisWeek; look 18-this-week; press plan.previousWeek; sleep 4; look 19-week-before; press plan.thisWeek
  part "quit and open again"; quit; start; link "spoonjoy://plan"; sleep 4; look 20-after-relaunch
  part "open the planned stew"; press plan.meal "Bean Stew"; sleep 4; look 21-stew-page
  link "spoonjoy://plan"

  part "no connection: a recipe and a note, a move and a removal"; offline
  press "plan.add.$d1"; press plan.pickRecipe "Leek Soup"; press plan.save; sleep 3
  press "plan.add.$d0"; press Note; words plan.note.title "Quokka offline"; press plan.save; sleep 3; look 22-offline-added
  menu plan.meal.more Move "Bean Stew"; menu plan.mealType Dinner; press plan.move; sleep 3
  menu plan.meal.more Remove "Quokka leftovers"; "$see" confirm Remove; sleep 3; look 23-offline-changed; server
  part "no connection: quit and open again"; quit; start; link "spoonjoy://plan"; sleep 3; look 24-offline-relaunch
  part "the connection is back"; online; "$see" away; sleep 3; open -a "$app"; sleep 40; look 25-back-online; server
  part "quit and open again"; quit; start; link "spoonjoy://plan"; sleep 6; look 26-end; server
  quit; offline; cat "$out/version.txt"
}

case "$what" in
  driver) driver ;;
  build) make_app ;;
  before) before 2>&1 | tee "$out/walk.txt" ;;
  plan) plan 2>&1 | tee "$out/walk.txt" ;;
esac
