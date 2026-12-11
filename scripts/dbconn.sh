#!/usr/bin/env bash
# Connections to accountsdb by application and state, as PostgreSQL sees them.
cd /tmp && sudo -u postgres psql -d accountsdb -P pager=off -c "
SELECT application_name AS app, state, wait_event_type AS waiting_on, count(*) AS conns,
       max(date_trunc('second', now() - state_change)) AS longest_in_state
FROM pg_stat_activity WHERE datname = 'accountsdb' AND pid <> pg_backend_pid()
GROUP BY 1, 2, 3 ORDER BY 1, 2;"
