# RUNBOOK — accounts-api connection pool (HikariCP → PostgreSQL)

```
customers ──► accounts-api@1 (port 8091) ── pool: 10 connections ──► PostgreSQL accountsdb
                 20 http-worker threads        borrow → query → return       max_connections = 100
```
A request **borrows** a connection from the pool, runs its SQL and **returns** it. If none is free, it **waits**
up to `connectionTimeout` (10 s) and fails with:
`accounts-pool-1 - Connection is not available, request timed out after 10001ms (total=10, active=10, idle=0, waiting=N)`
→ the API answers **503**. That message never means "the database is down": it means connections aren't coming back.

Two views, always compare them:
```bash
bash scripts/status.sh          # everything below at once
bash scripts/pool.sh            # the APP's view: max, total, active (borrowed), idle (free), waiting (threads in line)
bash scripts/dbconn.sh          # the DB's view: connections per application and state (active / idle / idle in transaction)
bash scripts/traffic.sh show    # what customers get (200 / 503 / timeout)
journalctl -u accounts-api@1 -n 20 --no-pager -o cat
sudo -u accounts jstack $(systemctl show -p MainPID --value accounts-api@1) > /tmp/td.txt
```
| App says (pool) | DB says (pg_stat_activity) | Typical cause |
|---|---|---|
| active=10, waiting>0 | 10 × **idle** | Connections borrowed and never returned → **leak** |
| active=10, waiting>0 | 10 × **active**, same long query | **Slow query** holding the pool |
| active=10, waiting>0 | 10 × active, waiting on **Lock** + 1 `idle in transaction` | A **blocking session** |
| total < max, errors at startup | connections = max_connections | **Database connection limit** |

Reset: `bash incidents/reset.sh`.

`000` in the customer results means no HTTP answer: look at the time. ~10–15 s = timeout; ~0.02 s = connection
refused (e.g. during a restart).

---

## INC-01 · 503s after the 3.1 release, database "idle" (connection leak)

**Evidence.**
```bash
bash scripts/pool.sh       # "total":10,"active":10,"idle":0,"waiting":20
bash scripts/dbconn.sh     # accounts-api-1 | idle | 10 conns | longest_in_state 00:00:40
journalctl -u accounts-api@1 -n 5 --no-pager -o cat | grep 'not available'
```
The app says all 10 are **in use**; PostgreSQL says all 10 are **idle** (nothing running). Someone borrowed them and
never gave them back. Nothing will return them: the pool slowly drained after each call to the new endpoint.
Thread dump: every `http-worker` is `TIMED_WAITING` in `com.zaxxer.hikari.pool.HikariPool.getConnection` — in line.

**Find the code that leaks: turn on leak detection** (log a stack trace for any connection borrowed > 5 s):
```bash
sudo sed -i 's/^pool.leakDetectionThresholdMs=.*/pool.leakDetectionThresholdMs=5000/' /etc/accounts-api/app.properties
sudo systemctl restart accounts-api@1            # also gives back the 10 leaked connections (new pool)
curl -s localhost:8091/statement/7; sleep 7
journalctl -u accounts-api@1 -n 30 --no-pager -o cat | grep -A6 'leak detection'
#  WARN ... Connection leak detection triggered for org.postgresql.jdbc.PgConnection@... on thread http-worker-1, stack trace follows
#  java.lang.Exception: Apparent connection leak detected
#      at com.accounts.AccountsApi.statement(AccountsApi.java:109)
sed -n '105,122p' src/main/java/com/accounts/AccountsApi.java   # getConnection() ... ps.close() but never c.close()
```
**Workaround now:** turn the feature off and restart. **Fix (dev):** `try (Connection c = ds.getConnection(); ...)`.
```bash
sudo sed -i 's/^statement.enabled=.*/statement.enabled=false/' /etc/accounts-api/app.properties
sudo systemctl restart accounts-api@1
```
Keep `leakDetectionThreshold` on in production (above your slowest normal query, e.g. 30–60 s): it costs almost nothing.

---

## INC-02 · Customers time out, finance dashboard slow (slow query holds the pool)

**Evidence.**
```bash
bash scripts/pool.sh       # active=10, waiting>0
bash scripts/dbconn.sh     # accounts-api-1 | active | 10 conns
bash scripts/sql.sh -c "SELECT pid, now() - query_start AS running, left(query, 40) AS query
  FROM pg_stat_activity WHERE datname = 'accountsdb' AND state = 'active' ORDER BY running DESC;"
#  10 × SELECT * FROM daily_report()  running 00:00:12 ...
```
Each report holds a connection for 15 s; 12 dashboard tabs take all 10. Balance lookups (a few ms) wait 10 s in
line and fail. The database is working — on the wrong thing. Thread dump: some workers in `dailyReport` reading
from the socket (`RUNNABLE`, waiting for PostgreSQL), the rest `TIMED_WAITING` in `getConnection`.

