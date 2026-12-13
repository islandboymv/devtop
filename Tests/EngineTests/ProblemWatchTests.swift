import XCTest
@testable import Engine

/// Files that live only in memory, so a test decides exactly what each poll sees.
final class MemFiles: @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: (id: UInt64, data: Data)] = [:]
    private var nextID: UInt64 = 1
    func write(_ path: String, _ text: String) { lock.lock(); files[path] = (nextID, Data(text.utf8)); nextID += 1; lock.unlock() }
    func append(_ path: String, _ text: String) {
        lock.lock(); defer { lock.unlock() }
        if var f = files[path] { f.data.append(Data(text.utf8)); files[path] = f } else { files[path] = (nextID, Data(text.utf8)); nextID += 1 }
    }
    /// Same file, new contents (cleared and rewritten in place).
    func truncate(_ path: String, to text: String) { lock.lock(); files[path]?.data = Data(text.utf8); lock.unlock() }
    func remove(_ path: String) { lock.lock(); files[path] = nil; lock.unlock() }
    var access: ProblemWatch.Files {
        ProblemWatch.Files(stat: { p in self.lock.lock(); defer { self.lock.unlock() }; return self.files[p].map { ($0.id, UInt64($0.data.count)) } },
                           read: { p, off, n in
                               self.lock.lock(); defer { self.lock.unlock() }
                               guard let d = self.files[p]?.data, off <= d.count else { return nil }
                               return d.subdata(in: Int(off)..<min(d.count, Int(off) + n))
                           })
    }
}

final class Clock: @unchecked Sendable {
    private let lock = NSLock(); private var t = Date(timeIntervalSince1970: 1_800_000_000)
    var step: TimeInterval = 0
    func now() -> Date { lock.lock(); defer { lock.unlock() }; t += step; return t }
    func advance(_ s: TimeInterval) { lock.lock(); t += s; lock.unlock() }
}

final class Flags: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Bool] = [:]
    private var items: [String] = []
    subscript(_ k: String) -> Bool { get { lock.lock(); defer { lock.unlock() }; return values[k] ?? false } set { lock.lock(); values[k] = newValue; lock.unlock() } }
    func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
}

final class ProblemWatchTests: XCTestCase {
    let shop = Stack(root: "/w/shop", parts: [StackPart(name: "web", command: "npm run dev", port: 4100), StackPart(name: "api", folder: "api", command: "php artisan serve", port: 8100)])
    let files = MemFiles(), clock = Clock()
    var running: [StackRunner.Started] = []
    let alive = Flags()
    let web = "/logs/shop/web.log", api = "/logs/shop/api.log", exits = "/support/exits.jsonl"

    func watch() -> ProblemWatch {
        var s = ProblemWatch.Sources(support: "/support")
        let st = shop, fs = files, c = clock, a = alive
        let box = RunningBox(); box.list = running; runningBox = box
        s.stacks = { [st] }
        s.running = { box.list }
        s.alive = { a["\($0.pid)"] }
        s.logPath = { "/logs/\(($0 as NSString).lastPathComponent)/\($1).log" }
        s.files = fs.access
        s.now = { c.now() }
        return ProblemWatch(s)
    }
    var runningBox = RunningBox()

    func exitLine(_ pid: Int32, code: Int32?, signal: Int32? = nil, asked: Bool = false, at: Date? = nil) -> String {
        let r = StackRunner.ExitRecord(root: "/w/shop", part: "web", pid: pid, log: web, code: code, signal: signal, asked: asked, at: at ?? clock.now())
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970
        return String(decoding: try! e.encode(r), as: UTF8.self) + "\n"
    }

    func testOnlyErrorsAfterTheStartCountAndComeWithContext() {
        files.write(web, "── start · npm run dev\nTypeError: old one\n")
        let w = watch()
        w.poll()
        XCTAssertTrue(w.recent().isEmpty, "what was there before the watch began isn't new")
        files.append(web, "compiling /products\nready in 120 ms\nGET /products 200\nTypeError: Cannot read properties of undefined (reading 'map')\n    at ProductList (app/products/page.tsx:18:22)\n")
        w.poll()
        let p = w.recent()
        XCTAssertEqual(p.count, 1)
        XCTAssertEqual(p.first?.kind, .error)
        XCTAssertEqual(p.first?.part, "web")
        XCTAssertEqual(p.first?.lines.first, "compiling /products")
        XCTAssertTrue(p.first?.lines.contains("> TypeError: Cannot read properties of undefined (reading 'map')") ?? false)
        XCTAssertTrue(p.first?.lines.contains("    at ProductList (app/products/page.tsx:18:22)") ?? false)
        w.poll()
        XCTAssertEqual(w.recent().count, 1, "read once")
        files.append(web, "GET / 200\n")
        w.poll()
        XCTAssertEqual(w.recent().count, 1, "ordinary output is no problem")
    }

