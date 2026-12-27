#!/usr/bin/env bash
# Throwaway for spoonjoy-apple#673. Builds the release checked out in release/ with the walks laid over its journeys,
# then runs the walks named in WALKS. A walk that goes wrong doesn't stop the next one.
#   see.sh build | see.sh walk
set -uo pipefail
root="$GITHUB_WORKSPACE"; app="$root/release"; out="$RUNNER_TEMP/see-out"; dd="$RUNNER_TEMP/see-dd"; secrets="$RUNNER_TEMP/see-secrets"
mkdir -p "$out"
has() { [[ " $WALKS " == *" $1 "* ]]; }

build() {
  set -e
  cd "$app"
  git rev-parse HEAD | tee "$out/release-commit.txt"
  cp "$root/probe/see/SeeFixes.swift" Apps/Spoonjoy/Journeys/CookSyncJourney.swift
  cp "$root/probe/see/SeeDuo.swift" Apps/Spoonjoy/Journeys/Duo/DuoJourney.swift
  only=(-only-testing:SpoonjoyJourneys)
  if has duo; then only+=(-only-testing:SpoonjoyDuoJourneys); fi
  if has feel; then
    cat "$root/probe/see/SeeFeel.swift.part" >> Apps/Spoonjoy/UITests/FeelUITests.swift
    only+=(-only-testing:SpoonjoyShoppingUITests)
  fi
  # Only tests differ from the release: everything the app is built from is as released.
  git status --short | tee "$out/changed-files.txt"
  xcodebuild build-for-testing -project Spoonjoy.xcodeproj -scheme "Spoonjoy iOS" -configuration BootstrapDebug \
    -destination 'generic/platform=iOS Simulator' "${only[@]}" -derivedDataPath "$dd" \
    ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO > "$out/build.log" 2>&1 || { grep -E "error:|FAILED" "$out/build.log" | head -40; tail -30 "$out/build.log"; exit 1; }
  tail -2 "$out/build.log"
}

