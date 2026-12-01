#!/bin/sh
# Measures what Devtop itself costs: CPU time used over a stretch of seconds, as a share of one core,
# and memory footprint (the figure Activity Monitor shows as Memory), sampled every 5 seconds.
#   scripts/perf.sh [seconds]        default 60, against the running Devtop
# Run it once with Devtop's window in front and once with it hidden (⌘H) to compare.
set -e
SECS="${1:-60}"
PID="$(pgrep -x Devtop | head -1)"
[ -n "$PID" ] || { echo "Devtop is not running"; exit 1; }

# ps prints CPU time as [[d-]h:]m:ss.ss; turn it into seconds.
cpu() { ps -o time= -p "$PID" | awk -F'[:-]' '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; print s }'; }
mem() { footprint "$PID" 2>/dev/null | awk '/Footprint:/ { for (i = 1; i <= NF; i++) if ($i == "Footprint:") { v = $(i + 1); u = $(i + 2) } } END { if (u == "KB") v /= 1024; if (u == "GB") v *= 1024; print v }'; }

echo "Devtop $(defaults read "$(dirname "$(dirname "$(ps -o comm= -p "$PID")")")/Info" CFBundleShortVersionString 2>/dev/null) (pid $PID), $(sysctl -n machdep.cpu.brand_string), ${SECS}s"
start="$(cpu)"; peak=0; total=0; n=0; left="$SECS"
while [ "$left" -gt 0 ]; do
  step=5; [ "$left" -lt 5 ] && step="$left"
  sleep "$step"; left=$((left - step))
  m="$(mem)"; [ -n "$m" ] || continue
  total="$(echo "$total + $m" | bc)"; n=$((n + 1))
  peak="$(echo "if ($m > $peak) $m else $peak" | bc)"
done
end="$(cpu)"
echo "$start $end $SECS $total $n $peak" | awk '{ printf "CPU %.2f%% of one core · memory %.0f MB average, %.0f MB peak\n", ($2 - $1) / $3 * 100, ($5 ? $4 / $5 : 0), $6 }'
