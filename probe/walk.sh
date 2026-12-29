# Sourced by see.sh. BUILD is 195 or 194; app/ is checked out at that release's commit.
root="${GITHUB_WORKSPACE:?}"; dd="$t/dd"; qa="$here/qa.py"; accounts="$t/private/accounts.json"; export HOLD_DIR="$t/hold"
built="$dd/Build/Products/BootstrapDebug/Spoonjoy.app"; app=/Applications/Spoonjoy.app; log="$out/requests.log"
data="$HOME/Library/Containers/app.spoonjoy/Data/Library/Application Support/Spoonjoy"; session="$data/debug-auth-session.json"
mkdir -p "$t/private" "$HOLD_DIR"; chmod 700 "$t/private"
way=http://localhost:8749
day() { date -v"+$1d" +%F; }

sign() { # The shipped sandbox, without the three entitlements only Apple's signing can grant.
  local ent="$t/ent.plist" k n
  cp "$root/app/Apps/Spoonjoy/macOS/SpoonjoyMac.entitlements" "$ent"
  for k in com.apple.developer.aps-environment com.apple.developer.associated-domains com.apple.developer.applesignin; do /usr/libexec/PlistBuddy -c "Delete :$k" "$ent"; done
  while read -r n; do codesign --force -s - "$n"; done < <(find "$built/Contents" \( -name '*.framework' -o -name '*.dylib' \) -prune)
  while read -r n; do codesign --force -s - --entitlements "$ent" "$n"; done < <(find "$built/Contents" -name '*.appex' -prune)
  codesign --force -s - --entitlements "$ent" "$built"
}
build() {
  { echo "Mac build $BUILD, commit $(git -C "$root/app" rev-parse HEAD)"; sw_vers; } | tee "$out/version.txt"
  tools
  (cd "$root/app" && xcodebuild -project Spoonjoy.xcodeproj -scheme "Spoonjoy macOS" -configuration BootstrapDebug \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$dd" ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO \
    CODE_SIGNING_ALLOWED=NO build > "$out/build.log" 2>&1) || { grep -E "error:|FAILED" "$out/build.log" | head -30; exit 1; }
  (cd "$root/app" && xcodebuild -project Spoonjoy.xcodeproj -scheme "Spoonjoy iOS" -configuration BootstrapDebug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$dd-ios" ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO \
    CODE_SIGNING_ALLOWED=NO build > "$out/build-ios.log" 2>&1) || { grep -E "error:|FAILED" "$out/build-ios.log" | head -30; exit 1; }
  command -v xcodegen > /dev/null || brew install xcodegen > /dev/null 2>&1
  (cd "$here/sim" && xcodegen generate && xcodebuild build-for-testing -project PlanProbe.xcodeproj -scheme PlanProbe \
    -destination 'generic/platform=iOS Simulator' ARCHS=arm64 -derivedDataPath "$dd-probe" > "$out/build-probe.log" 2>&1) || { grep -E "error:" "$out/build-probe.log" | head -30; exit 1; }
  sign && sudo cp -R "$built" /Applications/ && shasum "$app/Contents/MacOS/Spoonjoy" | tee -a "$out/version.txt"
}

A() { "$see" "$@"; }
server() { python3 "$qa" server "$accounts" 0 "$(date -v-7d +%F)" "$(day 14)" | tee -a "$out/results.txt"; }
online() { python3 "$qa" proxy >> "$log" 2>&1 & proxy=$!; sleep 2; curl -s -o /dev/null -w '  the way to QA: %{http_code}\n' "$way/api/v1/plan"; }
offline() { kill "$proxy"; wait "$proxy" 2>/dev/null; sleep 1; curl -s -o /dev/null -w '  the way to QA: %{http_code}\n' --max-time 5 "$way/api/v1/plan"; }
start() { open -a "$app" --env SPOONJOY_API_BASE_URL="$way"; sleep "${1:-20}"; ps -axo pid,command | grep '[S]poonjoy.app/Contents/MacOS/Spoonjoy' | tee -a "$out/version.txt"; }
quit() { pkill -x Spoonjoy; for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x Spoonjoy > /dev/null || return 0; sleep 1; done; pkill -9 -x Spoonjoy; sleep 1; }
step() { part "$1"; { echo; echo "== $1"; } >> "$out/results.txt"; echo "$(date -u +%H:%M:%S) == $1" >> "$log"; }
sign_in() {
  python3 "$qa" field "$accounts" 0 username > "$t/private/u"; python3 "$qa" field "$accounts" 0 password > "$t/private/p"
  A type "native sign-in email or username" "$t/private/u"; A type "native sign-in password" "$t/private/p"
  A press "native password sign-in"; sleep 25
}

in_simulator() { # the actions, run through the system in an iOS simulator from the same commit
  local ios="$dd-ios/Build/Products/BootstrapDebug-iphonesimulator/Spoonjoy.app" vault="$t/private/debug-auth-session.json" name="iPhone Duo" runtime type udid box status
  python3 "$qa" field "$accounts" 0 password > "$t/private/p"; chmod 600 "$t/private/p"
  python3 "$qa" simulator "$accounts" "$(date -v-7d +%F)" "$(day 35)" >> "$log" 2>&1 & helper=$!; curl -s -o /dev/null --retry 40 --retry-delay 2 --retry-connrefused http://localhost:8750/mark/up
  (cd "$root/app" && SPOONJOY_NATIVE_DOGFOOD_PASSWORD_FILE="$t/private/p" SPOONJOY_NATIVE_DOGFOOD_TIMEOUT_SECONDS=1200 bash scripts/dogfood-native-password-auth.sh \
    --base-url "$way" --identifier "$(python3 "$qa" field "$accounts" 0 username)" --vault-file "$vault" > "$t/private/dogfood.log" 2>&1); echo "signed in for the simulator: $?"
  [[ -s "$vault" ]] || { grep -E "error" "$t/private/dogfood.log" | cut -c1-200 | head; echo "::error::no session"; return 1; }
  runtime="$(xcrun simctl list runtimes -j | python3 -I -c 'import json,sys; n=sys.argv[1]; r=[r for r in json.load(sys.stdin)["runtimes"] if r.get("platform")=="iOS" and r.get("isAvailable") and r["version"].startswith("27.1") and any(t["name"]==n for t in r["supportedDeviceTypes"])]; print(r[-1]["bundlePath"] if r else "")' "$name")"
  type="$(xcrun simctl list devicetypes -j | python3 -I -c 'import json,sys; print(next(t["identifier"] for t in json.load(sys.stdin)["devicetypes"] if t["name"]==sys.argv[1]))' "$name")"
  udid="$(xcrun simctl create see-887 "$type" "$runtime")"; echo "simulator $udid $runtime" | tee -a "$out/version.txt"
  xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" -b > /dev/null; xcrun simctl install "$udid" "$ios"
  shasum "$ios/Spoonjoy" | tee -a "$out/version.txt"
  box="$(xcrun simctl get_app_container "$udid" app.spoonjoy data)/Library/Application Support/Spoonjoy"; mkdir -p "$box"; cp "$vault" "$box/debug-auth-session.json"
  SIMCTL_CHILD_SPOONJOY_API_BASE_URL="$way" xcrun simctl launch "$udid" app.spoonjoy; sleep 40; xcrun simctl io "$udid" screenshot "$out/sim-first.png" 2>/dev/null
  xcrun simctl terminate "$udid" app.spoonjoy; sleep 3
  TEST_RUNNER_BUILD="$BUILD" perl -e 'alarm 1500; exec @ARGV' xcodebuild test-without-building -xctestrun "$(ls "$dd-probe"/Build/Products/*.xctestrun | head -1)" -destination "id=$udid" -resultBundlePath "$t/sim.xcresult" > "$out/sim.log" 2>&1
  status=$?; echo "the test ended: $status"; grep -E "SEE|error:|Test Case" "$out/sim.log" | cut -c1-2800 > "$out/sim-said.txt"; grep -v "whole result" "$out/sim-said.txt"
  xcrun xcresulttool export attachments --path "$t/sim.xcresult" --output-path "$out/sim-pictures" > /dev/null 2>&1
  xcrun simctl shutdown "$udid"; xcrun simctl delete "$udid"; kill "$helper"; wait "$helper" 2>/dev/null; mv "$HOLD_DIR/offline" "$HOLD_DIR/plan" "$t/" 2>/dev/null
}
actions_in() { # the actions a built app tells the system it has
  python3 -I - "$1" <<'P'
import json, sys
have = json.load(open(sys.argv[1] + "/Metadata.appintents/extract.actionsdata"))["actions"]
print(f"  {len(have)} actions;", ", ".join(f"{n}: {'yes' if n in have else 'NO'}" for n in ("ReadMealPlanIntent", "PlanRecipeIntent", "ShopForWeekIntent", "AddRecipeIngredientsToShoppingListIntent")))
P
}

walk() {
  : > "$log"; python3 "$qa" prepare "$accounts" 0 "$t/ids" || exit 1
  step "Mac $BUILD: which actions it ships"
  { echo "  Mac app:"; actions_in "$app/Contents/Resources"; echo "  iOS app, same commit:"; actions_in "$dd-ios/Build/Products/BootstrapDebug-iphonesimulator/Spoonjoy.app"; } 2>&1 | tee -a "$out/results.txt"
  step "the actions, in the simulator"; in_simulator
  step "Mac $BUILD: open, sign in and look at the plan"; ready_home; online; start 30; A look "$out" 00-first; sign_in; A look "$out" 01-signed-in
  server; open -a "$app" "spoonjoy://plan"; sleep 15; A look "$out" 02-mac-plan
  step "Mac $BUILD: does macOS take the actions?"; known "$app" spoonjoy 2>&1 | tee "$out/mac-known.txt"
  finish
}
finish() { quit; kill "$proxy"; echo; cat "$out/version.txt" "$out/results.txt"; }