# phone TYPE NAME: makes a phone of that type on the newest iOS that has it, boots it and says its UDID.
phone() {
  local pick udid
  pick="$(xcrun simctl list runtimes --json | python3 -c '
import json, re, sys
found = []
for r in json.load(sys.stdin)["runtimes"]:
    if r["platform"] != "iOS" or not r["isAvailable"]: continue
    for t in r.get("supportedDeviceTypes", []):
        if re.search(sys.argv[1], t["name"]):
            found.append(([int(p) for p in r["version"].split(".")], [int(n) for n in re.findall(r"\d+", t["name"])], r["identifier"], t["identifier"]))
print(*max(found)[2:])' "$1")" || return 1
  udid="$(xcrun simctl create "$2" "${pick#* }" "${pick% *}")" || return 1
  echo "$2: ${pick#* } on ${pick% *}" >> "$out/devices.txt"
  local at; at="$(date +%s)"
  xcrun simctl boot "$udid"
  perl -e 'alarm shift; exec @ARGV' 420 xcrun simctl bootstatus "$udid" -b > /dev/null
  python3 "$root/.github/scripts/wait-for-simulator-settle.py" "$udid" --booted-at "$at" > /dev/null || true
  echo "$udid"
}

# run WALK UDID TARGET/TEST
run() {
  echo "::group::$1"
  export TEST_RUNNER_SEE_OUT="$out" TEST_RUNNER_SEE_WALK="$1"
  perl -e 'alarm shift; exec @ARGV' "${LIMIT:-2400}" xcodebuild test-without-building -xctestrun "$(ls "$dd"/Build/Products/*.xctestrun | head -1)" \
    -destination "platform=iOS Simulator,arch=arm64,id=$2" -only-testing:"$3" -derivedDataPath "$RUNNER_TEMP/see-run-$1" \
    -parallel-testing-enabled NO -test-timeouts-enabled YES -default-test-execution-time-allowance 2400 -maximum-test-execution-time-allowance 2700 \
    -collect-test-diagnostics never -resultBundlePath "$RUNNER_TEMP/see-results/$1.xcresult" > "$out/test-$1.log" 2>&1
  echo "$1 ended with $?" | tee -a "$out/ends.txt"
  cat "$out"/notes-"$1"*.txt 2>/dev/null
  echo "::endgroup::"
}

walk() {
  cd "$app"
  mkdir -p "$RUNNER_TEMP/see-results"
  export TEST_RUNNER_SPOONJOY_JOURNEY_ACCOUNTS_FILE="$secrets/accounts.json"
  local iphone="" se="" ipad="" duo=""
  if has cook; then
    iphone="$(phone '^iPhone Air$' see-iphone)"; se="$(phone '^iPhone SE' see-se)"
    # Together: the second phone has to be open while the first one finishes.
    LIMIT=3000 run cook-b "$se" SpoonjoyJourneys/SeeFixes/testCookPhoneB > "$out/cook-b.txt" 2>&1 &
    LIMIT=3000 run cook-a "$iphone" SpoonjoyJourneys/SeeFixes/testCookPhoneA
    wait
    cat "$out/cook-b.txt"
    xcrun simctl shutdown "$se"
  fi
  if has screens; then
    [[ -n "$iphone" ]] || iphone="$(phone '^iPhone Air$' see-iphone)"
    TEST_RUNNER_SEE_ACCOUNT=1 run screens-iphone "$iphone" SpoonjoyJourneys/SeeFixes/testKitchenAndSearch
  fi
  if has feel; then
    for test in testSeeLaunchEntry testSeeOldKitchenEntry; do
      echo "::group::$test"
      FEEL_REPORT_DIR="$out/feel-$test" bash scripts/check-feel.sh "$iphone" "$dd" "$test" > "$out/test-$test.log" 2>&1
      echo "$test ended with $?" | tee -a "$out/ends.txt"
      grep -hE "error:|passed|failed" "$out/test-$test.log" | tail -12
      echo "::endgroup::"
    done
  fi
  if has server; then
    [[ -n "$iphone" ]] || iphone="$(phone '^iPhone Air$' see-iphone)"
    for one in local:8080 production:8082; do
      TEST_RUNNER_SPOONJOY_JOURNEY_ACCOUNTS_FILE="$secrets/server-${one%:*}.json" TEST_RUNNER_SPOONJOY_SELF_HOSTED_SERVER="localhost:${one#*:}" \
        run "server-${one%:*}" "$iphone" SpoonjoyJourneys/SeeFixes/testServerOfYourOwn
    done
  fi
  [[ -z "$iphone" ]] || xcrun simctl shutdown "$iphone"
  if has screens; then
    [[ -n "$se" ]] && xcrun simctl boot "$se" && xcrun simctl bootstatus "$se" -b > /dev/null || se="$(phone '^iPhone SE' see-se)"
    TEST_RUNNER_SEE_ACCOUNT=2 run screens-se "$se" SpoonjoyJourneys/SeeFixes/testKitchenAndSearch
    xcrun simctl shutdown "$se"
    ipad="$(phone '^iPad Air 11-inch' see-ipad)"
    TEST_RUNNER_SEE_ACCOUNT=3 run screens-ipad "$ipad" SpoonjoyJourneys/SeeFixes/testKitchenAndSearch
    xcrun simctl shutdown "$ipad"
  fi
  if has duo; then
    duo="$(phone '^iPhone Duo' see-duo)"
    mkdir -p "$RUNNER_TEMP/see-posture"
    open -a "$(xcode-select -p)/../Applications/DeviceHub.app"
    swiftc -O scripts/duo/posture-driver.swift -o "$RUNNER_TEMP/posture-driver"
    sleep 20
    nohup "$RUNNER_TEMP/posture-driver" "$RUNNER_TEMP/see-posture" "$duo" "$out" > "$out/driver.log" 2>&1 &
    export TEST_RUNNER_SPOONJOY_DUO_POSTURE_DIR="$RUNNER_TEMP/see-posture" TEST_RUNNER_SPOONJOY_DUO_SCREENS_DIR="$out"
    run duo "$duo" SpoonjoyDuoJourneys/SeeDuo
    touch "$RUNNER_TEMP/see-posture/stop"
  fi
  cat "$out/devices.txt" "$out/ends.txt"
  # The walks don't pass or fail; a walk that left no notes never ran.
  local empty=0
  for w in $(awk '/ended with/ {print $1}' "$out/ends.txt" | grep -v testSee); do ls "$out"/notes-"$w"*.txt > /dev/null 2>&1 || { echo "::error::$w left no notes"; empty=1; }; done
  return $empty
}

"$1"