    func testHalfWrittenLinesWaitForTheirEnd() {
        let w = watch(); w.poll()
        files.append(api, "ERROR: connection to the queue")
        w.poll()
        XCTAssertTrue(w.recent().isEmpty)
        files.append(api, " was lost\n")
        w.poll()
        XCTAssertEqual(w.recent().first?.lines, ["> ERROR: connection to the queue was lost"])
    }

    func testTruncatedAndRotatedLogsAreReadFromTheStart() {
        files.write(web, String(repeating: "GET / 200\n", count: 50))
        let w = watch(); w.poll()
        files.truncate(web, to: "node:events:497\n      throw er; // Unhandled 'error' event\nError: listen EADDRINUSE: address already in use :::4100\n")
        w.poll()
        XCTAssertEqual(w.recent().count, 1)
        XCTAssertEqual(w.recent().first?.finding?.title, "Its port is taken")
        // Devtop moves the log aside on each start and writes a new one.
        files.write(web, "── restart · npm run dev\nFATAL boot failed\n")
        w.poll()
        XCTAssertEqual(w.recent().count, 2)
        XCTAssertEqual(w.recent().last?.lines, ["> FATAL boot failed"])
        // A log that didn't exist when the watch began is read whole when it appears.
        files.append(api, "PHP Fatal error: Uncaught Exception in /w/shop/api/index.php\n")
        w.poll()
        XCTAssertEqual(w.recent().last?.part, "api")
    }

    func testFirstLogOfAPartStartedLaterIsReadWhole() {
        let w = watch(); w.poll() // web.log doesn't exist yet
        files.write(web, "── start\nError: Cannot find module 'next'\n")
        w.poll()
        XCTAssertEqual(w.recent().first?.finding?.title, "JavaScript packages aren't installed")
    }

    func testCrashesFromTheExitRecord() {
        files.write(web, "── start\nready\nError: Cannot find module 'next'\n")
        let w = watch(); w.poll()
        let heard = Flags()
        w.observe { heard.add("\($0.kind.rawValue) \($0.part)") }
        files.append(exits, exitLine(41, code: 0, asked: true))   // stopped on purpose
        files.append(exits, exitLine(42, code: 0))                // a command that finished
        files.append(exits, exitLine(43, code: 1))
        w.poll()
        XCTAssertEqual(heard.all, ["crashed web"])
        let p = w.recent().last
        XCTAssertEqual(p?.summary, "Exited with code 1")
        XCTAssertEqual(p?.finding?.title, "JavaScript packages aren't installed")
        XCTAssertEqual(p?.lines.last, "Error: Cannot find module 'next'")
        XCTAssertTrue(p?.text.contains("Why: JavaScript packages aren't installed") ?? false)
        // The file is trimmed and rewritten: records already seen aren't told twice.
        files.write(exits, exitLine(43, code: 1, at: p?.at))
        w.poll()
        XCTAssertEqual(heard.all.count, 1)
    }

    func testRecentCrashesBeforeTheWatchAreKeptButNotAnnounced() {
        files.write(exits, exitLine(7, code: nil, signal: 9, at: clock.now().addingTimeInterval(-60)) + exitLine(8, code: 1, at: clock.now().addingTimeInterval(-7200)))
        let w = watch()
        let heard = Flags()
        w.observe { heard.add($0.part) }
        w.poll()
        XCTAssertEqual(w.recent().map(\.summary), ["Killed (out of memory or force quit)"], "an hour back at most")
        XCTAssertTrue(heard.all.isEmpty)
    }

    func testAPartThatVanishesFromRunningIsAProblemOnce() {
        let s = StackRunner.Started(root: "/w/shop", part: "web", pid: 501, start: 1, log: web)
        running = [s]; alive["501"] = true
        let w = watch(); w.poll()
        alive["501"] = false
        w.poll(); w.poll()
        XCTAssertTrue(w.recent().isEmpty, "the app gets time to note how it ended")
        w.poll()
        XCTAssertEqual(w.recent().map(\.kind), [.vanished])
        w.poll(); w.poll()
        XCTAssertEqual(w.recent().count, 1)
        // Its exit record arriving late doesn't make it a second problem.
        files.append(exits, exitLine(501, code: 1))
        w.poll()
        XCTAssertEqual(w.recent().count, 1)
    }

    func testCursorsBelongToTheirSession() {
        let w = watch(); w.poll()
        XCTAssertEqual(w.position(w.cursor(0)), 0)
        XCTAssertNil(w.position("abcdefgh-3"))
        XCTAssertNil(w.position("nonsense"))
        files.append(web, "ERROR one\n"); w.poll()
        let c = w.cursor(w.current)
        XCTAssertEqual(w.position(c), 1)
        XCTAssertEqual(w.position(w.cursor(99)), 1, "never ahead of what was seen")
    }

