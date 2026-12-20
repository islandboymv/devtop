import XCTest
@testable import Engine

/// Parts that start after a part of another saved project ("orchard:auth"), batch changes to parts, and removing a
/// running part, on made-up projects in a temporary folder.
final class CrossProjectTests: XCTestCase {
    var dir = "", old = ""
    override func setUp() {
        dir = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/crossproject-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: dir + "/data", withIntermediateDirectories: true)
        old = StackFile.path; StackFile.path = dir + "/data/stacks.json"
        support = Paths.support; Paths.support = dir + "/support"
    }
    private var support = ""
    override func tearDown() { StackFile.path = old; Paths.support = support; try? FileManager.default.removeItem(atPath: dir) }

    final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var _running: [StackRunner.Started] = []
        private var _asked: [URL] = []
        var running: [StackRunner.Started] { get { lock.lock(); defer { lock.unlock() }; return _running } set { lock.lock(); _running = newValue; lock.unlock() } }
        var asked: [URL] { lock.lock(); defer { lock.unlock() }; return _asked }
        func ask(_ u: URL) { lock.lock(); _asked.append(u); lock.unlock() }
    }

    func env(_ state: State = State()) -> DevtopTools.Env {
        var e = DevtopTools.Env()
        e.stacks = { StackFile.load() }; e.procs = { [] }; e.routes = { [] }; e.registry = { nil }
        e.running = { state.running }
        e.ask = { state.ask($0); return true }
        e.wait = 0.2
        return e
    }
    /// The text the agent reads.
    func msg(_ e: Error) -> String { (e as? ToolFailure)?.message ?? (e as? StartOrder.Unresolved)?.reason ?? "\(e)" }
    func folder(_ name: String) -> String {
        let root = dir + "/" + name
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        return root
    }
    func part(_ name: String, port: UInt16? = nil, after: [String]? = nil) -> StackPart {
        var p = StackPart(name: name, command: "run " + name, port: port); p.after = after; return p
    }
    /// orchard runs an identity server (auth, after its db) and an admin; bakery's web signs in through orchard's auth.
    func saved(bakeryAfter: [String] = ["orchard:auth"]) -> (bakery: Stack, orchard: Stack) {
        let orchard = Stack(root: folder("orchard"), parts: [part("db"), part("auth", port: 4400, after: ["db"]), part("admin", port: 4401)])
        let bakery = Stack(root: folder("bakery"), parts: [part("api", port: 8300), part("web", port: 4300, after: bakeryAfter)])
        StackFile.save([orchard, bakery])
        return (bakery, orchard)
    }

    // MARK: Names

    func testAPartOfAnotherProjectIsFoundByTheNameListProjectsShows() throws {
        let (bakery, orchard) = saved()
        let all = [bakery, orchard]
        XCTAssertEqual(try StartOrder.resolve("Orchard:AUTH", from: bakery.root, stacks: all).get().key, orchard.root + "|auth")
        XCTAssertEqual(try StartOrder.resolve(orchard.root + ":auth", from: bakery.root, stacks: all).get().label, "orchard:auth")
        // Whole names only: no guessing from part of one.
        XCTAssertThrowsError(try StartOrder.resolve("orch:auth", from: bakery.root, stacks: all).get()) {
            XCTAssertTrue(msg($0).contains("no saved project called orch"), msg($0))
        }
        XCTAssertThrowsError(try StartOrder.resolve("orchard:ghost", from: bakery.root, stacks: all).get()) {
            XCTAssertTrue(msg($0).contains("orchard has no part called ghost"), msg($0))
            XCTAssertTrue(msg($0).contains("db, auth, admin"), msg($0))
        }
        XCTAssertThrowsError(try StartOrder.resolve("bakery:api", from: bakery.root, stacks: all).get()) {
            XCTAssertTrue(msg($0).contains("write it as api"), msg($0))
        }
        XCTAssertThrowsError(try StartOrder.resolve(":auth", from: bakery.root, stacks: all).get())
        // Two saved projects with the same folder name: named by folder instead.
        let twin = Stack(root: folder("elsewhere/orchard"), parts: [part("auth", port: 4500)])
        XCTAssertThrowsError(try StartOrder.resolve("orchard:auth", from: bakery.root, stacks: all + [twin]).get()) {
            XCTAssertTrue(msg($0).contains("2 saved projects are called orchard"), msg($0))
        }
        let n = try StartOrder.resolve(twin.root + ":auth", from: bakery.root, stacks: all + [twin]).get()
        XCTAssertEqual(n.root, twin.root)
        XCTAssertEqual(StartOrder.spelled(n, stacks: all + [twin]), twin.root + ":auth")
        XCTAssertEqual(StartOrder.spelled(n, stacks: [twin]), "orchard:auth")
    }

    func testUnknownNamesAndLoopsAcrossProjectsAreRefused() {
        let (bakery, orchard) = saved()
        XCTAssertNil(StartOrder.problem(bakery, among: [bakery, orchard]))
        // The project's own parts are still checked as before; names with a colon aren't taken for them.
        XCTAssertNil(StartOrder.problem([part("web", after: ["orchard:auth"])]))
        var ghost = bakery; ghost.parts[1].after = ["cellar:auth"]
        XCTAssertTrue(StartOrder.problem(ghost, among: [bakery, orchard])?.contains("web can't start after cellar:auth: there is no saved project called cellar") == true)
        // orchard's auth after bakery's api is fine: no part waits for itself.
        var o2 = orchard; o2.parts[1].after = ["db", "bakery:api"]
        XCTAssertNil(StartOrder.problem(o2, among: [bakery, orchard]))
        // orchard's auth after bakery's web, which starts after orchard's auth: a loop.
        var o3 = orchard; o3.parts[1].after = ["bakery:web"]
        let why = StartOrder.problem(o3, among: [bakery, orchard]) ?? ""
        XCTAssertTrue(why.contains("wait for each other across projects"), why)
        XCTAssertTrue(why.contains("orchard:auth → bakery:web → orchard:auth"), why)
    }

    // MARK: Start order

    func testStartingAProjectStartsWhatItNeedsFromAnotherFirst() {
        let (bakery, orchard) = saved()
        let order = StartOrder.plan(bakery.parts, of: bakery, stacks: [bakery, orchard])
        XCTAssertEqual(order.steps.map { $0.map(\.label) }, [["bakery:api", "orchard:db"], ["orchard:auth"], ["bakery:web"]])
        XCTAssertEqual(order.waits[bakery.root + "|web"]?.map(\.label), ["orchard:auth"])
        XCTAssertEqual(order.waits[orchard.root + "|auth"]?.map(\.label), ["orchard:db"])
        XCTAssertFalse(order.nodes.contains { $0.part.name == "admin" }, "only what is needed")
        XCTAssertTrue(order.unresolved.isEmpty)
        // One part started on its own still brings the other project's part; its own project's parts stay as they were.
        let web = StartOrder.plan([bakery.parts[1]], of: bakery, stacks: [bakery, orchard])
        XCTAssertEqual(web.nodes.map(\.label), ["orchard:db", "orchard:auth", "bakery:web"])
        // A name that can't be found is reported and skipped.
        var lost = bakery; lost.parts[1].after = ["cellar:auth"]
        let o = StartOrder.plan(lost.parts, of: lost, stacks: [lost, orchard])
        XCTAssertEqual(o.steps.count, 1)
        XCTAssertEqual(o.unresolved.map(\.node.label), ["bakery:web"])
        XCTAssertTrue(o.unresolved[0].text.contains("no saved project called cellar"), o.unresolved[0].text)
    }

    func testRunStartsTheOtherProjectsPartOnceAndWaitsUntilItIsReady() {
        let (bakery, orchard) = saved()
        let order = StartOrder.plan(bakery.parts, of: bakery, stacks: [bakery, orchard])
        var started: [String] = [], notes: [String] = [], looks = 0
        StartOrder.run(order, timeout: 5, start: { started.append($0.label); return true },
                       ready: { n in n.label == "orchard:auth" ? { looks += 1; return looks >= 3 }() : true },
                       note: { _, t in notes.append(t) })
        XCTAssertEqual(started, ["bakery:api", "orchard:db", "orchard:auth", "bakery:web"])
        XCTAssertGreaterThanOrEqual(looks, 3, "web waited for orchard:auth")
        XCTAssertTrue(notes.isEmpty, "\(notes)")
        // Never ready: web starts anyway after the timeout, with a note naming the other project's part.
        notes = []
        StartOrder.run(order, timeout: 0.4, start: { _ in true }, ready: { $0.label != "orchard:auth" }, note: { _, t in notes.append(t) })
        XCTAssertEqual(notes, ["web started anyway: orchard:auth wasn't ready after 0 seconds."])
    }

    // MARK: MCP tools

    func testAddAndUpdateSaveTheNameAsListProjectsShowsIt() throws {
        let (_, orchard) = saved()
        StackFile.save([orchard])
        let root = folder("cellar")
        let reply = try DevtopTools.addProject(["path": root, "parts": [["name": "web", "command": "x", "port": 4310, "after": ["ORCHARD:Auth"]]]], env())
        XCTAssertTrue(reply.contains("starts after orchard:auth"), reply)
        XCTAssertEqual(StackFile.load().first { $0.root == root }?.parts[0].after, ["orchard:auth"])
        let list = DevtopTools.listProjects(env())
        XCTAssertTrue(list.contains("web :4310 not running · x · starts after orchard:auth"), list)
        XCTAssertTrue(list.contains("auth :4400 not running · run auth · starts after db · cellar:web starts after it"), list)
        // Refused: a project that isn't saved, a part it doesn't have, and a loop through two projects.
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "cellar", "part": "web", "after": ["pantry:auth"]], env())) {
            XCTAssertTrue(msg($0).contains("no saved project called pantry"), msg($0))
        }
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "cellar", "part": "web", "after": ["orchard:sso"]], env())) {
            XCTAssertTrue(msg($0).contains("orchard has no part called sso"), msg($0))
        }
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "orchard", "part": "db", "after": ["cellar:web"]], env())) {
            XCTAssertTrue(msg($0).contains("wait for each other across projects"), msg($0))
        }
        XCTAssertEqual(StackFile.load().first { $0.name == "orchard" }?.parts[0].after, nil, "nothing saved")
    }

    func testStartSaysWhatItStartsFirstAndStopWarnsAboutProjectsThatNeedIt() throws {
        let (bakery, orchard) = saved()
        let state = State()
        let start = try DevtopTools.control("start", ["project": "bakery"], env(state))
        XCTAssertTrue(start.contains("Starts orchard:db (orchard:auth starts after it), orchard:auth (web starts after it) first"), start)
        XCTAssertTrue(start.contains("Parts start in order: api and orchard:db, then orchard:auth, then web."), start)
        XCTAssertEqual(state.asked.first?.host, "start")
        // Already running (here: orchard's db, which has no port, as Devtop started it): waited for, not started.
        state.running = [StackRunner.Started(root: orchard.root, part: "db", pid: 1, start: 1, log: "")]
        let again = try DevtopTools.control("start", ["project": "bakery", "part": "web"], env(state))
        XCTAssertTrue(again.contains("Waits until orchard:db (orchard:auth starts after it) is ready"), again)
        XCTAssertTrue(again.contains("Starts orchard:auth (web starts after it) first"), again)

        state.running = []
        let stop = try DevtopTools.control("stop", ["project": "orchard", "part": "auth"], env(state))
        XCTAssertTrue(stop.contains("Other saved projects start after orchard:auth: bakery:web."), stop)
        XCTAssertTrue(stop.contains("stopped anyway"), stop)
        let whole = try DevtopTools.control("stop", ["project": "orchard"], env(state))
        XCTAssertTrue(whole.contains("bakery:web"), whole)
        // Parts nothing else starts after: no warning.
        XCTAssertFalse(try DevtopTools.control("stop", ["project": "orchard", "part": "admin"], env(state)).contains("Other saved projects"))
        XCTAssertFalse(try DevtopTools.control("stop", ["project": "bakery"], env(state)).contains("Other saved projects"))
        _ = bakery
    }

    func testRemovingAPartOrProjectOthersStartAfterTakesItOffTheirLists() throws {
        let (_, orchard) = saved(bakeryAfter: ["api", "orchard:auth"])
        let reply = try DevtopTools.updateProject(["project": "orchard", "part": "auth", "remove": true], env())
        XCTAssertTrue(reply.contains("bakery:web no longer starts after orchard:auth."), reply)
        XCTAssertEqual(StackFile.load().first { $0.name == "bakery" }?.parts[1].after, ["api"])
        _ = saved()
        let gone = try DevtopTools.removeProject(["project": "orchard"], env())
        XCTAssertTrue(gone.contains("bakery:web no longer starts after orchard:auth."), gone)
        XCTAssertNil(StackFile.load().first { $0.name == "bakery" }?.parts[1].after)
        _ = orchard
    }

    // MARK: Batch changes

    func testSeveralPartsChangeInOneCall() throws {
        let root = folder("bakery")
        StackFile.save([Stack(root: root, parts: [part("api", port: 8300), part("web", port: 4300), part("queue"), part("ws", port: 8301)])])
        let reply = try DevtopTools.updateProject(["project": "bakery", "parts": [
            ["part": "web", "after": ["api"]], ["part": "queue", "after": ["api"]], ["part": "ws", "after": ["api"], "health": "up"],
            ["part": "mail", "command": "run mail", "after": ["api"]],
        ]], env())
        let st = try XCTUnwrap(StackFile.load().first)
        XCTAssertEqual(st.parts.map(\.name), ["api", "web", "queue", "ws", "mail"])
        XCTAssertEqual(st.parts.dropFirst().map(\.after), Array(repeating: ["api"], count: 4))
        XCTAssertEqual(st.parts[3].health, "/up")
        for line in ["Changed bakery · web.", "Changed bakery · queue.", "Changed bakery · ws.", "Added mail to bakery.", "• api :8300", "• mail · run mail · starts after api"] {
            XCTAssertTrue(reply.contains(line), "\(line) in \(reply)")
        }
    }

    func testABatchWithOneBadChangeSavesNothing() throws {
        let root = folder("bakery")
        let before = [Stack(root: root, parts: [part("api", port: 8300), part("web", port: 4300), part("queue")])]
        StackFile.save(before)
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "bakery", "parts": [
            ["part": "web", "after": ["api"]], ["part": "queue", "after": ["api"]], ["part": "ghost", "after": ["api"]],
        ]], env())) {
            XCTAssertTrue(msg($0).hasPrefix("Change 3 (ghost): bakery has no part called ghost"), msg($0))
            XCTAssertTrue(msg($0).contains("Nothing was saved."), msg($0))
        }
        // Each change is fine on its own, but together they make a loop: checked as a whole.
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "bakery", "parts": [["part": "web", "after": ["api"]], ["part": "api", "after": ["web"]]]], env())) {
            XCTAssertTrue(msg($0).contains("wait for each other"), msg($0))
        }
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "bakery", "parts": [["part": "web", "colour": "red"]]], env())) {
            XCTAssertTrue(msg($0).contains("Change 1 in parts has colour"), msg($0))
        }
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "bakery", "part": "web", "parts": [["part": "api", "port": 8310]]], env())) {
            XCTAssertTrue(msg($0).contains("either parts or one part's fields"), msg($0))
        }
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "bakery", "parts": []], env()))
        XCTAssertEqual(StackFile.load(), before)
    }

    func testTheSchemaDeclaresParts() throws {
        let tool = try XCTUnwrap(DevtopTools.projectSetupTools(env()).first { $0.name == "update_project" })
        let props = try XCTUnwrap(tool.schema["properties"] as? [String: [String: any Sendable]])
        XCTAssertTrue((tool.schema["required"] as? [String])?.isEmpty == true, "part isn't required when parts is given")
        let items = try XCTUnwrap(props["parts"]?["items"] as? [String: any Sendable])
        let fields = try XCTUnwrap(items["properties"] as? [String: [String: any Sendable]])
        XCTAssertEqual(Set(fields.keys), DevtopTools.changeKeys)
        XCTAssertEqual(items["required"] as? [String], ["part"])
        XCTAssertNotNil(props["stop"])
    }

    // MARK: Removing a running part

    func testARunningPartIsRemovedOnlyWithStop() throws {
        let root = folder("bakery")
        StackFile.save([Stack(root: root, parts: [part("api", port: 8300), part("queue", after: ["api"])])])
        let state = State()
        state.running = [StackRunner.Started(root: root, part: "queue", pid: 1, start: 1, log: "")]
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "bakery", "part": "queue", "remove": true], env(state))) {
            XCTAssertTrue(msg($0).contains("stop: true"), msg($0))
        }
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "bakery", "part": "api", "stop": true], env(state)), "stop goes with remove")
        // Still running after the wait: not removed.
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "bakery", "part": "queue", "remove": true, "stop": true], env(state))) {
            XCTAssertTrue(msg($0).contains("wasn't removed"), msg($0))
        }
        XCTAssertEqual(StackFile.load()[0].parts.count, 2)
        // The app stops it: the stop asked for, then gone.
        var e = env(state)
        e.ask = { url in state.ask(url); if url.host == "stop" { state.running = [] }; return true }
        let reply = try DevtopTools.updateProject(["project": "bakery", "part": "queue", "remove": true, "stop": true], e)
        XCTAssertEqual(state.asked.last?.query, "root=\(root)&part=queue&key=\(LinkKey.current()!)")
        XCTAssertEqual(state.asked.last?.host, "stop")
        XCTAssertTrue(reply.contains("Stopped bakery · queue.") && reply.contains("Removed queue from bakery."), reply)
        XCTAssertEqual(StackFile.load()[0].parts.map(\.name), ["api"])
    }
}
