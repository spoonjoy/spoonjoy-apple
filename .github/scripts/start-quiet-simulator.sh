#!/bin/bash
# Starts a new simulator without its first-day jobs (indexing, widgets, photo analysis), and deletes the one before it.
# Later steps find it in $UDID. For a GitHub-hosted runner, after the build: it uses Ouro UI for Apple's ci-simulator.py from there.
#
# With those jobs, Feel's first five iPhone checks each ran out of time without starting a test, and the last of them never got
# past shutting the first phone down (#843). So Ouro's end() removes it: it gives a hung shutdown 30 s, then kills its processes.
#
# Usage: start-quiet-simulator.sh DERIVED_DATA NAME "DEVICE|ANOTHER DEVICE"
set -euo pipefail

simulator="$1/SourcePackages/checkouts/ouro-ui-apple/scripts/ci-simulator.py"
if [[ -n "${UDID:-}" ]]; then
  python3 -I -c 'import runpy, sys; runpy.run_path(sys.argv[1])["end"](sys.argv[2])' "$simulator" "$UDID"
fi
export OURO_SIM_DEVICE="$3"
python3 -I "$simulator" start "$2" --no-first-boot-jobs
UDID="$(sed -n 's/^UDID=//p' "$GITHUB_ENV" | tail -1)"
export UDID
python3 -I "$simulator" wait "$2" 240 --no-first-boot-jobs
