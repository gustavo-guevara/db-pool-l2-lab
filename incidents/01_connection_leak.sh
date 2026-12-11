#!/usr/bin/env bash
# INC-01: release 3.1 published GET /statement/{id}. The mobile app starts using it.
pgrep -f accounts-traffic >/dev/null || bash "$(dirname "$0")/../scripts/traffic.sh" start >/dev/null
nohup bash -c 'exec -a accounts-load bash -c "for i in \$(seq 1 15); do curl -s -m 15 -o /dev/null localhost:8091/statement/\$((RANDOM % 1000 + 1)); sleep 3; done"' >/dev/null 2>&1 &
sleep 50
echo ">>> $(date +%T) Ticket (P1, monitoring): 'accounts-api returns 503 for every customer. It started slowly after the 3.1 release.'"
echo ">>> 'The database team says PostgreSQL is idle and healthy.'  Follow RUNBOOK.md INC-01."
