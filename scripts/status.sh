#!/usr/bin/env bash
# Everything at a glance: services, pool (app view), connections (DB view), customer traffic results.
cd "$(dirname "$0")"
echo "== services"; for i in 1 2 3; do s=$(systemctl is-active accounts-api@$i); [ "$s" != inactive ] && echo "  accounts-api@$i  $s"; done
echo "== pool (app)"; bash pool.sh | sed 's/^/  /'
echo "== connections (database)"; bash dbconn.sh | sed 's/^/  /'
echo "== customers"; bash traffic.sh show | tail -n +2
