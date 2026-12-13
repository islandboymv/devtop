import XCTest
@testable import Engine

/// A project whose settings live in its parts, not its root: web/ (Next) and api/ (Laravel).
final class MonorepoTests: XCTestCase {
    var root = ""
    override func setUpWithError() throws {
        root = NSTemporaryDirectory() + "mono-\(UUID().uuidString.prefix(6))/shop"
        let fm = FileManager.default
        for d in ["shop-web/node_modules/pkg", "shop-api/vendor/x", "shop-api/app"] { try fm.createDirectory(atPath: root + "/" + d, withIntermediateDirectories: true) }
        try "{}".write(toFile: root + "/package.json", atomically: true, encoding: .utf8)
        try "".write(toFile: root + "/shop-api/artisan", atomically: true, encoding: .utf8)
        try "APP_NAME=Shop\nDB_CONNECTION=mysql\nDB_PORT=3306\nDB_DATABASE=shop\nMAIL_PORT=2525\n".write(toFile: root + "/shop-api/.env", atomically: true, encoding: .utf8)
        try "NEXT_PUBLIC_API_URL=http://localhost:8010\n".write(toFile: root + "/shop-web/.env.local", atomically: true, encoding: .utf8)
        try "DB_DATABASE=nope\n".write(toFile: root + "/shop-api/vendor/x/.env", atomically: true, encoding: .utf8)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: (root as NSString).deletingLastPathComponent) }

    func testReadsTheDatabaseFromAPart() {
        let dbs = ProjectDB.read(root)
        XCTAssertEqual(dbs.map(\.database), ["shop"], "found in shop-api/.env, not in vendor/")
        XCTAssertEqual(dbs.first?.project, "shop")
        XCTAssertEqual(EnvFolders.folders(root).map { ($0 as NSString).lastPathComponent }, ["shop-api", "shop-web"])
    }
    func testWritesMailSettingsToTheLaravelPart() throws {
        try DBTools.applyEnv(root: root, lines: ["MAIL_HOST=127.0.0.1", "MAIL_PORT=8135"])
        let env = try String(contentsOfFile: root + "/shop-api/.env", encoding: .utf8)
        XCTAssertTrue(env.contains("MAIL_PORT=8135") && !env.contains("MAIL_PORT=2525"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/.env"), "the root gets no .env of its own")
        XCTAssertEqual(DBTools.style(root: root), .laravel)
    }
    func testAPlainProjectStillUsesItsRoot() throws {
        let flat = (root as NSString).deletingLastPathComponent + "/flat"
        try FileManager.default.createDirectory(atPath: flat, withIntermediateDirectories: true)
        try "DATABASE_URL=postgresql://postgres@127.0.0.1:5432/flat\n".write(toFile: flat + "/.env", atomically: true, encoding: .utf8)
        XCTAssertEqual(ProjectDB.read(flat).map(\.database), ["flat"])
        XCTAssertEqual(EnvFolders.target(flat, keys: ["DATABASE_URL=x"]), flat)
    }

    func testSuggestsEachPartNotTheWrapperScript() throws {
        try #"{"scripts":{"dev":"concurrently \"cd shop-api && php artisan serve\" \"cd shop-web && npm run dev\""}}"#.write(toFile: root + "/package.json", atomically: true, encoding: .utf8)
        try #"{"scripts":{"dev":"next dev"}}"#.write(toFile: root + "/shop-web/package.json", atomically: true, encoding: .utf8)
        let parts = StackSuggest.parts(root: root, registry: nil)
        XCTAssertEqual(parts.map(\.name), ["shop-api", "shop-web"])
        XCTAssertEqual(parts.map(\.folder), ["shop-api", "shop-web"])
        XCTAssertTrue(parts[0].command.hasPrefix("php artisan serve --port="), parts[0].command)
        XCTAssertTrue(parts[1].command.hasPrefix("npm run dev -- -p "), parts[1].command)
    }
}

final class TrafficBypassTests: XCTestCase {
    func testFindsSettingsThatSkipTheDomain() throws {
        let root = NSTemporaryDirectory() + "bypass-\(UUID().uuidString.prefix(6))"
        try FileManager.default.createDirectory(atPath: root + "/web", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        try "API_URL=http://127.0.0.1:8010/api/v1\nOTHER=http://localhost:9999\n# OLD=http://localhost:8010\n".write(toFile: root + "/web/.env.local", atomically: true, encoding: .utf8)
        let found = TrafficBypass.find(root: root, domains: [8010: "api.shop.test", 3012: nil])
        XCTAssertEqual(found.map(\.key), ["API_URL"])
        XCTAssertEqual(found.first?.file, "web/.env.local")
        XCTAssertEqual(found.first?.domain, "api.shop.test")
    }
}

final class WorkspaceRootTests: XCTestCase {
    func testAppsSharingAFolderAreOneProject() throws {
        let home = NSTemporaryDirectory() + "home-\(UUID().uuidString.prefix(6))"
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: home) }
        for d in ["dev/flood/api", "dev/flood/web", "dev/flood/deploy", "dev/blog", "dev/shop"] { try fm.createDirectory(atPath: "\(home)/\(d)", withIntermediateDirectories: true) }
        for f in ["dev/flood/api/composer.json", "dev/flood/web/package.json", "dev/blog/package.json", "dev/shop/package.json"] { fm.createFile(atPath: "\(home)/\(f)", contents: Data("{}".utf8)) }
        XCTAssertEqual(ProjectFinder.workspace(of: "\(home)/dev/flood/web", home: home), "\(home)/dev/flood", "two apps and a deploy folder")
        XCTAssertNil(ProjectFinder.workspace(of: "\(home)/dev/blog", home: home), "~/dev holds projects; it isn't one")
        try fm.removeItem(atPath: "\(home)/dev/flood/deploy")
        XCTAssertNil(ProjectFinder.workspace(of: "\(home)/dev/flood/web", home: home), "nothing shared: two separate apps")
    }
}

