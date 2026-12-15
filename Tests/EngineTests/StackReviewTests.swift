import XCTest
@testable import Engine

/// Saved projects compared with their code, with made-up projects in a temporary folder.
final class StackReviewTests: XCTestCase {
    var dir = "", root = "", stacksPath = "", env = DevtopTools.Env()
    override func setUp() {
        dir = NSTemporaryDirectory() + "review-\(UUID().uuidString.prefix(8))"; root = dir + "/bakery"
        stacksPath = StackFile.path; StackFile.path = dir + "/stacks.json"
        write("api/artisan", ""); write("api/composer.json", "{}"); write("api/.env", "QUEUE_CONNECTION=sync\n")
        write("web/package.json", #"{"scripts":{"dev":"next dev"}}"#)
        StackFile.save([Stack(root: root, parts: [StackPart(name: "api", folder: "api", command: "php artisan serve --port=8990", port: 8990), StackPart(name: "web", folder: "web", command: "npm run dev", port: 4990)])])
        env.stacks = { StackFile.load() }; env.procs = { [] }; env.routes = { [] }; env.registry = { nil }; env.running = { [] }
    }
    override func tearDown() { StackFile.path = stacksPath; try? FileManager.default.removeItem(atPath: dir) }
    func write(_ p: String, _ t: String) {
        let f = root + "/" + p
        try! FileManager.default.createDirectory(atPath: (f as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! t.write(toFile: f, atomically: true, encoding: .utf8)
    }
    var saved: Stack { StackFile.load()[0] }
    func names(_ tasks: [ScheduledTask] = []) -> [String] { StackReview.missing(saved, tasks: tasks).map(\.part.name) }
    func run(_ name: String, _ a: [String: Any] = [:]) throws -> String { try DevtopTools.codeTools(env).first { $0.name == name }!.run(a, MCPCall()) }

    func testAScheduleAddedLaterIsNoticed() throws {
        XCTAssertEqual(names(), [])
        write("api/routes/console.php", "<?php\n// Schedule::command('old:one')->daily();\nSchedule::command('bread:count --prune')->hourly();\nSchedule::command('ovens:clean')->daily();\n")
        let m = StackReview.missing(saved, tasks: [])
        XCTAssertEqual(m.map(\.part.command), ["php artisan schedule:work"]); XCTAssertEqual(m[0].part.folder, "api")
        XCTAssertEqual(m[0].why, "api schedules bread:count --prune, ovens:clean, but no part runs them")
        XCTAssertTrue(try run("review_projects").contains("bread:count --prune")); XCTAssertTrue(try run("review_projects", ["project": "bakery"]).contains("api-scheduler"))
        XCTAssertTrue(DevtopTools.listProjects(env).contains("api-scheduler isn't set up"))
        XCTAssertTrue(try run("add_missing_parts", ["project": "bakery"]).contains("Added to bakery"))
        XCTAssertEqual(saved.parts.map(\.name), ["api", "web", "api-scheduler"]); XCTAssertEqual(names(), [])
        XCTAssertEqual(try run("review_projects"), "bakery has every background part its code needs.")
    }
    func testAQueueIsCoveredByWhateverRunsIt() {
        write("api/.env", "QUEUE_CONNECTION=redis\n")
        XCTAssertEqual(names(), ["api-queue"])
        for c in ["php artisan horizon", "php artisan queue:work redis", "composer run dev"] {
            StackFile.update { $0[0].parts[0].command = c }; XCTAssertEqual(names(), [], c)
        }
    }
    func testNotNeededIsRemembered() throws {
        write("api/routes/console.php", "Schedule::command('bread:count')->hourly();")
        XCTAssertThrowsError(try run("add_missing_parts", ["project": "bakery", "part": "api-queue"]))
        _ = try run("add_missing_parts", ["project": "bakery", "part": "api-scheduler", "not_needed": true])
        XCTAssertEqual(saved.parts.count, 2); XCTAssertEqual(names(), [])
    }
    func testATimedTaskCountsAsTheScheduler() {
        write("api/routes/console.php", "Schedule::command('bread:count')->hourly();")
        var t = ScheduledTask(root: root, name: "schedule", command: "php artisan schedule:run", folder: "api", every: .minutes(1))
        XCTAssertEqual(names([t]), []); t.enabled = false; XCTAssertEqual(names([t]), ["api-scheduler"])
    }
    func testAMissingFolderIsSaid() throws {
        try FileManager.default.removeItem(atPath: root + "/web")
        XCTAssertTrue(try run("review_projects").contains("its folder web is gone"))
    }
    func testGitStatusAndCI() throws {
        XCTAssertThrowsError(try run("git_status", ["project": "bakery"]), "not in a repository")
        for a in [["init", "-q", "-b", "main"], ["config", "user.email", "a@example.com"], ["config", "user.name", "A"], ["add", "."], ["commit", "-qm", "First loaf"]] { XCTAssertTrue(GitCLI.run(root, a, reading: false).ok) }
        write("web/page.tsx", "x")
        let s = try run("git_status", ["project": "bakery"])
        for x in ["main", "no remote", "1 changed: web/page.tsx", "First loaf"] { XCTAssertTrue(s.contains(x), s) }
        XCTAssertThrowsError(try run("ci_status", ["project": "bakery"])) { XCTAssertTrue($0.localizedDescription.contains("GitHub")) }
    }
}
