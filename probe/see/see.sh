#!/usr/bin/env bash
# Throwaway for spoonjoy-apple#673. Builds the release checked out in release/ with the walks laid over its journeys,
# then runs the walks named in WALKS. A walk that goes wrong doesn't stop the next one.
#   see.sh build | see.sh walk
set -uo pipefail
root="$GITHUB_WORKSPACE"; app="$root/release"; out="$RUNNER_TEMP/see-out"; dd="$RUNNER_TEMP/see-dd"; secrets="$RUNNER_TEMP/see-secrets"
mkdir -p "$out"
has() { [[ " $WALKS " == *" $1 "* ]]; }

compile() {
  xcodebuild build-for-testing -project Spoonjoy.xcodeproj -scheme "Spoonjoy iOS" -configuration BootstrapDebug \
    -destination 'generic/platform=iOS Simulator' "${only[@]}" -derivedDataPath "$dd" \
    ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO > "$out/build.log" 2>&1
}

build() {
  set -e
  cd "$app"
  git rev-parse HEAD | tee "$out/release-commit.txt"
  cat "$root/probe/see/SeeFixes.swift" "$root/probe/see/OnePhone.swift.part" > Apps/Spoonjoy/Journeys/CookSyncJourney.swift
  cp "$root/probe/see/SeeDuo.swift" Apps/Spoonjoy/Journeys/Duo/DuoJourney.swift
  only=(-only-testing:SpoonjoyJourneys)
  if has duo; then only+=(-only-testing:SpoonjoyDuoJourneys); fi
  if has feel; then
    cat "$root/probe/see/SeeFeel.swift.part" >> Apps/Spoonjoy/UITests/FeelUITests.swift
    only+=(-only-testing:SpoonjoyShoppingUITests)
  fi
  # Only tests differ from the release: everything the app is built from is as released.
  git status --short | tee "$out/changed-files.txt"
  # The Xcode chosen for the phone, or 27.1, which both releases were built with, if that one can't build them.
  xcodebuild -version | tee "$out/built-with.txt"
  compile || {
    grep -E "error:|FAILED" "$out/build.log" | head -40 || true
    mv "$out/build.log" "$out/build-first.log"; rm -rf "$dd"
    export DEVELOPER_DIR=/Applications/Xcode_27.1.app/Contents/Developer
    { echo "failed; built with:"; xcodebuild -version; } | tee -a "$out/built-with.txt"
    compile || { grep -E "error:|FAILED" "$out/build.log" | head -40; tail -30 "$out/build.log"; exit 1; }
  }
  tail -2 "$out/build.log"
}

# run WALK UDID TARGET/TEST
run() {
  echo "::group::$1"
  export TEST_RUNNER_SEE_OUT="$out" TEST_RUNNER_SEE_WALK="$1"
  perl -e 'alarm shift; exec @ARGV' "${LIMIT:-2400}" xcodebuild test-without-building -xctestrun "$(ls "$dd"/Build/Products/*.xctestrun | head -1)" \
    -destination "platform=iOS Simulator,arch=arm64,id=$2" -only-testing:"$3" -derivedDataPath "$RUNNER_TEMP/see-run-$1" \
    -parallel-testing-enabled NO -test-timeouts-enabled YES -default-test-execution-time-allowance 2400 -maximum-test-execution-time-allowance 5400 \
    -collect-test-diagnostics never -resultBundlePath "$RUNNER_TEMP/see-results/$1.xcresult" > "$out/test-$1.log" 2>&1
  echo "$1 ended with $?" | tee -a "$out/ends.txt"
  cat "$out"/notes-"$1"*.txt 2>/dev/null
  echo "::endgroup::"
}

