#!/usr/bin/env bash
# Waits until a run started by hand may ask for an Xcode 27 Mac: two looks in a row, five minutes apart, with no
# TestFlight, "Feel of TestFlight", merge queue or main Native job queued for one, no TestFlight run still to start, and
# nobody else in the by-hand lane. `quiet.sh once` takes one look. Main's After TestFlight jobs don't count.
set -uo pipefail
look() {
  local runs id kind n waiting=0 lane=0 builds
  runs="$(for s in queued in_progress pending; do gh api "repos/$GITHUB_REPOSITORY/actions/runs?status=$s&per_page=100" --jq '.workflow_runs[] | [.id, .status, .event, .head_branch, .name] | @tsv' || exit 1; done)" || { echo "couldn't read the runs"; return 1; }
  builds="$(awk -F'\t' '$5 ~ /^TestFlight/ && $2 != "in_progress"' <<<"$runs" | sort -u | grep -c .)"
  while IFS=$'\t' read -r id _ event branch name; do
    [[ -z "$id" || "$id" == "${GITHUB_RUN_ID:-none}" ]] && continue
    if [[ "$name" == TestFlight* || "$name" == "Feel of TestFlight"* || "$event" == merge_group || ( "$name" == Native && "$branch" == main ) ]]; then kind=release
    elif [[ "$event" == workflow_dispatch || "$branch" == probe/* ]]; then kind=lane
    else continue; fi
    if [[ "$kind" == release ]]; then
      n="$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$id/jobs?per_page=100" --jq '[.jobs[] | select(.status == "queued" and (.labels | index("xcode-27")))] | length')" || { echo "couldn't read $id"; return 1; }
      waiting=$((waiting + n))
    else
      n="$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$id/jobs?per_page=100" --jq '[.jobs[] | select(.status != "completed" and (.labels | index("xcode-27")))] | length')" || { echo "couldn't read $id"; return 1; }
      lane=$((lane + n))
    fi
    [[ "$n" == 0 ]] || echo "  $kind: $id $name ($branch) $n"
  done < <(sort -u <<<"$runs")
  echo "$(date -u +%H:%M) release jobs waiting for a Mac: $waiting, TestFlight runs still to start: $builds, others in the by-hand lane: $lane"
  [[ "$waiting" == 0 && "$builds" == 0 && "$lane" == 0 ]]
}
if [[ "${1:-}" == once ]]; then look; exit; fi
quiet=0
while :; do
  if look; then quiet=$((quiet + 1)); else quiet=0; fi
  [[ "$quiet" -ge 2 ]] && exit 0
  sleep 300
done
