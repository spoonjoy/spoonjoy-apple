#!/bin/bash
# Fetches the Swift packages before a job builds, trying up to three times. GitHub sometimes drops the clone of a
# public package partway, and that failed whole merge-queue runs before anything compiled (#313).
set -uo pipefail

delay="${FETCH_RETRY_SECONDS:-15}"
for attempt in 1 2 3; do
  if swift package resolve; then
    exit 0
  fi
  if [[ "$attempt" -lt 3 ]]; then
    echo "::warning::Fetching the Swift packages failed on attempt $attempt of 3 (#313). Trying again in ${delay} s."
    # What a dropped clone leaves behind can fail the next attempt too.
    rm -rf .build/repositories
    # Ari's Mac shares this cache with his other work.
    [[ "${RUNNER_ENVIRONMENT:-}" == "self-hosted" ]] || rm -rf "$HOME/Library/Caches/org.swift.swiftpm/repositories"
    sleep "$delay"
  fi
done
echo "::error::Fetching the Swift packages failed three times. The errors are above."
exit 1
