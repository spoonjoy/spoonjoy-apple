#!/usr/bin/env bash
# Throwaway for spoonjoy-apple#921: builds one release, then drives it.
set -uo pipefail
[[ "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || { echo "Only for a GitHub-hosted Mac"; exit 1; }
t="$RUNNER_TEMP"; export OUT="$t/out"; mkdir -p "$OUT"; here="$(cd "$(dirname "$0")" && pwd)"; root="$GITHUB_WORKSPACE"
if [[ $KIND == Mac ]]; then scheme="Spoonjoy macOS" to='generic/platform=macOS'; else scheme="Spoonjoy iOS" to='generic/platform=iOS Simulator'; fi
if [[ $1 == build ]]; then
  cd "$root/release"
  xcodebuild build -project Spoonjoy.xcodeproj -scheme "$scheme" -configuration BootstrapDebug -destination "$to" -derivedDataPath "$t/dd" \
    ARCHS=arm64 CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$BUILD" > "$t/build.log" 2>&1 || { grep -E 'error:' "$t/build.log" | head -30; tail -20 "$t/build.log"; exit 1; }
  git status --porcelain | head
  app="$(find "$t/dd/Build/Products" -maxdepth 2 -name 'Spoonjoy*.app' | grep -v Runner | head -1)"; echo "APP_PATH=$app" >> "$GITHUB_ENV"
  plist="$app/Info.plist"; [[ $KIND == Mac ]] && plist="$app/Contents/Info.plist"
  { echo "$KIND build $(plutil -extract CFBundleVersion raw "$plist"), version $(plutil -extract CFBundleShortVersionString raw "$plist"), from $(git rev-parse HEAD), on macOS $(sw_vers -productVersion)"
    python3 "$here/actions.py" "$app"; } | tee "$OUT/results.txt"
  exit
fi
command -v xcodegen > /dev/null || brew install xcodegen > /dev/null
cd "$here" && xcodegen generate > /dev/null
if [[ $KIND == Mac ]]; then to='platform=macOS'; else
  UDID="$(xcrun simctl list devices available -j | jq -r '[.devices | to_entries[] | select(.key | test("iOS-27")) | {os: .key, d: .value[]} | select(.d.name | test("^iPhone 1[78]"))] | sort_by(.os) | last | .d.udid')"
  export UDID; to="id=$UDID"; xcrun simctl bootstatus "$UDID" -b > /dev/null; xcrun simctl list devices | grep "$UDID" | tee -a "$OUT/results.txt"
  python3 "$root/trial/.github/scripts/wait-for-simulator-settle.py" "$UDID" --booted-at "$(date +%s)" | tail -2
  xcrun simctl install "$UDID" "$APP_PATH"
fi
xcodebuild build-for-testing -project See921.xcodeproj -scheme "$KIND" -destination "$to" -derivedDataPath "$t/trial" > "$t/trial-build.log" 2>&1 || { grep -E 'error' "$t/trial-build.log" | head -20; exit 1; }
ACCOUNTS="$t/private/accounts.json" python3 "$here/helper.py" > "$t/helper.log" 2>&1 & helper=$!
curl -s -o /dev/null --retry 20 --retry-delay 1 --retry-connrefused http://localhost:8750/up
export TEST_RUNNER_APP_PATH="$APP_PATH"
xcodebuild test-without-building -project See921.xcodeproj -scheme "$KIND" -destination "$to" -derivedDataPath "$t/trial" -parallel-testing-enabled NO -collect-test-diagnostics never > "$t/trial.log" 2>&1 || echo "xcodebuild ended with $?"
grep -E "error:|Test Case.*(passed|failed)" "$t/trial.log" | cut -c1-300 | tail -30
kill "$helper"; echo ----; cat "$OUT/results.txt"
{ echo "### $KIND $BUILD"; echo '```'; cat "$OUT/results.txt"; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
