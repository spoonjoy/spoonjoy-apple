#!/usr/bin/env bash
# App bundle's work: builds the iOS and macOS apps, checks what they carry, and leaves the iOS app's App Intents metadata
# in $RUNNER_TEMP/xray-input. One script, so the job does the same on Ari's Mac, on a GitHub Mac here and on one of
# ourostack's (scripts/borrow-mac.rb).
#
# Everything is built in $RUNNER_TEMP/DerivedData, which the runner empties after each job, so Ari's Mac keeps no build
# products and never shares DerivedData with other work on it.
set -euo pipefail

# Each file compiles once: generic destinations otherwise build x86_64 beside arm64, doubling every build (#513),
# and the index store is only for editors. Warnings are errors in the project's own settings.
BUILD_FLAGS="ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO"

echo "::group::Build the iOS and macOS app bundles"
ios_build_log="$RUNNER_TEMP/xcode-ios-build.log"
macos_build_log="$RUNNER_TEMP/xcode-macos-build.log"
# On a pull request the same iOS build also compiles the live journeys (SpoonjoyJourneys), which otherwise
# build only in the optional Journeys job after the required checks (#532). The merge queue and main keep `build`.
ios_action="build"
if [ "${COMPILE_JOURNEYS:-}" = true ]; then ios_action="build-for-testing -only-testing:SpoonjoyJourneys"; fi
xcodebuild -project Spoonjoy.xcodeproj -derivedDataPath "$RUNNER_TEMP/DerivedData" -scheme "Spoonjoy iOS" -configuration BootstrapDebug -destination 'generic/platform=iOS Simulator' $BUILD_FLAGS $ios_action 2>&1 | tee "$ios_build_log"
ruby scripts/fail-on-warning.rb --log "$ios_build_log"
xcodebuild -project Spoonjoy.xcodeproj -derivedDataPath "$RUNNER_TEMP/DerivedData" -scheme "Spoonjoy macOS" -configuration BootstrapDebug -destination 'generic/platform=macOS' $BUILD_FLAGS build 2>&1 | tee "$macos_build_log"
ruby scripts/fail-on-warning.rb --log "$macos_build_log"

echo "::endgroup::"

# The App Intents X-ray job reads the iOS app's App Intents metadata, Info.plist and any skills bundles; only a Mac with
# the iOS 27 SDK can build them, so they travel as a small artifact.
app="$(xcodebuild -project Spoonjoy.xcodeproj -derivedDataPath "$RUNNER_TEMP/DerivedData" -scheme "Spoonjoy iOS" -configuration BootstrapDebug -destination 'generic/platform=iOS Simulator' -showBuildSettings -json 2>/dev/null | ruby -rjson -e 'settings = JSON.parse(STDIN.read).find { |entry| entry["target"] == "Spoonjoy iOS" }.fetch("buildSettings"); puts File.join(settings.fetch("BUILT_PRODUCTS_DIR"), settings.fetch("WRAPPER_NAME"))')"
out="$RUNNER_TEMP/xray-input/Spoonjoy.app"
mkdir -p "$out"
cp "$app/Info.plist" "$out/"
cp -R "$app/Metadata.appintents" "$out/"
(cd "$app" && find . -name '*.skillsbundle' -type d -prune -exec rsync -R -a {} "$out/" \;)
ls -R "$out" | head -40

# App Store review rejects an upload whose bundle has no privacy manifest (ITMS-91053).
for spec in "Spoonjoy iOS|generic/platform=iOS Simulator|" "Spoonjoy macOS|generic/platform=macOS|Contents/Resources/"; do
  IFS='|' read -r scheme destination resources <<<"$spec"
  app="$(xcodebuild -project Spoonjoy.xcodeproj -derivedDataPath "$RUNNER_TEMP/DerivedData" -scheme "$scheme" -configuration BootstrapDebug -destination "$destination" -showBuildSettings -json 2>/dev/null | ruby -rjson -e 'target = ARGV[0]; settings = JSON.parse(STDIN.read).find { |entry| entry["target"] == target }.fetch("buildSettings"); puts File.join(settings.fetch("BUILT_PRODUCTS_DIR"), settings.fetch("WRAPPER_NAME"))' "$scheme")"
  manifest="$app/${resources}PrivacyInfo.xcprivacy"
  if [ ! -f "$manifest" ]; then
    echo "$scheme bundle is missing ${resources}PrivacyInfo.xcprivacy ($app)"
    exit 1
  fi
  plutil -lint "$manifest"
done

# Web's typefaces render only where they are bundled: the iOS app, its cook timer widget and the Mac app each
# carry every face the type roles use, with its SIL Open Font License text.
fonts=("Fraunces[SOFT,WONK,opsz,wght].ttf" "SourceSerif4[opsz,wght].ttf" IBMPlexSansCondensed-{Regular,Medium,SemiBold,Bold}.ttf OFL-{Fraunces,SourceSerif4,IBMPlexSansCondensed}.txt)
for spec in "Spoonjoy iOS|generic/platform=iOS Simulator|" "Spoonjoy iOS|generic/platform=iOS Simulator|PlugIns/SpoonjoyCookTimerWidget.appex/" "Spoonjoy macOS|generic/platform=macOS|Contents/Resources/"; do
  IFS='|' read -r scheme destination resources <<<"$spec"
  app="$(xcodebuild -project Spoonjoy.xcodeproj -derivedDataPath "$RUNNER_TEMP/DerivedData" -scheme "$scheme" -configuration BootstrapDebug -destination "$destination" -showBuildSettings -json 2>/dev/null | ruby -rjson -e 'target = ARGV[0]; settings = JSON.parse(STDIN.read).find { |entry| entry["target"] == target }.fetch("buildSettings"); puts File.join(settings.fetch("BUILT_PRODUCTS_DIR"), settings.fetch("WRAPPER_NAME"))' "$scheme")"
  for font in "${fonts[@]}"; do
    if [ ! -f "$app/$resources$font" ]; then
      echo "$scheme bundle is missing $resources$font ($app)"
      exit 1
    fi
  done
  echo "$scheme $resources: ${#fonts[@]} font and licence files"
done

# TestFlight ships Release, so Release-only code (#if !DEBUG paths, iOS 27 minimums) must compile before release day.
echo "::group::Build the shipping Release configuration (unsigned)"
ios_release_log="$RUNNER_TEMP/xcode-ios-release-build.log"
macos_release_log="$RUNNER_TEMP/xcode-macos-release-build.log"
xcodebuild -project Spoonjoy.xcodeproj -derivedDataPath "$RUNNER_TEMP/DerivedData" -scheme "Spoonjoy iOS" -configuration Release -destination 'generic/platform=iOS Simulator' $BUILD_FLAGS build 2>&1 | tee "$ios_release_log"
ruby scripts/fail-on-warning.rb --log "$ios_release_log"
xcodebuild -project Spoonjoy.xcodeproj -derivedDataPath "$RUNNER_TEMP/DerivedData" -scheme "Spoonjoy macOS" -configuration Release -destination 'generic/platform=macOS' $BUILD_FLAGS build 2>&1 | tee "$macos_release_log"
ruby scripts/fail-on-warning.rb --log "$macos_release_log"
echo "::endgroup::"
