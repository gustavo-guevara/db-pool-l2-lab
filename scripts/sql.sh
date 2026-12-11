#!/usr/bin/env bash
# psql on accountsdb as the postgres superuser (sees every session).  bash scripts/sql.sh [-c "..."]
cd /tmp && exec sudo -u postgres psql -d accountsdb -P pager=off "$@"
