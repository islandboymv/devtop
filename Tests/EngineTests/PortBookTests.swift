import XCTest
@testable import Engine

/// Devtop's own port list: saved projects and reserved ports together, taken over once from a PORTS.md.
final class PortBookTests: XCTestCase {
    private var dir = "", before = ""
    override func setUpWithError() throws {
        dir = NSTemporaryDirectory() + "portbook-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        before = StackFile.path; StackFile.path = dir + "/stacks.json"
    }
    override func tearDownWithError() throws { StackFile.path = before; try FileManager.default.removeItem(atPath: dir) }

    func testMatchingOwnerKeepsLocalDetailsWithoutAConflict() {
        var local = PortBook(), incoming = PortBook()
        let reservation = ReservedPort(port: 3000, owner: "reports", locked: true)
        local.reserved = [reservation]
        incoming.reserved = [ReservedPort(port: 3000, owner: "reports")]
        XCTAssertTrue(local.merge(incoming).isEmpty)
        XCTAssertEqual(local.reserved, [reservation])
    }

    func testImportReportsBothOwnersAndSavesUncontestedPorts() {
        let local = ReservedPort(port: 3000, owner: "reports")
        PortBookFile.update { $0.reserved = [local] }
        var incoming = PortBook()
        let other = ReservedPort(port: 4000, owner: "admin")
        incoming.reserved = [ReservedPort(port: 3000, owner: "admin"), other]
        let result = PortBookFile.merge(incoming)
        XCTAssertEqual(result.conflicts, [.init(port: 3000, kept: "reports", incoming: "admin")])
        XCTAssertEqual(result.conflicts.first?.message, "3000 stays with reports. The imported list gives it to admin.")
        XCTAssertEqual(PortBookFile.load().reserved, [local, other])
    }

    func testAPortTheImportedListHasTwiceIsNotAConflict() {
        var incoming = PortBook()
        incoming.reserved = [ReservedPort(port: 3000, owner: "reports"), ReservedPort(port: 3000, owner: "admin")]
        // Nothing here had the port, so nothing was kept over the other list.
        var empty = PortBook()
        XCTAssertEqual(empty.merge(incoming), [])
        XCTAssertEqual(empty.reserved.map(\.owner), ["reports"])
        // The owner here is one of the two the other list gives.
        var same = PortBook()
        same.reserved = [ReservedPort(port: 3000, owner: "admin")]
        XCTAssertEqual(same.merge(incoming), [])
        // Neither of them is.
        var other = PortBook()
        other.reserved = [ReservedPort(port: 3000, owner: "shop")]
        XCTAssertEqual(other.merge(incoming).map(\.incoming), ["reports", "admin"])
        XCTAssertEqual(other.reserved.map(\.owner), ["shop"])
    }

    private let file = """
    # Ports — `~/code`

    | Range | Use |
    |---|---|
    | 3000–3099 | Orchard: frontends |
    | 4000–4099 | Everything else: frontends |
    | 8100–8199 | Everything else: backends |

    ## Shared

    | Port | Service |
    |---|---|
    | 5432 | PostgreSQL |
    | 5173+ | Vite |

    ## Sign-in — FROZEN (`orchard-id`)

    | Port | Service |
    |---|---|
    | 3001 | Sign-in server |

    ## Apps — ports FROZEN by the sign-in server

    | Project | Frontend | Backend |
    |---|---|---|
    | Orchard (`orchard`) | 3000 | 8000 |

    ## The rest

    | Port | Project | Service |
    |---|---|---|
    | 4000 | bakery | web |
    | 4001 | bakery | test server |
    """
    private var orchard: Stack { Stack(root: "/code/orchard", parts: [StackPart(name: "web", command: "x", port: 3000)]) }
    private var bakery: Stack { Stack(root: "/code/bakery", parts: [StackPart(name: "web", command: "x", port: 4000)]) }