final class ProjectPartsTests: XCTestCase {
    func testEachPartWithItsOwnSettings() throws {
        let root = NSTemporaryDirectory() + "parts-\(UUID().uuidString.prefix(6))"
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: root) }
        for d in ["api", "web"] { try fm.createDirectory(atPath: root + "/" + d, withIntermediateDirectories: true) }
        fm.createFile(atPath: root + "/package.json", contents: Data(#"{"scripts":{"dev":"concurrently a b"}}"#.utf8))
        fm.createFile(atPath: root + "/api/artisan", contents: Data())
        fm.createFile(atPath: root + "/api/.env", contents: Data("DB_CONNECTION=mysql\nDB_DATABASE=shop\nMAIL_MAILER=smtp\nMAIL_HOST=127.0.0.1\nMAIL_PORT=8135\n".utf8))
        fm.createFile(atPath: root + "/web/package.json", contents: Data(#"{"scripts":{"dev":"next dev"}}"#.utf8))
        let parts = ProjectPart.read(root)
        XCTAssertEqual(parts.map(\.folder), ["api", "web"], "the workspace root isn't a part")
        XCTAssertEqual(parts[0].databases.first?.database, "shop")
        XCTAssertTrue(parts[0].mail?.sendsTo(port: 8135) == true)
        XCTAssertNil(parts[1].mail)
        XCTAssertEqual(MailSetting.parse("MAIL_MAILER=log\nMAIL_PORT=2525")?.mailer, "log")
    }
}

final class MonorepoLogTests: XCTestCase {
    /// A monorepo keeps Laravel's log in its app's folder, not the root's.
    func testFindsLogsInsideEachApp() throws {
        let root = NSTemporaryDirectory() + "mono-logs-" + UUID().uuidString
        let fm = FileManager.default
        try fm.createDirectory(atPath: root + "/api/storage/logs", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: root + "/web", withIntermediateDirectories: true)
        try "x".write(toFile: root + "/api/storage/logs/laravel.log", atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(atPath: root) }
        XCTAssertEqual(LogFinder.sources(for: nil, root: root).map(\.name), ["api/storage/logs/laravel.log"])
        XCTAssertEqual(LogFinder.sources(for: nil, root: root, folder: "api").map(\.name), ["api/storage/logs/laravel.log"])
        XCTAssertEqual(LogFinder.sources(for: nil, root: root, folder: "web").map(\.name), [])
    }
}
