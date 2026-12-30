import XCTest
@testable import Engine

/// What counts as a change to a project's code, and that a real change in a folder is told once.
final class CodeWatchTests: XCTestCase {
    func testCodeCountsAndWhatTheAppWritesDoesNot() {
        for code in ["app/Jobs/SendReceipt.php", "routes/web.php", "config/queue.php", ".env", ".env.local", "src/worker.ts", "composer.json"] {
            XCTAssertTrue(CodeWatch.counts(code), code)
        }
        for noise in ["vendor/laravel/framework/src/Foundation/Application.php", "node_modules/vite/index.js", "storage/logs/laravel.log",
                      "bootstrap/cache/config.php", "public/build/manifest.json", "public/hot", ".git/index", ".idea/workspace.xml",
                      "app/Jobs/SendReceipt.php~", "app/Jobs/.SendReceipt.php.swp", ".DS_Store", "database/database.sqlite",
                      "web/.next/cache/x.json", "__pycache__/a.pyc", "laravel.log", "app/Job.php.sb-6471a4b5-exJjQw", ""] {
            XCTAssertFalse(CodeWatch.counts(noise), noise)
        }
    }

    func testExtraIgnoredFoldersAreRelativeToThePart() {
        let ignore = ["tests/output", "reports/"]
        XCTAssertFalse(CodeWatch.counts("tests/output/data.json", watchIgnore: ignore))
        XCTAssertFalse(CodeWatch.counts("reports/daily/index.html", watchIgnore: ignore))
        XCTAssertFalse(CodeWatch.counts("reports", watchIgnore: ignore))
        XCTAssertTrue(CodeWatch.counts("reports-src/index.html", watchIgnore: ignore))
        XCTAssertTrue(CodeWatch.counts("tests/output-source/main.js", watchIgnore: ignore))
        XCTAssertTrue(CodeWatch.counts("src/tests/output/main.js", watchIgnore: ignore))
        XCTAssertTrue(CodeWatch.counts("tests/output/data.json"))
    }

    func testTheQueueCommandFollowsTheSetting() {
        XCTAssertEqual(LaravelJobs.watched("php artisan queue:listen --tries=1", true), "php artisan queue:work --tries=1")
        XCTAssertEqual(LaravelJobs.watched("php artisan queue:work --tries=1", false), "php artisan queue:listen --tries=1")
        XCTAssertEqual(LaravelJobs.watched("php artisan horizon", true), "php artisan horizon")
        XCTAssertEqual(LaravelJobs.watched("node worker.js", false), "node worker.js")
    }

    func testSavedPartsKeepTheSetting() throws {
        var p = StackPart(name: "queue", command: "php artisan queue:work"); p.watch = true
        let back = try JSONDecoder().decode(StackPart.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back.watch, true)
        let off = try JSONDecoder().decode(StackPart.self, from: Data(#"{"name":"q","command":"x","watch":false}"#.utf8))
        XCTAssertNil(off.watch)
    }

    func testAChangeToACodeFileIsToldOnceAndNoiseIsNot() throws {
        let dir = NSTemporaryDirectory() + "codewatch-\(UUID().uuidString)"
        let fm = FileManager.default
        try fm.createDirectory(atPath: dir + "/app", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: dir + "/storage/logs", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: dir + "/reports", withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: dir) }
        let real = dir // under /var, which is a link to /private/var: the watcher must still match
        let told = expectation(description: "told"); told.assertForOverFulfill = true
        let calls = Locked<[[String]]>([])
        let watch = CodeWatch(path: real, watchIgnore: ["reports"], settle: 0.5) { files in calls.with { $0.append(files) }; told.fulfill() }
        Thread.sleep(forTimeInterval: 0.5) // the stream starts from now
        fm.createFile(atPath: real + "/storage/logs/laravel.log", contents: Data("noise".utf8))
        fm.createFile(atPath: real + "/reports/data.json", contents: Data("noise".utf8))
        fm.createFile(atPath: real + "/app/Job.php", contents: Data("<?php".utf8))
        fm.createFile(atPath: real + "/app/Other.php", contents: Data("<?php".utf8))
        wait(for: [told], timeout: 5)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(calls.with { $0 }, [["app/Job.php", "app/Other.php"]])
        _ = watch
    }
}
