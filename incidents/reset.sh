#!/usr/bin/env bash
# Healthy state: one instance, default config, no stray sessions, customer traffic running.
cd "$(dirname "$0")/.."
bash scripts/traffic.sh stop >/dev/null 2>&1
pkill -f accounts-load 2>/dev/null
sudo systemctl stop 'accounts-api@*' 2>/dev/null; sudo systemctl reset-failed 'accounts-api@*' 2>/dev/null
(cd /tmp && sudo -u postgres psql -q -d accountsdb -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity
   WHERE datname='accountsdb' AND pid <> pg_backend_pid()" >/dev/null)
(cd /tmp && sudo -u postgres psql -q -d accountsdb -c "UPDATE accounts SET balance = 10000" >/dev/null)
sudo install -m 644 config/app.properties /etc/accounts-api/
rm -f /tmp/accounts_traffic.log
sudo systemctl start accounts-api@1
for i in $(seq 1 30); do curl -sf -m 2 localhost:8091/health >/dev/null && break; sleep 1; done
bash scripts/traffic.sh start >/dev/null
sleep 5
bash scripts/status.sh
