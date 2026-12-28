#!/usr/bin/env bash
# Throwaway for spoonjoy-apple#837. Runs one release's sheets on a shut iPhone Duo, light then dark.
#   see.sh build <old|new> | see.sh walk <old|new>
set -uo pipefail
root="$GITHUB_WORKSPACE"; out="$RUNNER_TEMP/see-out"; which="$2"; dd="$RUNNER_TEMP/dd-$which"
mkdir -p "$out"

if [[ "$1" == build ]]; then
  set -e
  cd "$root/$which"
  { echo "$which $(git rev-parse HEAD)"; grep 'ouro-ui-apple.git' Package.swift; } | tee -a "$out/releases.txt"
  cat "$root/probe/see/SeeSheets.swift" >> Apps/Spoonjoy/UITests/FeelUITests.swift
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
python3 "$root/.github/scripts/wait-for-simulator-settle.py" "$udid" --booted-at "$(cat "$RUNNER_TEMP/$which.udid.booted-at")" || true
empty=0
for look in light dark; do
  xcrun simctl ui "$udid" appearance "$look"
  export FEEL_REPORT_DIR="$out/$which-$look"
  mkdir -p "$FEEL_REPORT_DIR"
  perl -e 'alarm shift; exec @ARGV' 2400 "$root/$which/scripts/check-feel.sh" "$udid" "$dd" testSeeSheetsClose > "$out/test-$which-$look.log" 2>&1
  echo "$which $look: the test run ended with $?" | tee -a "$out/ends.txt"
  installed="$(xcrun simctl get_app_container "$udid" app.spoonjoy app)"
  diff -rq "$installed" "$dd/Build/Products/BootstrapDebug-iphonesimulator/Spoonjoy.app" > /dev/null \
    && echo "$which $look: the installed copy is the $which build" | tee -a "$out/releases.txt"
  grep -E "error:" "$out/test-$which-$look.log" | cut -c1-400 | head -20
  sed "s/^/$which $look: /" "$FEEL_REPORT_DIR/notes.txt" || { echo "::error::$which $look left no notes"; empty=1; }
done
xcrun simctl shutdown "$udid"
exit "$empty"
