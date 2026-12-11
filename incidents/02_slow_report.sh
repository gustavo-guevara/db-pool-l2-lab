#!/usr/bin/env bash
# INC-02: finance opens the new dashboard: 12 tabs, each calls /reports/daily (15 s per call).
pgrep -f accounts-traffic >/dev/null || bash "$(dirname "$0")/../scripts/traffic.sh" start >/dev/null
nohup bash -c 'exec -a accounts-load bash -c "for r in 1 2 3 4 5; do for i in \$(seq 1 12); do curl -s -m 40 -o /dev/null localhost:8091/reports/daily & done; wait; done"' >/dev/null 2>&1 &
sleep 20
echo ">>> $(date +%T) Ticket (P1, customer service): 'Customers can't see their balance, the app times out.'"
echo ">>> 'Finance is also complaining that the new dashboard is very slow.'  Follow RUNBOOK.md INC-02."
