#!/bin/bash
# Fetches the Swift packages before a job builds, trying up to three times. GitHub sometimes drops the clone of a
# public package partway, and that failed whole merge-queue runs before anything compiled (#313).
set -uo pipefail

delay="${FETCH_RETRY_SECONDS:-15}"
for attempt in 1 2 3; do
  if [[ "$attempt" -eq 1 ]]; then
    if swift package resolve; then
      exit 0
    fi
  elif swift package --disable-dependency-cache resolve; then
    exit 0
  fi
  if [[ "$attempt" -lt 3 ]]; then
    echo "::warning::Fetching the Swift packages failed on attempt $attempt of 3 (#313). Retrying without SwiftPM's shared dependency cache in ${delay} s."
    # SwiftPM can mask the clone error while validating a missing shared-cache repository.
    rm -rf .build/repositories
    sleep "$delay"
  fi
done
echo "::error::Fetching the Swift packages failed three times. The errors are above."
exit 1
