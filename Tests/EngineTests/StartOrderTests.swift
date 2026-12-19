import Darwin
import XCTest
@testable import Engine

/// Extra ports, start order and the command and database checks, on made-up projects in a temporary folder.
final class StartOrderTests: XCTestCase {
    var dir = "", old = ""
    override func setUp() {
        dir = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/startorder-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: dir + "/data", withIntermediateDirectories: true)
        old = StackFile.path; StackFile.path = dir + "/data/stacks.json"
    }
    override func tearDown() { StackFile.path = old; try? FileManager.default.removeItem(atPath: dir) }

    func write(_ path: String, _ text: String, executable: Bool = false) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path, contents: Data(text.utf8), attributes: executable ? [.posixPermissions: 0o755] : nil)
    }
    func env(registry: String? = nil) -> DevtopTools.Env {
        var e = DevtopTools.Env()
        e.stacks = { StackFile.load() }; e.procs = { [] }; e.routes = { [] }; e.running = { [] }
        e.registry = { registry.map { PortRegistry(markdown: $0, home: "/Users/x") } }
        e.ask = { _ in true }
        return e
    }
    func part(_ name: String, port: UInt16? = nil, extra: [UInt16]? = nil, after: [String]? = nil) -> StackPart {
        var p = StackPart(name: name, command: "run " + name, port: port)
        p.extraPorts = extra; p.after = after
        return p
    }

    // MARK: Saved files

    func testOldFilesWithoutTheNewKeysStillLoad() throws {
        let json = #"[{"root":"/tmp/kiosk","parts":[{"name":"web","command":"npm run dev","port":4300}]}]"#
        let st = try JSONDecoder().decode([Stack].self, from: Data(json.utf8))
        XCTAssertNil(st[0].parts[0].extraPorts); XCTAssertNil(st[0].parts[0].after); XCTAssertNil(st[0].parts[0].waitFor)
        XCTAssertEqual(st[0].parts[0].ports, [4300])
    }

    func testNewKeysRoundTripAndBadListsAreLeftOut() throws {
        var p = part("idp", port: 4400, extra: [4401], after: ["db"]); p.waitFor = [5432]
        let back = try JSONDecoder().decode(StackPart.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back, p)
        XCTAssertEqual(back.ports, [4400, 4401])
        let odd = #"{"name":"web","command":"x","extraPorts":"4401","after":[1,2],"waitFor":[]}"#
        let q = try JSONDecoder().decode(StackPart.self, from: Data(odd.utf8))
        XCTAssertNil(q.extraPorts); XCTAssertNil(q.after); XCTAssertNil(q.waitFor)
        // An encoded part without them doesn't write the keys at all, so older Devtops read it as before.
        let plain = String(decoding: try JSONEncoder().encode(StackPart(name: "web", command: "x")), as: UTF8.self)
        XCTAssertFalse(plain.contains("extraPorts") || plain.contains("after") || plain.contains("waitFor"))
    }

    // MARK: Extra ports

    func testExtraPortsClashWithOtherProjects() {
        let a = Stack(root: "/tmp/kiosk", parts: [part("idp", port: 4400, extra: [4401])])
        let b = Stack(root: "/tmp/florist", parts: [part("web", port: 4401)])
        XCTAssertEqual(SavedPorts.clashes([a, b]).map(\.port), [4401])
        XCTAssertEqual(SavedPorts.others([a, b], besides: "/tmp/florist"), [4400, 4401])
        XCTAssertEqual(SavedPorts.all([a, b]), [4400, 4401])
        // Its own extra port is no clash.
        XCTAssertTrue(SavedPorts.clashes([a]).isEmpty)
    }

    func testExtraPortsAreCheckedAgainstTheRegistryAndOtherProjects() throws {
        let root = dir + "/kiosk"; write(root + "/README", "")
        let reg = "| Port | Project | Service |\n|---|---|---|\n| 4400 | kiosk | idp |\n| 4401 | kiosk | admin |\n| 4402 | florist | web |\n"
        XCTAssertThrowsError(try DevtopTools.addProject(["path": root, "parts": [["name": "idp", "command": "x", "port": 4400, "extra_ports": [4402]]]], env(registry: reg))) {
            XCTAssertTrue("\($0)".contains("florist"), "\($0)")
        }
        let reply = try DevtopTools.addProject(["path": root, "parts": [["name": "idp", "command": "x", "port": 4400, "extra_ports": [4401]]]], env(registry: reg))
        XCTAssertTrue(reply.contains(":4400 :4401"), reply)
        XCTAssertEqual(StackFile.load().first?.parts.first?.extraPorts, [4401])
        // Another project can't take it.
        let other = dir + "/florist"; write(other + "/README", "")
        XCTAssertThrowsError(try DevtopTools.addProject(["path": other, "parts": [["name": "web", "command": "x", "port": 4401]]], env())) {
            XCTAssertTrue("\($0)".contains("4401"), "\($0)")
        }
        // Two parts of one project can't share one either.
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "kiosk", "part": "web", "command": "y", "port": 4401], env()))
        // update_project with [] clears them.
        _ = try DevtopTools.updateProject(["project": "kiosk", "part": "idp", "extra_ports": [Int]()], env())
        XCTAssertNil(StackFile.load().first?.parts.first?.extraPorts)
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "kiosk", "part": "idp", "extra_ports": ["admin"]], env()))
    }

    func testListProjectsShowsExtraPortsAndOrder() throws {
        let root = dir + "/kiosk"; write(root + "/README", "")
        _ = try DevtopTools.addProject(["path": root, "parts": [["name": "idp", "command": "x", "port": 4400, "extra_ports": [4401]],
                                                                ["name": "web", "command": "y", "port": 4410, "after": ["idp"]]]], env())
        let list = DevtopTools.listProjects(env())
        XCTAssertTrue(list.contains("idp :4400 :4401 not running"), list)
        XCTAssertTrue(list.contains("starts after idp"), list)
    }

    // MARK: Start order

    func testPartsStartAfterWhatTheyName() {
        let parts = [part("web", port: 4410, after: ["idp"]), part("db"), part("idp", port: 4400, after: ["db"]), part("queue")]
        let steps = StartOrder.plan(parts)
        XCTAssertEqual(steps.map { $0.parts.map(\.name) }, [["db", "queue"], ["idp"], ["web"]])
        XCTAssertEqual(steps[1].waits, ["idp": ["db"]])
        XCTAssertEqual(steps[2].waits, ["web": ["idp"]])
        XCTAssertEqual(StartOrder.sorted(parts).map(\.name), ["db", "queue", "idp", "web"])
        XCTAssertNil(StartOrder.problem(parts))
        // Starting one part on its own waits for nothing.
        XCTAssertEqual(StartOrder.plan([parts[0]]).map(\.waits), [[:]])
    }

    func testLoopsAndUnknownNamesAreRejected() {
        let loop = [part("a", after: ["c"]), part("b", after: ["a"]), part("c", after: ["b"]), part("d")]
        let why = StartOrder.problem(loop)
        XCTAssertTrue(why?.contains("wait for each other") == true, why ?? "")
        XCTAssertTrue(why?.contains("a → c → b → a") == true || why?.contains("→") == true, why ?? "")
        XCTAssertTrue(StartOrder.problem([part("a", after: ["ghost"])])?.contains("no part called ghost") == true)
        XCTAssertTrue(StartOrder.problem([part("a", after: ["a"])])?.contains("itself") == true)
        // A loop in a file edited by hand still starts every part once.
        XCTAssertEqual(Set(StartOrder.sorted(loop).map(\.name)), ["a", "b", "c", "d"])
        XCTAssertEqual(StartOrder.sorted(loop).count, 4)
    }

    func testMCPRejectsLoopsAndUnknownNames() throws {
        let root = dir + "/kiosk"; write(root + "/README", "")
        XCTAssertThrowsError(try DevtopTools.addProject(["path": root, "parts": [["name": "web", "command": "x", "after": ["idp"]]]], env())) {
            XCTAssertTrue("\($0)".contains("no part called idp"), "\($0)")
        }
        _ = try DevtopTools.addProject(["path": root, "parts": [["name": "idp", "command": "x", "port": 4400], ["name": "web", "command": "y", "after": ["idp"]]]], env())
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "kiosk", "part": "idp", "after": ["web"]], env())) {
            XCTAssertTrue("\($0)".contains("wait for each other"), "\($0)")
        }
        // Removing a part takes it out of the others' lists.
        _ = try DevtopTools.updateProject(["project": "kiosk", "part": "idp", "remove": true], env())
        XCTAssertNil(StackFile.load().first?.parts.first?.after)
    }

    func testRunWaitsForReadinessThenStartsAnywayAfterTheTimeout() {
        let parts = [part("web", port: 4410, after: ["idp"]), part("idp", port: 4400), part("db")]
        var started: [String] = [], notes: [String] = []
        var readyAfter = 3 // idp answers on the third look
        StartOrder.run(parts, timeout: 5, start: { started.append($0.name); return true },
                       ready: { p in p.name == "idp" ? { readyAfter -= 1; return readyAfter <= 0 }() : true },
                       note: { _, n in notes.append(n) })
        XCTAssertEqual(started, ["idp", "db", "web"])
        XCTAssertTrue(notes.isEmpty, "\(notes)")

        started = []; notes = []
        StartOrder.run(parts, timeout: 0.6, start: { started.append($0.name); return true }, ready: { $0.name != "idp" }, note: { _, n in notes.append(n) })
        XCTAssertEqual(started, ["idp", "db", "web"])
        XCTAssertEqual(notes.count, 1)
        XCTAssertTrue(notes[0].contains("web started anyway: idp wasn't ready"), notes[0])

        // A part that failed to start isn't waited for.
        started = []; notes = []
        let t = Date()
        StartOrder.run(parts, timeout: 5, start: { p in started.append(p.name); return p.name != "idp" }, ready: { _ in false }, note: { _, n in notes.append(n) })
        XCTAssertLessThan(Date().timeIntervalSince(t), 2)
        XCTAssertEqual(started, ["idp", "db", "web"])
    }

    func testWaitForPortsHoldAPartBack() {
        var p = part("web"); p.waitFor = [5432]
        var notes: [String] = []
        StartOrder.run([p], timeout: 0.4, start: { _ in true }, portsOpen: { $0.isEmpty }, note: { _, n in notes.append(n) })
        XCTAssertEqual(notes.count, 1)
        XCTAssertTrue(notes[0].contains(":5432"), notes[0])
    }

    func testAPartWithoutAPortIsReadyOnceStarted() {
        XCTAssertTrue(StartOrder.isReady(part("queue")))
        let (fd, port) = listener()
        defer { close(fd) }
        XCTAssertTrue(StartOrder.isReady(part("idp", port: port)))
        XCTAssertFalse(StartOrder.isReady(part("idp", port: closedPort())))
    }

    // MARK: project_health

    func testTheProgramACommandRuns() {
        XCTAssertEqual(PartCommand.program("pnpm dev"), "pnpm")
        XCTAssertEqual(PartCommand.program("PORT=4100 NODE_ENV=development npm run dev"), "npm")
        XCTAssertEqual(PartCommand.program("cd apps/web && pnpm dev"), "pnpm")
        XCTAssertEqual(PartCommand.program("A=\"two words\" exec php artisan serve"), "php")
        XCTAssertEqual(PartCommand.program("./bin/server --port 4100"), "./bin/server")
        XCTAssertNil(PartCommand.program("(cd x; make)"))
        XCTAssertNil(PartCommand.program(""))
    }

    func testCommandsAreLookedUpOnTheShellsPath() {
        let root = dir + "/kiosk", bin = dir + "/fakebin", home = dir + "/home"
        write(root + "/README", "")
        write(bin + "/kioskserve", "#!/bin/sh\nexit 0\n", executable: true)
        try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        let base = ["HOME": home, "PATH": bin + ":/usr/bin:/bin", "USER": NSUserName()]
        let parts = [StackPart(name: "web", command: "PORT=4100 kioskserve --dev"), StackPart(name: "worker", command: "cd . && kiosknotthere run")]
        let checks = DevtopTools.commandChecks(parts, root: root, env: base)
        XCTAssertEqual(checks.map(\.ok), [true, false], "\(checks)")
        XCTAssertTrue(checks[1].detail.contains("kiosknotthere isn't installed on this Mac"), checks[1].detail)
        XCTAssertTrue(PartCommand.fix("pnpm").contains("corepack enable"))
        // A path is checked as a file.
        XCTAssertFalse(DevtopTools.commandChecks([StackPart(name: "x", command: "./nothere")], root: root, env: base)[0].ok)
    }

    func testTheDatabaseServerAcceptsConnections() {
        let (fd, open) = listener()
        defer { close(fd) }
        let closed = closedPort()
        let uses = ProjectDB.parse("DB_CONNECTION=pgsql\nDB_HOST=127.0.0.1\nDB_PORT=\(open)\nDB_PASSWORD=hunter2\nREDIS_PORT=\(closed)\n", project: "kiosk")
        let checks = DevtopTools.databaseChecks(uses, connects: { Health.connects($0, timeout: 0.5) })
        XCTAssertEqual(checks.map(\.ok), [true, false], "\(checks)")
        XCTAssertTrue(checks[1].detail.contains("Start it (DBngin"), checks[1].detail)
        XCTAssertFalse(checks.contains { $0.detail.contains("hunter2") || $0.title.contains("hunter2") })
        // A server on another machine isn't checked from here.
        XCTAssertTrue(DevtopTools.databaseChecks(ProjectDB.parse("DATABASE_URL=postgres://u:hunter2@db.example.com:\(closed)/app\n", project: "k"), connects: { _ in false }).isEmpty)
    }

    func testProjectHealthReportsBoth() throws {
        let root = dir + "/kiosk"
        let closed = closedPort()
        write(root + "/.env", "DB_CONNECTION=mysql\nDB_PORT=\(closed)\nDB_DATABASE=kiosk\nDB_PASSWORD=hunter2\n")
        _ = try DevtopTools.addProject(["path": root, "parts": [["name": "web", "command": "kiosknotthere serve", "port": 4410]]], env())
        var e = env(); e.partEnv = { ["HOME": self.dir + "/home", "PATH": "/usr/bin:/bin"] }
        let reply = try DevtopTools.projectHealth(["project": "kiosk"], e)
        XCTAssertTrue(reply.contains("✗ web command: kiosknotthere isn't installed on this Mac"), reply)
        XCTAssertTrue(reply.contains("✗ MySQL on :\(closed)"), reply)
        XCTAssertFalse(reply.contains("hunter2"), reply)
    }

    // MARK: Sockets

    /// A socket listening on a free port on 127.0.0.1.
    func listener() -> (Int32, UInt16) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = 0; a.sin_addr.s_addr = inet_addr("127.0.0.1")
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        Darwin.listen(fd, 4)
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        return (fd, UInt16(bigEndian: a.sin_port))
    }
    /// A port nothing listens on: one that was just let go.
    func closedPort() -> UInt16 { let (fd, p) = listener(); close(fd); return p }
}
