#!/usr/bin/env bash
# Throwaway (spoonjoy-apple#685). Runs one UI test on a fresh QA account and says what it did.
#   probe-check.sh red|green NAME TEST 'PATTERN' ACCOUNTS -- xcodebuild destination and extra flags...
# red: passes only if the test fails with PATTERN in its output. green: passes only if the test passes.
# One more try when it did neither, on a new account: a simulator that never launched the app proves nothing.
set -uo pipefail
want="$1" name="$2" test="$3" pattern="$4" count="$5"
shift 6
out="$RUNNER_TEMP/out" secrets="$RUNNER_TEMP/secrets"
mkdir -p "$out" "$secrets"
ok=1
for try in 1 2; do
  accounts="$secrets/$name-$try.json" log="$out/$name-$try.log"
  scripts/journey-qa-accounts.sh create --base-url "$SPOONJOY_QA_BASE_URL" --count "$count" --out "$accounts" || {
    scripts/journey-qa-accounts.sh rotate --base-url "$SPOONJOY_QA_BASE_URL" --accounts "$accounts"
    echo "VERDICT $name, try $try: no QA account, so nothing ran"
    continue
  }
  export TEST_RUNNER_SPOONJOY_JOURNEY_ACCOUNTS_FILE="$accounts"
  export TEST_RUNNER_SPOONJOY_JOURNEY_SUMMARY_FILE="$GITHUB_STEP_SUMMARY"
  xcodebuild test-without-building -project Spoonjoy.xcodeproj -scheme "Spoonjoy iOS" -configuration BootstrapDebug \
    -only-testing:"$test" -derivedDataPath "$RUNNER_TEMP/DerivedData" \
    -parallel-testing-enabled NO -test-timeouts-enabled YES \
    -default-test-execution-time-allowance 1200 -maximum-test-execution-time-allowance 1320 \
    -collect-test-diagnostics never -resultBundlePath "$RUNNER_TEMP/$name-$try.xcresult" "$@" 2>&1 | tee "$log"
  status="${PIPESTATUS[0]}"
  scripts/journey-qa-accounts.sh rotate --base-url "$SPOONJOY_QA_BASE_URL" --accounts "$accounts" || exit 1
  scripts/journey-qa-accounts.sh scan --accounts "$accounts" "$log" || { rm -f "$log"; exit 1; }
  rm -f "$accounts"
  said="$(grep -E ': error: ' "$log" | grep -E "$pattern" | head -n 3)"
  ran="$(grep -cE "^Test Case .* (passed|failed) \(" "$log")"
  {
    echo "### $name, try $try: wanted $want, xcodebuild exit $status, tests finished: $ran"
    grep -E ': error: ' "$log" | cut -c1-1200 | sed 's/^/    /' | head -n 6
  } | tee -a "$GITHUB_STEP_SUMMARY"
  if [[ "$want" == red && "$status" != 0 && -n "$said" ]]; then echo "VERDICT $name: red for the reason it was written"; ok=0; break; fi
  if [[ "$want" == green && "$status" == 0 && "$ran" -gt 0 ]]; then echo "VERDICT $name: green"; ok=0; break; fi
  # Red without its own message, or red when green was wanted because its own check fired: that is an answer.
  if [[ "$want" == red && "$status" == 0 && "$ran" -gt 0 ]]; then echo "VERDICT $name: PASSED ON THE OLD CODE, so it doesn't catch the fault"; break; fi
  if [[ "$want" == green && -n "$said" ]]; then echo "VERDICT $name: RED WITH THE FIX"; break; fi
  echo "VERDICT $name, try $try: neither; the run says nothing about the check"
done
exit "$ok"
