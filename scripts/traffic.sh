#!/usr/bin/env bash
# Normal customer traffic in the background: 5 balance lookups per second on instance 1.
#   bash scripts/traffic.sh start|stop|show      (results in /tmp/accounts_traffic.log)
case "${1:-show}" in
  start)
    pgrep -f accounts-traffic >/dev/null && { echo "traffic already running"; exit 0; }
    nohup bash -c 'exec -a accounts-traffic bash -c "while true; do
        ( echo \"\$(date +%T) \$(curl -s -m 15 -o /dev/null -w %{http_code}:%{time_total} localhost:8091/accounts/\$((RANDOM % 1000 + 1)))\" ) &
        sleep 0.2; done"' >> /tmp/accounts_traffic.log 2>&1 &
    echo "traffic started" ;;
  stop) pkill -f accounts-traffic; echo "traffic stopped" ;;
  show)
    echo "last 10 seconds of customer traffic (http code: count):"
    tail -n 50 /tmp/accounts_traffic.log 2>/dev/null | awk '{split($2, a, ":"); c[a[1]]++; t[a[1]] += a[2]}
      END {for (k in c) printf "  %s: %d requests, avg %.2fs\n", (k=="000" ? "no answer (000: timeout or refused)" : k), c[k], t[k]/c[k]}' ;;
esac
