import XCTest
@testable import Engine

final class PortMoveTests: XCTestCase {
    func testEnvMovesTheAppsPortAndURLsOnly() {
        let env = """
        APP_URL=http://localhost:8100
        SERVER_PORT=8100
        DB_PORT=8100
        # PORT=8100
        FRONTEND_URL=http://localhost:3000
        CACHE_TTL=81000
        export PORT=8100
        """
        let c = PortMove.plan(text: env, file: ".env", from: 8100, to: 8104)
        XCTAssertEqual(c.map(\.line), [1, 2, 7])
        XCTAssertEqual(c[0].after, "APP_URL=http://localhost:8104")
        XCTAssertEqual(c[2].after, "export PORT=8104")
    }

    func testScriptsMoveOnlyPortFlags() {
        let pkg = """
        {
          "scripts": {
            "dev": "next dev -p 4000",
            "e2e": "PORT=4000 playwright test",
            "start": "next start",
            "note": "build 4000 pages"
          }
        }
        """
        let c = PortMove.plan(text: pkg, file: "package.json", from: 4000, to: 4004)
        XCTAssertEqual(c.map(\.line), [3, 4])
        XCTAssertEqual(c[0].after, #"    "dev": "next dev -p 4004","#)
    }

    func testApplyWritesAndRefusesChangedFiles() throws {
        let dir = NSTemporaryDirectory() + "portmove-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try "A=1\nPORT=4000\n".write(toFile: dir + "/.env", atomically: true, encoding: .utf8)
        let plan = PortMove.plan(folder: dir, from: 4000, to: 4001)
        XCTAssertEqual(plan.count, 1)
        try PortMove.apply(plan, folder: dir)
        XCTAssertEqual(try String(contentsOfFile: dir + "/.env", encoding: .utf8), "A=1\nPORT=4001\n")
        XCTAssertThrowsError(try PortMove.apply(plan, folder: dir))
    }
}
