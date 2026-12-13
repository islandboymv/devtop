import XCTest
@testable import Engine

final class DBBrowserTests: XCTestCase {
    func testOnlyQueriesThatReadAreAllowed() {
        for ok in ["SELECT 1", "select * from users;", "  WITH t AS (SELECT 1) SELECT * FROM t", "SHOW TABLES", "EXPLAIN SELECT 1",
                   "select ';' as semi", "select 1 -- ; drop table x", "select /* ; */ 1", "select $$;$$", "DESCRIBE users", "(SELECT 1)"] {
            XCTAssertNil(DBBrowser.refusal(ok), ok)
        }
        for bad in ["", ";", "DELETE FROM users", "drop table users", "update users set a=1", "SELECT 1; DROP TABLE users",
                    "insert into t values (1)", "SET default_transaction_read_only = off", "select * into outfile '/tmp/x' from t",
                    "select * from t for update", "WITH d AS (DELETE FROM t RETURNING *) SELECT * FROM d", "EXPLAIN ANALYZE DELETE FROM t",
                    "COPY t TO '/tmp/x'", "CALL wipe()", "select 1; select 2"] {
            XCTAssertNotNil(DBBrowser.refusal(bad), bad)
        }
    }

    func testPostgresCSVKeepsNullApartFromEmptyText() {
        let r = DBBrowser.parseCSV("id,name,note\n1,\"Ali, Jr\",\n2,\"\",\"line1\nline2 \"\"q\"\"\"\n")
        XCTAssertEqual(r.columns, ["id", "name", "note"])
        XCTAssertEqual(r.rows.count, 2)
        XCTAssertEqual(r.rows[0], ["1", "Ali, Jr", nil])
        XCTAssertEqual(r.rows[1], ["2", "", "line1\nline2 \"q\""])
    }

    func testMySQLBatchOutputIsUnescaped() {
        let r = DBBrowser.parseTabs("id\tname\tbio\n1\tSara\tNULL\n2\ta\\tb\tx\\ny\\\\z\n")
        XCTAssertEqual(r.columns, ["id", "name", "bio"])
        XCTAssertEqual(r.rows[0], ["1", "Sara", nil])
        XCTAssertEqual(r.rows[1], ["2", "a\tb", "x\ny\\z"])
    }

    func testCSVExportQuotesWhatNeedsIt() {
        let r = DBBrowser.Result(columns: ["a", "b"], rows: [["1", "x,y"], [nil, "say \"hi\""]])
        XCTAssertEqual(r.csv(), "a,b\n1,\"x,y\"\n,\"say \"\"hi\"\"\"\n")
    }

    func testTablePagesAreQuotedAndLimited() {
        let pg = DBServer(id: "t", name: "t", type: "PostgreSQL", version: "17", port: 5432, running: true, managed: false)
        let my = DBServer(id: "t", name: "t", type: "MySQL", version: "8", port: 3306, running: true, managed: false)
        let t = DBBrowser.Table(schema: "app", name: "we\"ird", rows: nil)
        XCTAssertEqual(DBBrowser.select(pg, table: t, filter: " id > 3 ", sort: ("created at", false), offset: 500),
                       "SELECT * FROM \"app\".\"we\"\"ird\" WHERE id > 3 ORDER BY \"created at\" DESC LIMIT 500 OFFSET 500")
        XCTAssertEqual(DBBrowser.select(my, table: .init(schema: nil, name: "a`b", rows: nil), filter: "", sort: nil, offset: -5),
                       "SELECT * FROM `a``b` LIMIT 500 OFFSET 0")
    }
}

/// Against real local servers, only when DEVTOP_LIVE_DB=1: reads, and checks that writes are refused by the server too.
final class DBBrowserLiveTests: XCTestCase {
    func testLive() throws {
        let e = ProcessInfo.processInfo.environment
        guard e["DEVTOP_LIVE_DB"] == "1" else { throw XCTSkip("set DEVTOP_LIVE_DB=1") }
        let pg = DBServer(id: "l", name: "pg", type: "PostgreSQL", version: "17", port: 5432, running: true, managed: false, binaries: e["PG_BIN"] ?? "")
        let my = DBServer(id: "l", name: "my", type: "MySQL", version: "8", port: 3306, running: true, managed: false, binaries: e["MY_BIN"] ?? "")
        for (s, db) in [(pg, e["PG_DB"] ?? "postgres"), (my, e["MY_DB"] ?? "mysql")] {
            let tables = try DBBrowser.tables(s, db)
            print("LIVE \(s.type) \(db): \(tables.count) tables, first \(tables.prefix(3).map(\.id))")
            if let t = tables.first(where: { ($0.rows ?? 0) > 0 }) ?? tables.first {
                let r = try DBBrowser.rows(s, db, table: t)
                print("LIVE   \(t.id): \(r.columns.count) columns, \(r.rows.count) rows, count \(try DBBrowser.count(s, db, table: t))")
                if let c = r.columns.first { _ = try DBBrowser.rows(s, db, table: t, sort: (c, false)) }
            }
            // The server refuses a write even if the check above were bypassed.
            XCTAssertThrowsError(try DBBrowser.run(s, db, "CREATE TABLE devtop_should_not_exist (id int)", checked: false)) { print("LIVE   write refused: \($0.localizedDescription)") }
            XCTAssertThrowsError(try DBBrowser.query(s, db, "select nope_column from nope_table")) { print("LIVE   bad query: \($0.localizedDescription)") }
        }
    }
}