    func testWaitEndsAtTheDeadlineOnTheInjectedClock() {
        let w = watch(); w.poll()
        clock.step = 5 // every look at the clock is five seconds later
        let t = Date()
        let r = w.wait(after: w.current, roots: nil, until: clock.now().addingTimeInterval(60))
        XCTAssertTrue(r.problems.isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(t), 5)
    }

    func testWaitReturnsOnlyTheProjectAskedFor() {
        let w = watch(); w.poll()
        files.append(web, "ERROR here\n"); w.poll()
        XCTAssertEqual(w.wait(after: 0, roots: ["/w/shop"], until: clock.now()).problems.count, 1)
        XCTAssertEqual(w.wait(after: 0, roots: ["/w/blog"], until: clock.now()).problems.count, 0)
        XCTAssertEqual(w.wait(after: 1, roots: nil, until: clock.now()).problems.count, 0)
    }
}

final class RunningBox: @unchecked Sendable { var list: [StackRunner.Started] = [] }

/// wait_for_problem and the problems resources, against real files in a temporary folder and a running watch.
final class WaitForProblemTests: XCTestCase {
    var dir = "", log = ""
    var env = DevtopTools.Env()

    override func setUp() {
        dir = NSTemporaryDirectory() + "problems-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: dir + "/logs/shop", withIntermediateDirectories: true)
        log = dir + "/logs/shop/web.log"
        FileManager.default.createFile(atPath: log, contents: Data("── start · npm run dev\nready\n".utf8))
        let shop = Stack(root: "/w/shop", parts: [StackPart(name: "web", command: "npm run dev", port: 4100)])
        let d = dir
        var s = ProblemWatch.Sources(support: dir)
        s.stacks = { [shop] }; s.running = { [] }; s.interval = 0.05
        s.logPath = { "\(d)/logs/\(($0 as NSString).lastPathComponent)/\($1).log" }
        env.stacks = { [shop] }; env.running = { [] }; env.procs = { [] }; env.routes = { [] }; env.registry = { nil }
        env.problems = ProblemWatch(s)
    }
    override func tearDown() { env.problems.stop(); try? FileManager.default.removeItem(atPath: dir) }

