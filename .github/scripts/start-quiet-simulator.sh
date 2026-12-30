#!/bin/bash
# Starts a new simulator without its first-day jobs (indexing, widgets, photo analysis), and shuts down the one before it.
# Later steps find it in $UDID. For a GitHub-hosted runner, after the build: it uses Ouro UI for Apple's ci-simulator.py from there.
#
# With those jobs running, 554 threads waited for the Mac's 3 cores and none of Feel's iPhone checks started a test in over two
# hours; four other runs lost their Mac (#843).
#
# Usage: start-quiet-simulator.sh DERIVED_DATA NAME "DEVICE|ANOTHER DEVICE"
set -euo pipefail

simulator="$1/SourcePackages/checkouts/ouro-ui-apple/scripts/ci-simulator.py"
[[ -z "${UDID:-}" ]] || xcrun simctl shutdown "$UDID" || true
export OURO_SIM_DEVICE="$3"
python3 -I "$simulator" start "$2" --no-first-boot-jobs
UDID="$(sed -n 's/^UDID=//p' "$GITHUB_ENV" | tail -1)"
export UDID
python3 -I "$simulator" wait "$2" 240 --no-first-boot-jobs
