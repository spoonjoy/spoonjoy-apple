#!/usr/bin/env bash
# Throwaway for spoonjoy-apple#837. Runs one release's sheets on a shut iPhone Duo with iOS 27.2, the version that had
# the fault: iOS 27.1 never did (ourostack/ouro-ui-apple#545), so the first walk, on 27.1, couldn't show it.
#   see.sh build <old|new> | see.sh walk <old|new>
set -uo pipefail
root="$GITHUB_WORKSPACE"; out="$RUNNER_TEMP/see-out/837"; which="$2"; dd="$RUNNER_TEMP/dd-$which"
mkdir -p "$out"

if [[ "$1" == build ]]; then
  set -e
  cd "$root/sheets-$which"
  { echo "$which $(git rev-parse HEAD)"; grep 'ouro-ui-apple.git' Package.swift; xcodebuild -version; } | tee -a "$out/releases.txt"
  cat "$root/probe/see837/SeeSheets.swift" >> Apps/Spoonjoy/UITests/FeelUITests.swift
  git status --short | sed "s/^/$which changed: /" | tee -a "$out/releases.txt"
  xcodebuild build-for-testing -project Spoonjoy.xcodeproj -scheme "Spoonjoy iOS" -configuration BootstrapDebug \
    -destination 'generic/platform=iOS Simulator' -only-testing:SpoonjoyShoppingUITests -derivedDataPath "$dd" \
    ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO > "$out/build-$which.log" 2>&1 \
    || { grep -E "error:|FAILED" "$out/build-$which.log" | head -40; tail -30 "$out/build-$which.log"; exit 1; }
  python3 -c 'import json, sys
for pin in json.load(open(sys.argv[1]))["object"]["dependencies"]:
    if pin["packageRef"]["identity"] == "ouro-ui-apple": print(sys.argv[2], "built with ouro-ui-apple", pin["state"]["checkoutState"])' \
    "$dd/SourcePackages/workspace-state.json" "$which" | tee -a "$out/releases.txt"
  exit 0
fi

# A new Duo starts folded shut.
bash "$root/.github/scripts/create-and-boot-simulator.sh" "iPhone Duo" "see-$which" "$RUNNER_TEMP/$which.udid" || exit 1
udid="$(cat "$RUNNER_TEMP/$which.udid")"
runtime="$(xcrun simctl list devices --json | python3 -c 'import json, sys
print(next(r for r, ds in json.load(sys.stdin)["devices"].items() for d in ds if d["udid"] == sys.argv[1]))' "$udid")"
echo "$which: walked on $runtime" | tee -a "$out/releases.txt"
[[ "$runtime" == *iOS-27-2* ]] || { echo "::error::not iOS 27.2, so this can't show the fault"; exit 1; }
perl -e 'alarm shift; exec @ARGV' 1200 python3 -I "$root/.github/scripts/calm-new-simulator.py" \
  "$RUNNER_TEMP/dd-new/SourcePackages/checkouts/ouro-ui-apple/scripts" "iPhone Duo" "$udid" || echo "calming ended with $?"
xcrun simctl ui "$udid" appearance light
export FEEL_REPORT_DIR="$out/$which"
mkdir -p "$FEEL_REPORT_DIR"
perl -e 'alarm shift; exec @ARGV' 2400 "$root/sheets-$which/scripts/check-feel.sh" "$udid" "$dd" testSeeSheetsClose > "$out/test-$which.log" 2>&1
echo "$which: the test run ended with $?" | tee -a "$out/ends.txt"
installed="$(xcrun simctl get_app_container "$udid" app.spoonjoy app)"
diff -rq "$installed" "$dd/Build/Products/BootstrapDebug-iphonesimulator/Spoonjoy.app" > /dev/null \
  && echo "$which: the installed copy is the $which build" | tee -a "$out/releases.txt"
grep -E "error:" "$out/test-$which.log" | cut -c1-400 | head -20
xcrun simctl shutdown "$udid"
grep -q '^finished' "$FEEL_REPORT_DIR/notes.txt" || { echo "::error::the $which walk did not finish"; exit 1; }
