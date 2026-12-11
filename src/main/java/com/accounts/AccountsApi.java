package com.accounts;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import com.zaxxer.hikari.HikariConfig;
import com.zaxxer.hikari.HikariDataSource;
import com.zaxxer.hikari.HikariPoolMXBean;

import java.io.FileInputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.SQLTransientConnectionException;
import java.sql.Statement;
import java.time.LocalTime;
import java.time.format.DateTimeFormatter;
import java.util.Properties;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * accounts-api: account balances, debits, statements and a daily report over PostgreSQL,
 * through a HikariCP connection pool. Instance N listens on port 8090+N.
 */
public class AccountsApi {
    static HikariDataSource ds;
    static Properties cfg = new Properties();
    static final DateTimeFormatter F = DateTimeFormatter.ofPattern("HH:mm:ss.SSS");

    public static void main(String[] args) throws Exception {
        int instance = args.length > 0 ? Integer.parseInt(args[0]) : 1;
        try (FileInputStream in = new FileInputStream(args.length > 1 ? args[1] : "/etc/accounts-api/app.properties")) {
            cfg.load(in);
        }
        HikariConfig hc = new HikariConfig();
        hc.setPoolName("accounts-pool-" + instance);
        hc.setJdbcUrl(cfg.getProperty("db.url") + "?ApplicationName=accounts-api-" + instance);
        hc.setUsername(cfg.getProperty("db.user"));
        hc.setPassword(cfg.getProperty("db.password"));
        hc.setMaximumPoolSize(Integer.parseInt(cfg.getProperty("pool.maximumPoolSize", "10")));
        hc.setConnectionTimeout(Long.parseLong(cfg.getProperty("pool.connectionTimeoutMs", "10000")));
        hc.setLeakDetectionThreshold(Long.parseLong(cfg.getProperty("pool.leakDetectionThresholdMs", "0")));
        ds = new HikariDataSource(hc);                       // opens the pool; fails here if the DB refuses

        AtomicInteger n = new AtomicInteger();
        HttpServer server = HttpServer.create(new InetSocketAddress(8090 + instance), 200);
        server.setExecutor(Executors.newFixedThreadPool(20, r -> new Thread(r, "http-worker-" + n.incrementAndGet())));
        server.createContext("/health", ex -> send(ex, 200, "OK\n"));
        server.createContext("/pool", AccountsApi::pool);
        server.createContext("/accounts/", ex -> handle(ex, () -> {
            String[] p = ex.getRequestURI().getPath().split("/");          // /accounts/{id}[/debit]
            int id = Integer.parseInt(p[2]);
            return p.length > 3 && p[3].equals("debit") ? debit(id) : balance(id);
        }));
        server.createContext("/statement/", ex -> handle(ex, () -> statement(Integer.parseInt(ex.getRequestURI().getPath().split("/")[2]))));
        server.createContext("/reports/daily", ex -> handle(ex, AccountsApi::dailyReport));
        server.start();
        log("INFO", "accounts-api-" + instance + " on :" + (8090 + instance) + ", pool max=" + hc.getMaximumPoolSize()
                + " connectionTimeout=" + hc.getConnectionTimeout() + "ms leakDetection=" + hc.getLeakDetectionThreshold() + "ms");
    }

    interface Work { String run() throws Exception; }

    static void handle(HttpExchange ex, Work w) {
        try {
            send(ex, 200, w.run());
        } catch (SQLTransientConnectionException e) {          // the pool could not give us a connection in time
            log("ERROR", ex.getRequestURI() + " -> " + e.getMessage());
            send(ex, 503, "{\"error\":\"database busy\"}\n");
        } catch (SQLException e) {
            log("ERROR", ex.getRequestURI() + " -> SQL " + e.getSQLState() + " " + e.getMessage());
            send(ex, 500, "{\"error\":\"database error\"}\n");
        } catch (Exception e) {
            log("ERROR", ex.getRequestURI() + " -> " + e);
            send(ex, 400, "{\"error\":\"bad request\"}\n");
        }
    }

    static String balance(int id) throws SQLException {
        try (Connection c = ds.getConnection();
             PreparedStatement ps = c.prepareStatement("SELECT owner, balance FROM accounts WHERE id = ?")) {
            ps.setInt(1, id);
            try (ResultSet rs = ps.executeQuery()) {
                return rs.next() ? "{\"id\":" + id + ",\"owner\":\"" + rs.getString(1) + "\",\"balance\":" + rs.getBigDecimal(2) + "}\n"
                                 : "{\"error\":\"not found\"}\n";
            }
        }
    }

    static String debit(int id) throws SQLException {
        try (Connection c = ds.getConnection()) {
            c.setAutoCommit(false);
            try (PreparedStatement ps = c.prepareStatement("UPDATE accounts SET balance = balance - 1 WHERE id = ?")) {
                ps.setInt(1, id);
                ps.executeUpdate();
            }
            c.commit();
            return "{\"id\":" + id + ",\"debited\":1}\n";
        }
    }

    /** Release 3.1: last 20 transfers of an account. */
    static String statement(int id) throws SQLException {
        if (!Boolean.parseBoolean(cfg.getProperty("statement.enabled", "true"))) return "{\"error\":\"statement disabled\"}\n";
        Connection c = ds.getConnection();
        PreparedStatement ps = c.prepareStatement(
                "SELECT count(*), coalesce(sum(amount), 0) FROM (SELECT amount FROM transfers WHERE account_id = ? ORDER BY created_at DESC LIMIT 20) t");
        ps.setInt(1, id);
        ResultSet rs = ps.executeQuery();
        rs.next();
        String out = "{\"id\":" + id + ",\"transfers\":" + rs.getInt(1) + ",\"total\":" + rs.getBigDecimal(2) + "}\n";
        rs.close();
        ps.close();
        return out;
    }

    static String dailyReport() throws SQLException {
        try (Connection c = ds.getConnection(); Statement st = c.createStatement();
             ResultSet rs = st.executeQuery("SELECT * FROM daily_report()")) {
            rs.next();
            return "{\"transfers\":" + rs.getLong(1) + ",\"total\":" + rs.getBigDecimal(2) + "}\n";
        }
    }

    static void pool(HttpExchange ex) {
        HikariPoolMXBean m = ds.getHikariPoolMXBean();
        send(ex, 200, "{\"pool\":\"" + ds.getPoolName() + "\",\"max\":" + ds.getMaximumPoolSize() + ",\"total\":" + m.getTotalConnections()
                + ",\"active\":" + m.getActiveConnections() + ",\"idle\":" + m.getIdleConnections()
                + ",\"waiting\":" + m.getThreadsAwaitingConnection() + "}\n");
    }

    static void send(HttpExchange ex, int code, String body) {
        try {
            byte[] b = body.getBytes(StandardCharsets.UTF_8);
            ex.getResponseHeaders().set("Content-Type", "application/json");
            ex.sendResponseHeaders(code, b.length);
            try (OutputStream os = ex.getResponseBody()) { os.write(b); }
        } catch (Exception ignored) { }
    }

    static void log(String level, String msg) {
        System.out.println(LocalTime.now().format(F) + " " + level + " [" + Thread.currentThread().getName() + "] " + msg);
    }
}
