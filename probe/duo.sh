#!/bin/bash
# duo.sh prepare|build|duo|phone, run in the release's own checkout. NEW is build 197's checkout.
set -uo pipefail
out="$RUNNER_TEMP/out"; mkdir -p "$out"
build=(-project Spoonjoy.xcodeproj -scheme "Spoonjoy iOS" -configuration BootstrapDebug -derivedDataPath "$RUNNER_TEMP/DerivedData")
walk() { # name, destination, tests...
  name="$1"; destination="$2"; shift 2
  only=(); for t in "$@"; do only+=("-only-testing:$t"); done
  export TEST_RUNNER_SPOONJOY_JOURNEY_ACCOUNTS_FILE="$RUNNER_TEMP/private/accounts.json"
  export TEST_RUNNER_SPOONJOY_DUO_POSTURE_DIR="$RUNNER_TEMP/posture" TEST_RUNNER_SPOONJOY_DUO_SCREENS_DIR="$out/screens"
  xcodebuild test-without-building "${build[@]}" -destination "$destination" "${only[@]}" \
    -parallel-testing-enabled NO -test-timeouts-enabled YES -default-test-execution-time-allowance 900 -maximum-test-execution-time-allowance 1200 \
    -collect-test-diagnostics never -resultBundlePath "$RUNNER_TEMP/$name.xcresult" > "$out/$name.log" 2>&1
  code=$?
  echo "=== iPhone build $BUILD, commit $(git rev-parse HEAD), $name: xcodebuild exit $code"
  grep -E "^Test Case .*(passed|failed)|error: |Restarting after|Executed [0-9]+ test|\*\* TEST" "$out/$name.log" | cut -c1-900
  mkdir -p "$out/$name-shots"
  xcrun xcresulttool export attachments --path "$RUNNER_TEMP/$name.xcresult" --output-path "$out/$name-shots" | tail -1
  python3 .github/scripts/print-crash-reports.py "$HOME/Library/Logs/DiagnosticReports" | tee "$out/$name-crashes.txt" | cut -c1-600 | head -80
}
case "$1" in
prepare)
  echo "=== iPhone build $BUILD, commit $(git rev-parse HEAD)"
  journeys=Apps/Spoonjoy/Journeys
  for f in CookSyncJourney.swift Duo/DuoFoldKeepsWorkJourney.swift Support/JourneyApp.swift Support/JourneyCopy.swift; do
    test "$NEW" = "$PWD" || cp "$NEW/$journeys/$f" "$journeys/$f"
  done
  hinge="$(grep -rl 'case open = "Open"' "$journeys")"
  sed -i '' 's/        case open = "Open"/&; case half = "Partially Open"/' "$hinge"
  cat "$PROBE/extra.swift" >> "$journeys/Duo/DuoFoldKeepsWorkJourney.swift"
  echo "Changed files, tests only:"; git status --short
  ;;
build)
  xcodebuild build-for-testing "${build[@]}" -destination "$DUO" -only-testing:SpoonjoyDuoJourneys -only-testing:SpoonjoyJourneys CODE_SIGNING_ALLOWED=NO > "$out/build.log" 2>&1
  code=$?; grep -E "error:|\*\* TEST BUILD" "$out/build.log" | head -30; exit $code
  ;;
duo)
  c=SpoonjoyDuoJourneys/DuoFoldKeepsWorkJourney
  walk duo "$DUO" $c/testFoldKeepsATypedSearchJourney $c/testFoldKeepsAnEmptySearchJourney $c/testProbeAOpensWhileSearchLoadsJourney $c/testProbeBHalfOpensFromSearchJourney $c/testProbeCTurnsAndShutsFromSearchJourney
  ;;
phone)
  xcrun simctl shutdown all
  phone="$(python3 .github/scripts/resolve-ios-simulator-destination.py)"; echo "phone: $phone"
  xcrun simctl bootstatus "${phone##*,id=}" -b > /dev/null
  python3 .github/scripts/wait-for-simulator-settle.py "${phone##*,id=}" --booted-at "$(date +%s)" | tail -2
  walk phone "$phone" SpoonjoyJourneys/CookTimerJourney
  ;;
esac
