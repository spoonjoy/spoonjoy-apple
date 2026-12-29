#!/usr/bin/env bash
# Throwaway for spoonjoy-apple#780 (#625). Builds one Mac release's commit, seeds a made-up kitchen, walks back navigation.
#   see.sh <build number>     expects the release's checkout in $GITHUB_WORKSPACE/mac-<build number>
set -uo pipefail
[[ "${RUNNER_ENVIRONMENT:-}" == "github-hosted" ]] || { echo "only on a Mac GitHub hosts"; exit 1; }
build="$1"; src="$GITHUB_WORKSPACE/mac-$build"; out="$RUNNER_TEMP/see-out/780-mac-$build"; dd="$RUNNER_TEMP/dd-mac-$build"
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$out"
cd "$src" || exit 1
[[ -x "$RUNNER_TEMP/walk" ]] || swiftc -O "$here/walk.swift" -o "$RUNNER_TEMP/walk" || exit 1
"$RUNNER_TEMP/walk" --trusted || { echo "::error::no Accessibility permission"; exit 1; }
xcodebuild -quiet -project Spoonjoy.xcodeproj -scheme "Spoonjoy macOS" -configuration BootstrapDebug \
  -destination "generic/platform=macOS" -derivedDataPath "$dd" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build > "$out/build.log" 2>&1 \
  || { tail -40 "$out/build.log"; echo "::error::Mac $build did not build"; exit 1; }
app="$dd/Build/Products/BootstrapDebug/Spoonjoy.app"

# Nothing of the other release's run may be left: its app, its saved kitchen, or how it left its window and sidebar.
pkill -x Spoonjoy || true
sleep 2
defaults delete app.spoonjoy > /dev/null 2>&1 || true
stale="$HOME/Library/Application Support/Spoonjoy"
[[ ! -e "$stale" ]] || mv "$stale" "$RUNNER_TEMP/kitchen-before-$build"
saved="$HOME/Library/Saved Application State/app.spoonjoy.savedState"
[[ ! -e "$saved" ]] || mv "$saved" "$RUNNER_TEMP/window-before-$build"

{ echo "build $build commit $(git rev-parse HEAD)"; /usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' -c 'Print CFBundleVersion' "$app/Contents/Info.plist"; sw_vers; } | tee "$out/version.txt"
# Leave the seeded kitchen and launch settings in place after the capture.
sed -i '' 's/^  trap restore_capture_state EXIT$/  :/' scripts/capture-native-screenshots.sh
git diff --stat | tee -a "$out/version.txt"
SPOONJOY_SCREENSHOT_HIDE_OFFLINE_STATUS=1 SPOONJOY_SCREENSHOT_MACOS_APP_PATH="$app" \
  bash scripts/capture-native-screenshots.sh --capture-platform macos --route kitchen --appearance light \
  --macos-window 1000x700 --artifact-root "$RUNNER_TEMP/seed-$build" > "$out/seed.log" 2>&1 || echo "seed script exit $?"
# The seeding closes the app itself, so there is usually nothing left to end here. The first try died on that.
pkill -x Spoonjoy || true
sleep 2
open -n "$app"
pid=""
for _ in $(seq 1 30); do pid="$(pgrep -x Spoonjoy | tail -n 1)"; [[ -n "$pid" ]] && break; sleep 2; done
[[ -n "$pid" ]] || { echo "::error::Mac $build did not start"; exit 1; }
sleep 8
ps -o pid,command -p "$pid" | tee -a "$out/version.txt"
perl -e 'alarm shift; exec @ARGV' 1800 "$RUNNER_TEMP/walk" "$pid" "$out" 2>&1 | tee "$out/walk.log"
grep -q '^DONE' "$out/walk.log" || { echo "::error::the walk of Mac $build did not finish"; exit 1; }