    func append(_ s: String, after delay: TimeInterval) {
        let path = log
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
            let h = FileHandle(forWritingAtPath: path)!; h.seekToEndOfFile(); h.write(Data(s.utf8)); try? h.close()
        }
    }
    func cursor(_ text: String) -> String? {
        text.components(separatedBy: "cursor: ").last?.split(separator: " ").first.map(String.init)
    }

    func testWaitsForTheNextErrorAndHandsBackACursor() throws {
        append("GET /cart 500 12ms\n", after: 0.3)
        let t = Date()
        let text = try DevtopTools.waitForProblem(["project": "shop", "timeout_seconds": 10], env, MCPCall())
        XCTAssertLessThan(Date().timeIntervalSince(t), 5)
        XCTAssertTrue(text.contains("shop · web: Logged an error"), text)
        XCTAssertTrue(text.contains("> GET /cart 500 12ms"), text)
        let c = try XCTUnwrap(cursor(text))
        // Nothing since that cursor.
        let none = try DevtopTools.waitForProblem(["since": c, "timeout_seconds": 0.3], env, MCPCall())
        XCTAssertTrue(none.hasPrefix("No new problems in your projects in 0.3 seconds."), none)
        // A problem between two calls isn't lost.
        let c2 = try XCTUnwrap(cursor(none))
        append("ERROR queue lost\n", after: 0)
        Thread.sleep(forTimeInterval: 0.4)
        let caught = try DevtopTools.waitForProblem(["project": "shop", "since": c2, "timeout_seconds": 0], env, MCPCall())
        XCTAssertTrue(caught.contains("> ERROR queue lost"), caught)
        // Without a cursor only what comes after the call counts.
        XCTAssertTrue(try DevtopTools.waitForProblem(["timeout_seconds": 0.2], env, MCPCall()).hasPrefix("No new problems"))
    }

    func testACursorFromAnotherSessionWatchesFromNow() throws {
        let text = try DevtopTools.waitForProblem(["since": "0000aaaa-4", "timeout_seconds": 0.1], env, MCPCall())
        XCTAssertTrue(text.hasPrefix("That cursor is from an earlier session"), text)
        XCTAssertThrowsError(try DevtopTools.waitForProblem(["project": "blog"], env, MCPCall()))
    }

    func testCancellingEndsTheWait() {
        let call = MCPCall()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { call.cancel() }
        let t = Date()
        XCTAssertThrowsError(try DevtopTools.waitForProblem(["timeout_seconds": 30], env, call))
        XCTAssertLessThan(Date().timeIntervalSince(t), 3)
    }

    // MARK: - Over the protocol

    func server() -> (MCPServer, Flags) {
        let s = MCPServer(version: "1", instructions: "", tools: DevtopTools.all(env), resources: DevtopTools.resources(env))
        let out = Flags()
        s.output { out.add($0) }
        return (s, out)
    }
    func waitFor(_ out: Flags, _ s: String, within: TimeInterval = 5) -> Bool {
        let end = Date().addingTimeInterval(within)
        while Date() < end { if out.all.contains(where: { $0.contains(s) }) { return true }; Thread.sleep(forTimeInterval: 0.02) }
        return false
    }

    func testAdvertisesListsAndReadsProblemResources() throws {
        let (s, _) = server()
        let caps = ((try JSONSerialization.jsonObject(with: Data(s.handle(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#)!.utf8)) as? [String: Any])?["result"] as? [String: Any])?["capabilities"] as? [String: Any]
        XCTAssertEqual((caps?["resources"] as? [String: Any])?["subscribe"] as? Bool, true)
        XCTAssertTrue(s.handle(#"{"jsonrpc":"2.0","id":2,"method":"resources/list"}"#)!.contains(#""uri":"devtop://projects/shop/problems""#))
        XCTAssertTrue(s.handle(#"{"jsonrpc":"2.0","id":3,"method":"resources/read","params":{"uri":"devtop://projects/shop/problems"}}"#)!.contains("No problems in shop since"))
        XCTAssertTrue(s.handle(#"{"jsonrpc":"2.0","id":4,"method":"resources/read","params":{"uri":"devtop://projects/blog/problems"}}"#)!.contains("-32002"))
        XCTAssertTrue(s.handle(#"{"jsonrpc":"2.0","id":5,"method":"tools/list"}"#)!.contains("wait_for_problem"))
    }

    func testSubscribersHearAboutNewProblems() throws {
        let (s, out) = server()
        s.receive(#"{"jsonrpc":"2.0","id":1,"method":"resources/subscribe","params":{"uri":"devtop://projects/shop/problems"}}"#)
        XCTAssertTrue(waitFor(out, #""id":1,"jsonrpc":"2.0","result":{}"#))
        append("Traceback (most recent call last):\n", after: 0.1)
        XCTAssertTrue(waitFor(out, #"{"jsonrpc":"2.0","method":"notifications/resources/updated","params":{"uri":"devtop://projects/shop/problems"}}"#))
        XCTAssertTrue(s.handle(#"{"jsonrpc":"2.0","id":2,"method":"resources/read","params":{"uri":"devtop://projects/shop/problems"}}"#)!.contains("Traceback"))
        // After unsubscribing, quiet.
        s.receive(#"{"jsonrpc":"2.0","id":3,"method":"resources/unsubscribe","params":{"uri":"devtop://projects/shop/problems"}}"#)
        XCTAssertTrue(waitFor(out, #""id":3"#))
        let before = out.all.count
        append("ERROR again\n", after: 0)
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertEqual(out.all.count, before)
    }

    func testOtherRequestsAreAnsweredWhileAWaitIsRunning() {
        let (s, out) = server()
        s.receive(#"{"jsonrpc":"2.0","id":"w","method":"tools/call","params":{"name":"wait_for_problem","arguments":{"timeout_seconds":20}}}"#)
        s.receive(#"{"jsonrpc":"2.0","id":"p","method":"ping"}"#)
        s.receive(#"{"jsonrpc":"2.0","id":"l","method":"tools/call","params":{"name":"list_projects","arguments":{}}}"#)
        XCTAssertTrue(waitFor(out, #""id":"p""#, within: 2))
        XCTAssertTrue(waitFor(out, #""id":"l""#, within: 2))
        XCTAssertFalse(out.all.contains { $0.contains(#""id":"w""#) })
        append("FATAL out of memory\n", after: 0)
        XCTAssertTrue(waitFor(out, #""id":"w""#))
        XCTAssertTrue(out.all.first { $0.contains(#""id":"w""#) }!.contains("FATAL out of memory"))
        // Every line written is one whole message.
        for line in out.all { XCTAssertNotNil(try? JSONSerialization.jsonObject(with: Data(line.utf8))) }
    }

    func testCancelledNotificationEndsTheWaitWithoutAnAnswer() {
        let (s, out) = server()
        s.receive(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"wait_for_problem","arguments":{"timeout_seconds":60}}}"#)
        Thread.sleep(forTimeInterval: 0.2)
        let t = Date()
        s.receive(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":7,"reason":"user stopped"}}"#)
        s.drain()
        XCTAssertLessThan(Date().timeIntervalSince(t), 3)
        XCTAssertFalse(out.all.contains { $0.contains(#""id":7"#) })
    }
}