limit() { perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$@"; }

# Every half minute: the Mac's load, its memory and its busiest processes.
watch_load() {
  while :; do
    echo "$(date -u +%FT%TZ) load $(sysctl -n vm.loadavg) of $(sysctl -n hw.ncpu) cores; swap $(sysctl -n vm.swapusage); free $(vm_stat | awk '/Pages free/ {print $3}') pages"
    ps -Aro %cpu,rss,comm | sed -n 2,7p
    sleep 30
  done
}

# calm_phone TYPE NAME: a new phone without its first-day jobs, on a Mac that has calmed down, that has opened the app once.
# In the first run of this walk that first opening took a quarter of an hour, inside the test.
calm_phone() {
  local file="$RUNNER_TEMP/$2.udid" udid product
  bash "$root/.github/scripts/create-and-boot-simulator.sh" "$1" "$2" "$file" >> "$out/phone.txt" 2>&1
  udid="$(cat "$file")"; [[ -n "$udid" ]] || return 1
  limit 60 xcrun simctl list devices booted >> "$out/phone.txt" 2>&1
  limit 1200 python3 -I "$root/.github/scripts/calm-new-simulator.py" "$root/ouro-ui-apple/scripts" "$2" "$udid" >> "$out/phone.txt" 2>&1 || echo "calming ended with $?" >> "$out/phone.txt"
  product="$(ls -d "$dd"/Build/Products/*-iphonesimulator/Spoonjoy.app | head -1)"
  limit 300 xcrun simctl install "$udid" "$product" >> "$out/phone.txt" 2>&1
  SIMCTL_CHILD_SPOONJOY_API_BASE_URL="$SPOONJOY_QA_BASE_URL" limit 300 xcrun simctl launch "$udid" app.spoonjoy >> "$out/phone.txt" 2>&1
  sleep 45
  limit 60 xcrun simctl io "$udid" screenshot "$out/first-opening.png" >> "$out/phone.txt" 2>&1
  limit 60 xcrun simctl terminate "$udid" app.spoonjoy >> "$out/phone.txt" 2>&1
  echo "$(date -u +%FT%TZ) phone ready" >> "$out/phone.txt"
  echo "$udid"
}

# try WALK LIMIT TEST: runs a walk, and once more under a new name when the first try didn't reach its end and there is time.
# Each try gets a QA account of its own, because QA refuses a second recipe with the same title.
account=0
try() {
  local n name
  for n in 1 2; do
    name="$1-$n"; account=$((account + 1))
    LIMIT="$2" TEST_RUNNER_SEE_ACCOUNT="$account" run "$name" "$device" "$3"
    grep -q "walk complete" "$out/notes-$name.txt" 2>/dev/null && return
    (( SECONDS + $2 < 13200 )) || { echo "$1: no time for a second try" | tee -a "$out/ends.txt"; return; }
  done
}

# One device in each job: two of them swamped a hosted Mac.
walk() {
  cd "$app"
  watch_load > "$out/load.txt" 2>&1 &
  watcher_pid=$!; driver_pid=""
  trap 'kill $watcher_pid $driver_pid 2>/dev/null' EXIT
  mkdir -p "$RUNNER_TEMP/see-results"
  export TEST_RUNNER_SPOONJOY_JOURNEY_ACCOUNTS_FILE="$secrets/accounts.json"
  device="$(calm_phone "$DEVICE" see-device)" || { echo "::error::no device: see phone.txt"; cat "$out/phone.txt"; return 1; }
  cat "$out/phone.txt"
  if has one-phone; then try one-phone 5700 SpoonjoyJourneys/SeeFixes/testOnePhone; fi
  if has cook; then try cook 5700 SpoonjoyJourneys/SeeFixes/testCook; fi
  if has screens; then try screens 4200 SpoonjoyJourneys/SeeFixes/testKitchenAndSearch; fi
  if has server; then
    for one in local:8080 production:8082; do
      export TEST_RUNNER_SPOONJOY_SELF_HOSTED_SERVER="localhost:${one#*:}" TEST_RUNNER_SPOONJOY_JOURNEY_ACCOUNTS_FILE="$secrets/server-${one%:*}.json"
      try "server-${one%:*}" 2700 SpoonjoyJourneys/SeeFixes/testServerOfYourOwn
    done
  fi
  if has feel; then
    for test in testSeeLaunchEntry testSeeOldKitchenEntry; do
      echo "::group::$test"
      FEEL_REPORT_DIR="$out/feel-$test" limit 2700 bash scripts/check-feel.sh "$device" "$dd" "$test" > "$out/test-$test.log" 2>&1
      echo "$test ended with $?" | tee -a "$out/ends.txt"
      grep -hE "error:|passed|failed" "$out/test-$test.log" | tail -12
      echo "::endgroup::"
    done
  fi
  if has duo; then
    mkdir -p "$RUNNER_TEMP/see-posture"
    open -a "$(xcode-select -p)/../Applications/DeviceHub.app"
    swiftc -O scripts/duo/posture-driver.swift -o "$RUNNER_TEMP/posture-driver"
    sleep 20
    nohup "$RUNNER_TEMP/posture-driver" "$RUNNER_TEMP/see-posture" "$device" "$out" > "$out/driver.log" 2>&1 &
    driver_pid=$!
    export TEST_RUNNER_SPOONJOY_DUO_POSTURE_DIR="$RUNNER_TEMP/see-posture" TEST_RUNNER_SPOONJOY_DUO_SCREENS_DIR="$out"
    try duo 4200 SpoonjoyDuoJourneys/SeeDuo
    touch "$RUNNER_TEMP/see-posture/stop"
  fi
  cat "$out/ends.txt"
  # The walks don't pass or fail; a walk that left no notes never ran.
  local empty=0
  for w in $(awk '/ended with/ {print $1}' "$out/ends.txt" | grep -v testSee); do [[ -s "$out/notes-$w.txt" ]] || { echo "::error::$w left no notes"; empty=1; }; done
  return $empty
}

"$1"
