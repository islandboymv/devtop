import XCTest
@testable import Engine

final class ProjectHealthTests: XCTestCase {
    func testFindsWhatAProjectNeeds() throws {
        let dir = NSTemporaryDirectory() + "health-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        for (f, t) in [("package.json", "{}"), ("pnpm-lock.yaml", ""), ("composer.json", "{}"), ("artisan", ""), (".env.example", "APP_KEY=\nDB_DATABASE=shop\n"), (".env", "APP_KEY=\n")] {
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
}
