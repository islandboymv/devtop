import XCTest
@testable import Engine

final class OwnServersTests: XCTestCase {
    var support = ""
    override func setUp() {
        support = Paths.support
        Paths.support = NSTemporaryDirectory() + "own-\(UUID().uuidString.prefix(8))"
    }
    override func tearDown() {
        for s in OwnServers.load() { _ = OwnServers.stop(s) }
        try? FileManager.default.removeItem(atPath: Paths.support)
        Paths.support = support
    }

    func testVersionsFromHomebrew() {
        let json = #"""
        {"formulae":[
          {"name":"postgresql@16","versions":{"stable":"16.16"},"installed":[{"version":"16.16"}],"deprecated":false,"disabled":false},
          {"name":"postgresql@18","versions":{"stable":"18.7"},"installed":[],"deprecated":false,"disabled":false},
          {"name":"postgresql@14","versions":{"stable":"14.25"},"installed":[],"deprecated":true,"disabled":true},
          {"name":"mysql@8.0","versions":{"stable":"8.0.46"},"installed":[],"deprecated":true,"disabled":false},
          {"name":"mysql","versions":{"stable":"26.10.0.1"},"installed":[],"deprecated":false,"disabled":false},
          {"name":"redis","versions":{"stable":"8.12.2"},"installed":[],"deprecated":false,"disabled":false},
          {"name":"nginx","versions":{"stable":"1.29"},"installed":[],"deprecated":false,"disabled":false}
        ]}
        """#
        let o = OwnServers.parseOffers(Data(json.utf8))
        XCTAssertEqual(o["postgresql"]?.map(\.formula), ["postgresql@18", "postgresql@16"]) // newest first, disabled left out
        XCTAssertEqual(o["postgresql"]?.last?.installed, true)
        XCTAssertEqual(o["mysql"]?.map(\.formula), ["mysql", "mysql@8.0"])
        XCTAssertEqual(o["mysql"]?.last?.deprecated, true)
        XCTAssertEqual(o["redis"]?.count, 1)
        XCTAssertNil(o["nginx"])
        XCTAssertEqual(OwnServers.major("17.12", engine: "postgresql"), "17")
        XCTAssertEqual(OwnServers.major("8.4.13.1", engine: "mysql"), "8.4")
    }

    func testPortSuggestion() {
        let busy: Set<UInt16> = [5432, 5434]
        XCTAssertEqual(OwnServers.suggestPort("postgresql", taken: [5433], listening: { busy.contains($0) }), 5435)
        XCTAssertEqual(OwnServers.suggestPort("redis", taken: [], listening: { _ in false }), 6379)
        let reg = PortRegistry(markdown: "| Port | Project | Service |\n|---|---|---|\n| 3306 | shop | MySQL |\n| 3307 | blog | MySQL |\n")
        XCTAssertEqual(OwnServers.suggestPort("mysql", taken: [], registry: reg, listening: { _ in false }), 3308)
    }

    func testArgumentsAndLaunchAgent() {
        let s = OwnServer(engine: "postgresql", formula: "postgresql@17", version: "17.12", name: "PostgreSQL 17", port: 5433)
        XCTAssertEqual(s.id, "postgresql-17-5433")
        let a = OwnServers.arguments(s)
        XCTAssertTrue(a[0].hasSuffix("/opt/postgresql@17/bin/postgres"))
        XCTAssertTrue(a.contains("5433") && a.contains("listen_addresses=127.0.0.1"))
        let p = OwnServers.plist(s)
        XCTAssertEqual(p["RunAtLoad"] as? Bool, false)
        XCTAssertEqual(p["KeepAlive"] as? Bool, false)
        XCTAssertTrue(OwnServers.plistPath(s).hasPrefix(Paths.support))
        var l = s; l.atLogin = true
        XCTAssertTrue(OwnServers.plistPath(l).contains("/Library/LaunchAgents/io.github.islandboymv.devtop.db.postgresql-17-5433.plist"))
        let m = OwnServer(engine: "mysql", formula: "mysql@8.4", version: "8.4.13.1", name: "MySQL", port: 3310)
        XCTAssertTrue(OwnServers.arguments(m).contains("--mysqlx=OFF"))
        XCTAssertTrue(OwnServers.arguments(m).contains("--no-defaults"))
        XCTAssertTrue(OwnServers.env(m, database: "shop").contains("DB_PORT=3310"))
    }

    /// Sets up, starts, connects to and stops real servers on spare ports, using whichever builds this Mac has.
    func testRealServers() throws {
        let candidates: [(String, String, String, String)] = [
            ("postgresql", "postgresql@16", "16", Brew.prefix + "/opt/postgresql@16"),
            ("mysql", "mysql@8.0", "8.0.33", "/Users/Shared/DBngin/mysql/8.0.33"),
            ("redis", "redis", "7.0.0", "/Users/Shared/DBngin/redis/7.0.0"),
        ]
        let registry = ["/.claude/skills/dev-ports/PORTS.md", "/dev/PORTS.md"].compactMap { (f: String) -> String? in try? String(contentsOfFile: NSHomeDirectory() + f, encoding: .utf8) }.first.map { PortRegistry(markdown: $0) }
        var tried = 0
        for (engine, formula, version, bin) in candidates where FileManager.default.fileExists(atPath: bin + "/bin") {
            tried += 1
            let port = OwnServers.suggestPort(engine, taken: Set(OwnServers.load().map(\.port)), registry: registry)
            let s = OwnServer(engine: engine, formula: formula, version: version, name: engine, port: port, binaries: bin)
            OwnServers.save(OwnServers.load() + [s])
            XCTAssertNil(OwnServers.start(s, wait: 60), engine)
            XCTAssertNotNil(OwnServers.running()[OwnServers.label(s)], engine)
            let d = OwnServers.servers().first { $0.port == port }!
            XCTAssertTrue(d.running && d.source == ServiceSource.devtop)
            let info = DBProbe.info(d)
            XCTAssertNil(info.problem, "\(engine): \(info.problem ?? "")")
            if engine != "redis" { XCTAssertNotNil(info.connections, engine) }
            XCTAssertNil(OwnServers.stop(s), engine)
            XCTAssertNil(OwnServers.running()[OwnServers.label(s)], engine)
            XCTAssertFalse(ProjectService.listening(port), engine)
            // Started again from its data, as after a restart of the Mac.
            XCTAssertNil(OwnServers.start(s, wait: 60), engine + " again")
            XCTAssertNil(OwnServers.stop(s), engine)
        }
        if tried == 0 { throw XCTSkip("No database builds on this Mac") }
    }
}
