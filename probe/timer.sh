#!/bin/bash
# Tries spoonjoy-apple#728 in one release: timer.sh <folder of the release's source> <folder of build 197's tests>
set -u
cd "$1"
echo "=== BUILD $BUILD, commit $(git rev-parse HEAD)"
swift build --product spoonjoy-reins 2>&1 | tail -3
reins="$(swift build --show-bin-path)/spoonjoy-reins"
test -x "$reins" || { echo "PROBE BROKEN: spoonjoy-reins did not build"; exit 1; }
start='do startCooking {"id":"recipe_lemon_pantry_pasta"}'
open='do openRecipe {"id":"recipe_lemon_pantry_pasta"}'
try() {
  echo "--- $1"; shift
  "$reins" "$@" > out.txt 2> err.txt; code=$?
  python3 "$PROBE/kitchen.py" "$code" < out.txt
  head -c 600 err.txt
}
try "the report's own steps" "$start" 'do startTimer' 'do goBack'
try "nothing but opened and closed" "$start" 'do goBack'
try "a step turned, no timer" "$start" 'do nextStep' 'do goBack'
try "timer started, then cancelled in cook mode" "$start" 'do startTimer' 'do goBack' "$start" 'do cancelTimer' 'do goBack'
try "timer started, cancelled, started again" "$start" 'do startTimer' 'do cancelTimer' 'do startTimer' 'do goBack'
try "timer started and a step turned, then cancelled" "$start" 'do startTimer' 'do nextStep' 'do previousStep' 'do cancelTimer' 'do goBack'
try "timer started, then Finish cooking" "$start" 'do startTimer' 'do nextStep' 'do nextStep' 'do finishCooking' 'do goBack'
try "timer started, finished, then Keep cooking" "$start" 'do startTimer' 'do nextStep' 'do nextStep' 'do finishCooking' 'do keepCooking' 'do goBack'
try "timer started, finished, then started over by cooking again" "$start" 'do startTimer' 'do nextStep' 'do nextStep' 'do finishCooking' 'do goBack' "$start" 'do goBack'
try "timer started and an ingredient ticked, then Clear progress on the recipe page" "$open" 'do toggleIngredient {"id":"ingredient_lemon_pasta_salt"}' 'do startCooking' 'do startTimer' 'do goBack' 'do clearProgress' 'do goBack'
try "only a timer, then Clear progress on the recipe page" "$start" 'do startTimer' 'do goBack' "$open" 'do clearProgress' 'do goBack'
try "only a timer, then cancelled on the recipe page" "$start" 'do startTimer' 'do goBack' "$open" 'do cancelTimer {"step":"step_lemon_pasta_1"}' 'do goBack'
try "timer started, app left for the Home Screen and opened again" "$start" 'do startTimer' 'do leaveApp' 'do returnToApp' 'do goBack'
rm -f out.txt err.txt

echo "=== Build $BUILD: build 197's own timer tests (rung timer, relaunch, another chef, someone who signs in)"
tests=Tests/SpoonjoyReinsTests
if ! test -f "$tests/CookTimerCountsAsCookingJourneyTests.swift"; then
  echo "(copied in from build 197; the app's code is unchanged)"
  cp "$2/$tests/CookTimerCountsAsCookingJourneyTests.swift" "$2/$tests/CookTimerOwnerJourneyTests.swift" "$tests/"
fi
git status --short
swift test --disable-xctest --filter CookTimerCountsAsCookingJourney 2>&1 | grep -E 'error:|Test .*(passed|failed|recorded)|↳|test run|Test run' | cut -c1-700
echo "=== end of build $BUILD"