**Fix now:** stop the source and cancel the running queries:
```bash
pkill -f accounts-load        # in real life: ask finance to close the dashboard / disable the auto-refresh
bash scripts/sql.sh -c "SELECT pid, pg_cancel_backend(pid) FROM pg_stat_activity WHERE datname='accountsdb'
  AND query LIKE '%daily_report%' AND state='active' AND pid <> pg_backend_pid();"
bash scripts/pool.sh          # active drops, waiting 0
```
**Always add `pid <> pg_backend_pid()`** when you filter `pg_stat_activity` by query text: your own query contains
the text too, is `active` while it runs, and would cancel itself (`ERROR: canceling statement due to user request`).
Cancelling alone doesn't fix anything if the source keeps sending: stop the source first.
`pg_cancel_backend` cancels the query (the connection survives and goes back to the pool);
`pg_terminate_backend` would close the connection.
**Permanent (dev/architecture):** a separate small pool (or a read replica) for reports, so slow work can't take
the connections customers need; a `statement_timeout` for report queries; cache the dashboard.

---

## INC-03 · 503s everywhere, CPU idle on both sides (blocked by a lock)

**Evidence.**
```bash
bash scripts/dbconn.sh
#  accounts-api-1 | active              | Lock | 10 conns
#  adhoc-fix      | idle in transaction |      | 1      | 00:01:30
bash scripts/sql.sh -c "SELECT pid, application_name, state, wait_event_type, pg_blocking_pids(pid) AS blocked_by, left(query, 50)
  FROM pg_stat_activity WHERE datname = 'accountsdb' AND pid <> pg_backend_pid() ORDER BY state;"
```
`adhoc-fix` updated account 42 inside a transaction and never committed. Every debit on account 42 waits for that
row lock — **while holding a pool connection**. 10 debits waiting = pool empty = every other request fails too,
even balance reads that the lock doesn't affect. One manual session took the whole API down.

**Fix:** find the owner if you can (P1: don't wait long), then:
```bash
bash scripts/sql.sh -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE application_name = 'adhoc-fix';"
bash scripts/pool.sh       # active falls, waiting 0; the debits completed
```
**Prevention:** `ALTER DATABASE accountsdb SET idle_in_transaction_session_timeout = '5min';` and a `lock_timeout`
for the app (fail fast instead of holding a connection forever).

---

## INC-04 · Scaled to 3 instances: one restarts, others can't connect (database limit)

**Evidence.**
```bash
journalctl -u accounts-api@3 -n 30 --no-pager -o cat | grep -iE 'FATAL|Exception' | head -3
#  ... remaining connection slots are reserved for roles with the SUPERUSER attribute   (or: sorry, too many clients already)
bash scripts/pool.sh                  # @1 total=50, @2 total=47 (short of 50!), @3 not answering
bash scripts/sql.sh -c "SHOW max_connections;"                          # 100
bash scripts/sql.sh -c "SELECT count(*) FROM pg_stat_activity;"         # at the limit
PGPASSWORD=accounts_app psql -h 127.0.0.1 -U accounts_app -d accountsdb -c "SELECT 1"   # the reporting team's error
```
Each pool opens all its connections at startup (minimumIdle = maximumPoolSize). 50 + 50 = 100, but PostgreSQL
allows 100 total and keeps 3 for superusers: @2 got only 47, @3 can't get even one and fails at startup
(systemd restarts it every 5 s). Everyone else — reports, batch jobs — is locked out. Your `sql.sh` still works
because it connects as a superuser, into the reserved slots.

**The rule:** `instances × maximumPoolSize + other clients < max_connections − reserved`. A bigger pool is not faster:
PostgreSQL handles a few dozen active queries well; hundreds of connections mostly wait and use memory.

**Fix:**
```bash
sudo sed -i 's/^pool.maximumPoolSize=.*/pool.maximumPoolSize=25/' /etc/accounts-api/app.properties   # 3 × 25 = 75
sudo systemctl restart accounts-api@1 accounts-api@2 accounts-api@3
sleep 15; bash scripts/pool.sh; bash scripts/dbconn.sh
```
Beyond that: a connection pooler (PgBouncer) in front of PostgreSQL, or raising `max_connections` with the DBA
(it costs memory and needs a restart).
Clean up: `sudo systemctl stop accounts-api@2 accounts-api@3`.

---

## Build notes (found while running the lab)

- `Source option 5 is no longer supported`: Ubuntu's Maven defaults to `maven-compiler-plugin` 3.1, which ignores
  `maven.compiler.release`. The pom pins plugin 3.13.0 with `<release>21</release>`.
- `SLF4J: Defaulting to no-operation (NOP) logger implementation` at startup: HikariCP 5.1 brings `slf4j-api` 1.7,
  which can't see `slf4j-simple` 2.x, so **all Hikari logs (including leak detection) are silently dropped**.
  The pom pins `slf4j-api` 2.0.13. Check with `mvn dependency:tree | grep slf4j`, and build with `mvn clean package`
  so old jars don't stay in `target/lib`.
- On a `multipass mount` folder, `sed -i` fails (`Operation not permitted`): it renames a temp file over the original.
  Write to `/tmp` and `cat /tmp/file > file` instead.

---

## Cheat sheet

| Symptom | Pool (app) | pg_stat_activity (DB) | Fix |
|---|---|---|---|
| Slowly worse after a release | active=max, waiting | all `idle` | Leak detection → line of code; disable feature, restart |
| Timeouts during heavy reports | active=max, waiting | all `active`, same long query | Stop the source, `pg_cancel_backend`; separate pool |
| 503s, CPU idle everywhere | active=max, waiting | `active` waiting on `Lock` + `idle in transaction` | `pg_terminate_backend` the blocker; timeouts |
| New instance won't start | total < max | count = max_connections | Pool size × instances under the limit; PgBouncer |
