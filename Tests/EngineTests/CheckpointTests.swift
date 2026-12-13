import XCTest
@testable import Engine

final class CheckpointTests: XCTestCase {
    private func sh(_ dir: String, _ args: String...) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git"); p.arguments = ["-C", dir] + args
        p.environment = ["GIT_AUTHOR_NAME": "T", "GIT_AUTHOR_EMAIL": "t@t", "GIT_COMMITTER_NAME": "T", "GIT_COMMITTER_EMAIL": "t@t", "HOME": NSTemporaryDirectory()]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
    }

    func testSavesWorkWithoutTouchingIt() throws {
        let dir = NSTemporaryDirectory() + "cp-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        sh(dir, "init", "-q", "-b", "main")
        try "one".write(toFile: dir + "/a.txt", atomically: true, encoding: .utf8)
        try "secret".write(toFile: dir + "/.env", atomically: true, encoding: .utf8)
        try ".env\n".write(toFile: dir + "/.gitignore", atomically: true, encoding: .utf8)
        sh(dir, "add", "-A"); sh(dir, "commit", "-q", "-m", "first")
        XCTAssertThrowsError(try Checkpoint.save(dir), "nothing changed yet")

        try "two".write(toFile: dir + "/a.txt", atomically: true, encoding: .utf8)
        try "new".write(toFile: dir + "/b.txt", atomically: true, encoding: .utf8)
        try "staged".write(toFile: dir + "/c.txt", atomically: true, encoding: .utf8)
        sh(dir, "add", "c.txt")
        let before = Git.info(dir)
        let s = try Checkpoint.save(dir, message: "Before refactor")
        XCTAssertEqual(s.files, 3)
        XCTAssertTrue(s.ref.hasPrefix("refs/devtop/checkpoints/main/"), s.ref)
        // The working copy, the staging area and the branch are as they were.
        XCTAssertEqual(Git.info(dir), before)
        XCTAssertEqual(try String(contentsOfFile: dir + "/a.txt", encoding: .utf8), "two")
        // The checkpoint holds the changed and new files, not ignored ones.
        let files = Checkpoint.git(dir, ["ls-tree", "-r", "--name-only", s.commit])?.split(separator: "\n").map(String.init) ?? []
        XCTAssertEqual(Set(files), [".gitignore", "a.txt", "b.txt", "c.txt"])
        XCTAssertEqual(Checkpoint.git(dir, ["show", "\(s.commit):a.txt"]), "two")
        XCTAssertEqual(Checkpoint.list(dir).map(\.commit), [s.commit])
        Checkpoint.delete(dir, s)
        XCTAssertEqual(Checkpoint.list(dir), [])
    }

    func testWorthSaving() {
        XCTAssertFalse(Checkpoint.worthSaving(GitInfo(changed: 3), since: nil))
        XCTAssertTrue(Checkpoint.worthSaving(GitInfo(changed: 100, untracked: 29), since: nil))
        XCTAssertFalse(Checkpoint.worthSaving(GitInfo(changed: 129), since: Date().addingTimeInterval(-600)), "saved ten minutes ago")
    }

    func testSavedPortClashes() {
        let a = Stack(root: "/p/a", parts: [StackPart(name: "web", command: "npm run dev", port: 4003)])
        let b = Stack(root: "/p/b", parts: [StackPart(name: "web", command: "npm run dev", port: 4003), StackPart(name: "api", command: "x", port: 8100)])
        let c = Stack(root: "/p/c", parts: [StackPart(name: "web", command: "x", port: 8100)])
        let clashes = SavedPorts.clashes([a, b, c])
        XCTAssertEqual(clashes.map(\.port), [4003, 8100])
        XCTAssertEqual(clashes[0].owners.map(\.root), ["/p/a", "/p/b"])
        XCTAssertEqual(SavedPorts.clashes([b]), [], "one project's own parts don't clash with each other here")
        XCTAssertEqual(SavedPorts.others([a, b, c], besides: "/p/b"), [4003, 8100])
    }
}

final class SlowBuildTests: XCTestCase {
    func testReason() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let run = BuildRun(project: "/dev/drm", command: "artisan test", started: t0, seconds: 53)
        let other = BuildRun(project: "/dev/drm", command: "playwright test", started: t0.addingTimeInterval(-20), seconds: 290)
        XCTAssertEqual(SlowBuild.reason(run, system: 84, others: [("/dev/drm", 300), ("app:Xcode", 180), ("/dev/blekflix", 20)], runs: [run, other]),
                       "Ran alongside playwright test; Xcode was busy (the Mac at 84% CPU)")
        XCTAssertEqual(SlowBuild.reason(run, system: 30, others: [("app:Xcode", 60), ("/dev/web", 55)], runs: [run]), "Xcode and web were busy")
        XCTAssertNil(SlowBuild.reason(run, system: 90, others: [("/dev/drm", 400)], runs: [run]), "only the run itself was busy")
        let later = BuildRun(project: "/dev/shop", command: "tsc", started: t0.addingTimeInterval(60), seconds: 5)
        XCTAssertNil(SlowBuild.reason(run, system: nil, others: [], runs: [run, later]), "started after it ended")
    }
}

final class StartNeedsTests: XCTestCase {
    func testStoppedServersTheProjectNames() {
        let pg = DBServer(id: "pg16", name: "Postgres", type: "PostgreSQL", version: "16", port: 5432, running: false, managed: true)
        let redis = DBServer(id: "r", name: "Redis", type: "Redis", version: "7", port: 6379, running: true, managed: true)
        var maria = DBServer(id: "m", name: "MariaDB", type: "MariaDB", version: "11", port: 3306, running: false, managed: false)
        maria.source = .manual
        let dbs = [ProjectDB(project: "shop", engine: "postgresql", port: 5432, database: "shop"),
                   ProjectDB(project: "shop", engine: "redis", port: 6379, database: nil),
                   ProjectDB(project: "shop", engine: "mysql", port: 3306, database: "legacy")]
        XCTAssertEqual(StartNeeds.servers(dbs, [pg, redis, maria], listening: { _ in false }).map(\.id), ["pg16"], "a server started by hand can't be started from here")
        XCTAssertEqual(StartNeeds.servers(dbs, [pg, redis], listening: { $0 == 5432 }), [], "something already answers on 5432")
    }
}
