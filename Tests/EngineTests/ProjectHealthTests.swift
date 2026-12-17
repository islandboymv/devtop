import XCTest
@testable import Engine

final class ProjectHealthTests: XCTestCase {
    func testFindsWhatAProjectNeeds() throws {
        let dir = NSTemporaryDirectory() + "health-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        for (f, t) in [("package.json", #"{"devDependencies":{"vite":"8"}}"#), ("pnpm-lock.yaml", ""), ("composer.json", "{}"), ("artisan", ""), (".env.example", "APP_KEY=\nDB_DATABASE=shop\n"), (".env", "APP_KEY=\n")] {
            try t.write(toFile: dir + "/" + f, atomically: true, encoding: .utf8)
        }
        // Its pages load built assets, so its JavaScript packages count.
        try FileManager.default.createDirectory(atPath: dir + "/resources/views", withIntermediateDirectories: true)
        try "@vite('resources/js/app.js')".write(toFile: dir + "/resources/views/app.blade.php", atomically: true, encoding: .utf8)
        let checks = ProjectHealth.files(dir, env: EnvCheck.check(dir))
        let byId = Dictionary(uniqueKeysWithValues: checks.map { ($0.id, $0) })
        XCTAssertEqual(byId["env"]?.fix, .addKeys(example: ".env.example", keys: ["DB_DATABASE"]))
        XCTAssertEqual(byId["node"]?.fix, .command("pnpm install"))
        XCTAssertEqual(byId["composer"]?.fix, .command("composer install"))
        XCTAssertEqual(byId["appkey"]?.ok, false)
        XCTAssertNil(byId["python"])
    }

    /// Only real gaps count, in every folder the project runs from.
    func testChecksCoverEveryFolderAndOnlyRealGaps() throws {
        let root = NSTemporaryDirectory() + "devtop-health-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: root) }
        func put(_ path: String, _ text: String) throws {
            let p = root + "/" + path
            try FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: p, atomically: true, encoding: .utf8)
        }
        func missing(_ parts: [StackPart]) -> [String] { ProjectHealth.all(root, parts: parts).filter { $0.check.id == "node" && !$0.check.ok }.map(\.folder) }
        // Nothing to install, so nothing is missing.
        try put("package.json", #"{"scripts":{"start":"node serve.mjs"}}"#)
        XCTAssertEqual(missing([]), [])
        // A part saved deeper than projects are searched still counts.
        try put("mobile/citizen/package.json", #"{"dependencies":{"expo":"58"}}"#)
        let phone = StackPart(name: "mobile", folder: "mobile/citizen", command: "npm start", port: 4990)
        XCTAssertEqual(missing([phone]), ["mobile/citizen"])
        // In containers, this Mac's packages don't matter.
        XCTAssertEqual(missing([StackPart(name: "mobile", folder: "mobile/citizen", command: "docker compose up", port: 4990)]), [])
        // A workspace installs once, from its top.
        try put("pnpm-workspace.yaml", "packages: ['apps/*']")
        try put("apps/web/package.json", #"{"dependencies":{"next":"16"}}"#)
        XCTAssertEqual(missing([]), [""])
        // The oldest Go that will do, not the only one.
        try put("gate/go.mod", "module gate\n\ngo 1.21\n")
        XCTAssertEqual(EnvCheck.wanted(root + "/gate").map(\.wanted), [">=1.21"])
    }

    func testRedisCountsOnlyWhenADriverUsesIt() {
        let idle = "CACHE_STORE=database\nQUEUE_CONNECTION=database\nSESSION_DRIVER=file\nREDIS_CLIENT=phpredis\nREDIS_HOST=127.0.0.1\nREDIS_PORT=6379\n"
        XCTAssertEqual(ProjectDB.parse(idle, project: "shop").map(\.engine), [])
        XCTAssertEqual(ProjectDB.parse(idle.replacingOccurrences(of: "QUEUE_CONNECTION=database", with: "QUEUE_CONNECTION=redis"), project: "shop").map(\.engine), ["redis"])
        XCTAssertEqual(ProjectDB.parse("REDIS_HOST=127.0.0.1\nREDIS_PORT=6379\n", project: "shop").map(\.engine), ["redis"], "not Laravel: it says what it uses")
    }
}
