# db-pool-l2-lab

**Level: Advanced.** Hands-on lab for **L2 support of Java apps on a database**: the classic
`Connection is not available, request timed out` — is it the app or the database?

`accounts-api` is a Java 21 service (systemd, port 809N) that talks to PostgreSQL through a
**HikariCP** connection pool, with background customer traffic. Four incidents empty the pool in four different ways.

| Incident | Symptom | Skills |
|---|---|---|
| INC-01 | 503s growing after a release, database idle | Connection leak: pool vs `pg_stat_activity`, thread dumps, Hikari `leakDetectionThreshold` → exact line of code |
| INC-02 | Customers time out while finance runs a dashboard | Slow queries holding the pool, `pg_cancel_backend`, separating workloads |
| INC-03 | 503s everywhere, CPU idle on app and DB | Row lock from an `idle in transaction` session, `pg_blocking_pids`, `pg_terminate_backend` |
| INC-04 | Scaled to 3 instances, one keeps restarting | Pool size × instances vs `max_connections`, reserved slots, sizing rule |

## Start (Ubuntu with PostgreSQL 16, Java 21, Maven)

```bash
bash scripts/setup.sh                   # database accountsdb, Maven build, systemd unit, customer traffic
bash scripts/status.sh                  # pool (app view), connections (DB view), customer results
bash incidents/01_connection_leak.sh    # read the ticket, investigate
bash incidents/reset.sh                 # back to healthy
```
Solutions: `RUNBOOK.md`. All data is synthetic.

## Layout

```
pom.xml                         HikariCP 5.1, PostgreSQL JDBC 42.7, slf4j-simple
src/main/java/.../AccountsApi   balance, debit, statement (release 3.1), daily report, /pool metrics
sql/schema.sql                  accounts, transfers, daily_report()
config/app.properties           pool size, connection timeout, leak detection, feature flag
systemd/accounts-api@.service   one unit per instance (port 8090 + N)
scripts/                        setup, status, pool, dbconn, sql, traffic
incidents/                      01..04 + reset
```
