#!/bin/bash
# Scratch only: every 30 s, what this Mac is busy with, into $1/samples.txt. Process names only, never their arguments.
# A starved Mac answers late: when each sample has taken over 10 s to gather for 10 minutes, it stops the walk.
out="$1"; slow_since=""
while true; do
  began=$(date +%s)
  {
    echo "=== $(date -u +%H:%M:%SZ) load$(uptime | sed 's/.*load averages*://') | $(sysctl -n vm.swapusage)"
    vm_stat | grep -E "Pages (free|occupied by compressor)|Swapins|Swapouts|Pageouts" | tr -s ' ' | paste -sd'|' -
    echo "-- cpu"; ps -Axo pcpu=,rss=,etime=,comm= -r | head -14 | awk '{n=split($4,p,"/"); print $1, int($2/1024)"MB", $3, p[n]}'
    echo "-- memory"; ps -Axo rss=,comm= -m | head -8 | awk '{n=split($2,p,"/"); print int($1/1024)"MB", p[n]}'
    echo "processes: $(ps -Ax | wc -l)"
  } >> "$out/samples.txt" 2>&1
  now=$(date +%s); took=$((now - began)); echo "gathered in $took s" >> "$out/samples.txt"
  if [ "$took" -gt 10 ]; then slow_since="${slow_since:-$began}"; else slow_since=""; fi
  if [ -n "$slow_since" ] && [ $((now - slow_since)) -ge 600 ]; then
    echo "STARVED for 10 minutes: stopping the walk" >> "$out/samples.txt"; pkill -TERM -f "two-phones.py run"; exit 0
  fi
  sleep 30
done
