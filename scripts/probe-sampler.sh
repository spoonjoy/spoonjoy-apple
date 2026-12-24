#!/bin/bash
# Scratch only: every 30 s, what this Mac is busy with. Process names only, never their arguments.
while true; do
  echo "=== $(date -u +%H:%M:%SZ) load$(uptime | sed 's/.*load averages*://') | $(sysctl -n vm.swapusage)"
  vm_stat | grep -E "Pages (free|occupied by compressor)|Swapins|Swapouts|Pageouts" | tr -s ' ' | paste -sd'|' -
  echo "-- cpu"; ps -Axo pcpu=,rss=,etime=,comm= -r | head -14 | awk '{n=split($4,p,"/"); print $1, int($2/1024)"MB", $3, p[n]}'
  echo "-- memory"; ps -Axo rss=,comm= -m | head -8 | awk '{n=split($2,p,"/"); print int($1/1024)"MB", p[n]}'
  echo "processes: $(ps -Ax | wc -l)"
  sleep 30
done
