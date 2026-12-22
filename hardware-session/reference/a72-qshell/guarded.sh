#!/usr/bin/env bash
# guarded.sh CMD... : wait until 1-min load < 52 and available RAM > 150 GB, then run CMD.
while :; do
  load=$(cut -d' ' -f1 /proc/loadavg)
  avail=$(awk '/MemAvailable/{print int($2/1048576)}' /proc/meminfo)
  if awk -v l="$load" 'BEGIN{exit !(l < 52)}' && [ "$avail" -gt 150 ]; then break; fi
  echo "$(date +%T) waiting: load $load avail ${avail}G"; sleep 60
done
echo "$(date +%T) launching: load $load avail ${avail}G"
exec "$@"