    /// Every port in the file is in the list afterwards, with the same owner, whether a project is saved or not.
    func testTakingOverLosesNothing() {
        let was = PortRegistry(markdown: file), stacks = [orchard, bakery]
        let book = PortBook(importing: was, stacks: stacks), now = PortRegistry.fromStacks(stacks, book: book)
        XCTAssertEqual(Set(now.entries.keys), Set(was.entries.keys))
        XCTAssertFalse(book.reserved.contains { $0.port == 4000 }, "bakery's own web port comes from the project")
        XCTAssertEqual(now.owner(4001), "bakery"); XCTAssertEqual(now.owner(5432), "PostgreSQL")
        XCTAssertEqual(now.locked, [3000, 3001, 8000])
        XCTAssertEqual(now.entries[3000]?.count, 1, "listed once")
        XCTAssertEqual(now.ranges.count, 3); XCTAssertTrue(now.own); XCTAssertEqual(now.scope, was.scope)
        XCTAssertEqual(now.passing, was.passing)
    }
    /// A sign-in redirect's port keeps its warning when the file isn't read any more, and is never moved.
    func testSignInPortsAreKeptAndLocked() {
        let md = "## Apps — ports used by OAuth redirect URIs\n\n| Project | Frontend | Backend |\n|---|---|---|\n| Orchard (`orchard`) | 3000 | 8000 |\n"
        let now = PortRegistry.fromStacks([orchard], book: PortBook(importing: PortRegistry(markdown: md), stacks: [orchard]))
        XCTAssertEqual(now.locked, [3000])
        let e = now.entries[3000]
        XCTAssertEqual(e?.count, 1); XCTAssertEqual(e?.first?.service, "frontend"); XCTAssertEqual(e?.first?.owner, "orchard")
        XCTAssertTrue(Insights.signIn(e?.first?.group ?? ""))
    }
    /// Exported and taken over again, it is the same list.
    func testExportAndBack() {
        let book = PortBook(importing: PortRegistry(markdown: file), stacks: [orchard, bakery])
        let again = PortBook(importing: PortRegistry(markdown: PortRegistry.markdown([orchard, bakery], book: book)), stacks: [orchard, bakery])
        XCTAssertEqual(Set(again.reserved.map(\.port)), Set(book.reserved.map(\.port)))
        XCTAssertEqual(Set(again.reserved.filter(\.isLocked).map(\.port)), [3000, 3001, 8000])
        XCTAssertEqual(again.ranges, book.ranges)
    }
    func testKeptOnDiskPrivatelyAndMerged() throws {
        PortBookFile.update { $0.reserved = [ReservedPort(port: 4001, owner: "bakery", projects: ["bakery"], note: "mine")] }
        let b = PortBookFile.update { $0.merge(PortBook(importing: PortRegistry(markdown: self.file), stacks: [])) }
        XCTAssertEqual(b.reserved.filter { $0.port == 4001 }.map(\.note), ["mine"], "what was here stays")
        XCTAssertEqual(PortBookFile.load(), b)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: PortBookFile.path)[.posixPermissions] as? Int, 0o600)
    }

    private func env(_ stacks: [Stack]) -> DevtopTools.Env {
        StackFile.save(stacks)
        var e = DevtopTools.Env()
        e.procs = { [] }; e.running = { [] }; e.routes = { [] }
        e.registry = { PortRegistry.fromStacks(StackFile.load(), book: PortBookFile.load()) }
        return e
    }
    private func book() { let f = file, o = orchard, b = bakery; PortBookFile.update { $0 = PortBook(importing: PortRegistry(markdown: f), stacks: [o, b]) } }

    func testFreePortUsesTheGeneralRange() throws {
        let e = env([orchard, bakery]); book()
        XCTAssertTrue(try DevtopTools.freePort(["kind": "frontend"], e).hasPrefix("4002"))
        XCTAssertTrue(try DevtopTools.freePort(["kind": "backend"], e).hasPrefix("8100"))
    }
    func testShortRangeNames() {
        let r = { PortRegistry.Range(ports: 1...2, use: $0).short }
        XCTAssertEqual(r("Orchard: shop and admin **frontends**".replacingOccurrences(of: "*", with: "")), "Orchard frontends")
        XCTAssertEqual(r("Everything else: backends, websockets"), "other backends")
        XCTAssertEqual(r("Web frontends"), "Web frontends"); XCTAssertEqual(r("APIs, backends and websockets"), "backends")
    }
    func testReserveAndRelease() throws {
        let e = env([orchard, bakery]); book()
        XCTAssertTrue(try DevtopTools.reserve(["port": 4002, "owner": "bakery", "note": "mail sink"], e).contains(":4002"))
        XCTAssertTrue(try DevtopTools.freePort(["kind": "frontend"], e).hasPrefix("4003"))
        XCTAssertThrowsError(try DevtopTools.reserve(["port": 4000, "owner": "orchard"], e), "a project's port is taken")
        XCTAssertThrowsError(try DevtopTools.reserve(["port": 5432, "owner": "orchard"], e))
        XCTAssertNoThrow(try DevtopTools.release(["port": 4002], e))
        XCTAssertThrowsError(try DevtopTools.release(["port": 3001], e), "locked")
        XCTAssertTrue(DevtopTools.portList(nil, e).contains(":3001 orchard-id · Sign-in server · locked"))
        XCTAssertFalse(DevtopTools.portList("bakery", e).contains("3001"))
    }
    /// With a PORTS.md in use the tools only read it.
    func testFileIsNeverWritten() {
        var e = env([orchard]); let f = file
        e.registry = { PortRegistry(markdown: f) }
        XCTAssertThrowsError(try DevtopTools.reserve(["port": 4002, "owner": "bakery"], e))
        XCTAssertFalse(FileManager.default.fileExists(atPath: PortBookFile.path))
    }
    func testLockedPortStaysWithItsPart() throws {
        let root = dir + "/orchard"; try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        let e = env([Stack(root: root, parts: [StackPart(name: "web", command: "x", port: 3000)])]); book()
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "orchard", "parts": [["part": "web", "port": 4005, "command": "x"]]], e)) {
            XCTAssertTrue("\($0)".contains("locked"), "\($0)")
        }
        XCTAssertEqual(StackFile.load().first?.parts.first?.port, 3000)
    }
}
