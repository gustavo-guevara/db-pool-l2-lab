#!/usr/bin/env bash
# INC-03: someone starts a manual correction on account 42 and goes to lunch. Account 42 is a busy merchant.
pgrep -f accounts-traffic >/dev/null || bash "$(dirname "$0")/../scripts/traffic.sh" start >/dev/null
( cd /tmp && sudo -u postgres PGAPPNAME=adhoc-fix psql -q -d accountsdb <<'SQL'
BEGIN;
UPDATE accounts SET balance = balance + 0 WHERE id = 42;
\! sleep 300
ROLLBACK;
SQL
) > /dev/null 2>&1 &
sleep 2
nohup bash -c 'exec -a accounts-load bash -c "for i in \$(seq 1 20); do curl -s -m 60 -o /dev/null -X POST localhost:8091/accounts/42/debit & sleep 1; done; wait"' >/dev/null 2>&1 &
sleep 25
echo ">>> $(date +%T) Ticket (P1, monitoring): 'accounts-api: 503s everywhere. CPU idle on the app and on the database.'"
echo ">>> 'Nothing was deployed today.'  Follow RUNBOOK.md INC-03. (The stuck session lives ~5 minutes.)"
