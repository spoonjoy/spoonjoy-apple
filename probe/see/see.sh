#!/usr/bin/env bash
# Throwaway for spoonjoy-apple#767. Builds the release checked out in release/ with the walks laid over its journeys,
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
  only=(-only-testing:SpoonjoyJourneys)
  xcrun -sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=26.0 -dynamiclib -fobjc-arc \
    -framework Foundation -framework UIKit -framework UserNotifications "$root/probe/see/stand-in.m" -o "$RUNNER_TEMP/stand-in.dylib"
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
  has "$1" || return 0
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
  export TEST_RUNNER_SPOONJOY_JOURNEY_ACCOUNTS_FILE="$secrets/accounts.json" TEST_RUNNER_SEE_STAND_IN="$RUNNER_TEMP/stand-in.dylib"
  local iphone; iphone="$(phone '^iPhone Air$' see-iphone)"
  LIMIT=1500 run clear "$iphone" SpoonjoyJourneys/SeeFixes/testClearProgress
  LIMIT=2100 run notifications "$iphone" SpoonjoyJourneys/SeeFixes/testNotifications
  cat "$out/wire-notifications.txt" 2>/dev/null
  LIMIT=1500 run signout "$iphone" SpoonjoyJourneys/SeeFixes/testSignOutOutsideTheKitchen
  LIMIT=1500 run covers "$iphone" SpoonjoyJourneys/SeeFixes/testCovers
  cat "$out/devices.txt" "$out/ends.txt"
  local empty=0
  for w in $(awk '/ended with/ {print $1}' "$out/ends.txt"); do ls "$out"/notes-"$w"*.txt > /dev/null 2>&1 || { echo "::error::$w left no notes"; empty=1; }; done
  return $empty
}

"$1"
