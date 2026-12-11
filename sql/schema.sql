-- accountsdb: accounts, transfers and the finance report function. Synthetic data. Run as accounts_app.
DROP TABLE IF EXISTS transfers, accounts CASCADE;
CREATE TABLE accounts (id INT PRIMARY KEY, owner TEXT NOT NULL, balance NUMERIC(12,2) NOT NULL);
CREATE TABLE transfers (id BIGSERIAL PRIMARY KEY, account_id INT NOT NULL REFERENCES accounts(id),
                        amount NUMERIC(12,2) NOT NULL, created_at TIMESTAMPTZ NOT NULL);
CREATE INDEX idx_transfers_account ON transfers (account_id, created_at);

INSERT INTO accounts SELECT i, 'Customer ' || i, 10000 FROM generate_series(1, 1000) i;
INSERT INTO transfers (account_id, amount, created_at)
SELECT 1 + (i * 7919) % 1000, round((10 + (i * 37) % 990)::numeric, 2), now() - (i % 10000) * interval '1 minute'
FROM generate_series(1, 50000) i;

-- Finance's daily report. It scans a lot of history: about 15 seconds per call.
CREATE OR REPLACE FUNCTION daily_report() RETURNS TABLE (transfers BIGINT, total NUMERIC) AS $$
BEGIN
  PERFORM pg_sleep(15);
  RETURN QUERY SELECT count(*), sum(t.amount) FROM transfers t;
END;
$$ LANGUAGE plpgsql;
ANALYZE accounts, transfers;
