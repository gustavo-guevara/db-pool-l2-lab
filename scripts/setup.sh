#!/usr/bin/env bash
# PostgreSQL database accountsdb, the accounts-api (Maven build) and its systemd unit. Safe to run again.
#   bash scripts/setup.sh
set -euo pipefail
cd "$(dirname "$0")/.."
echo "==> Packages (PostgreSQL, JDK, Maven)"
command -v psql >/dev/null || { sudo apt-get update -qq; sudo apt-get install -y -qq postgresql; }
command -v mvn  >/dev/null || sudo apt-get install -y -qq maven
command -v javac >/dev/null || sudo apt-get install -y -qq openjdk-21-jdk-headless
sudo systemctl start postgresql

echo "==> Database accountsdb and role accounts_app"
pg() { (cd /tmp && sudo -u postgres psql -q -v ON_ERROR_STOP=1 "$@"); }
pg -tc "SELECT 1 FROM pg_roles WHERE rolname='accounts_app'" | grep -q 1 || pg -c "CREATE ROLE accounts_app LOGIN PASSWORD 'accounts_app'"
pg -c "DROP DATABASE IF EXISTS accountsdb WITH (FORCE)"
pg -c "CREATE DATABASE accountsdb OWNER accounts_app"
PGPASSWORD=accounts_app psql -q -h 127.0.0.1 -U accounts_app -d accountsdb -v ON_ERROR_STOP=1 -c "SET client_min_messages=warning" -f sql/schema.sql
echo "    max_connections = $(pg -tAc 'SHOW max_connections')"

echo "==> Build (Maven downloads HikariCP, the PostgreSQL driver and slf4j the first time)"
mvn -q -B clean package -DskipTests
id accounts >/dev/null 2>&1 || sudo useradd --system --no-create-home --shell /usr/sbin/nologin accounts
sudo rm -rf /opt/accounts-api && sudo mkdir -p /opt/accounts-api /etc/accounts-api
sudo cp -r target/classes target/lib /opt/accounts-api/
sudo install -m 644 config/app.properties /etc/accounts-api/
sudo install -m 644 systemd/accounts-api@.service /etc/systemd/system/
sudo systemctl daemon-reload
bash incidents/reset.sh
