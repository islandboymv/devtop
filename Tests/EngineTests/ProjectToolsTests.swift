import XCTest
@testable import Engine

/// add_project, update_project and remove_project, on made-up projects in a temporary folder.
final class ProjectToolsTests: XCTestCase {
    var dir = "", old = "", support = "", herd = ""
    override func setUp() {
        dir = NSTemporaryDirectory() + "projtools-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: dir + "/data", withIntermediateDirectories: true)
        old = StackFile.path; StackFile.path = dir + "/data/stacks.json"
        // Devtop's certificate bundle and PHP folder go to the temporary folder, and Herd's config is a made-up one.
        support = Paths.support; Paths.support = dir + "/support"
        herd = DevtopTrust.herdConfig; DevtopTrust.herdConfig = dir + "/herd/config/php"
    }
    override func tearDown() {
        StackFile.path = old; Paths.support = support; DevtopTrust.herdConfig = herd; DevtopTrust.caCertificate = nil
        try? FileManager.default.removeItem(atPath: dir)
    }

    func write(_ path: String, _ text: String) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path, contents: Data(text.utf8))
    }
    func env(registry: String? = nil) -> DevtopTools.Env {
        var e = DevtopTools.Env()
        e.stacks = { StackFile.load() }; e.procs = { [] }; e.routes = { [] }; e.running = { [] }
        e.registry = { registry.map { PortRegistry(markdown: $0, home: "/Users/x") } }
        e.ask = { _ in true }
        return e
    }
    /// A Laravel API with a Redis queue beside a Next.js front end.
    func bakery() -> String {
        let root = dir + "/bakery"
        write(root + "/api/artisan", "")
        write(root + "/api/composer.json", "{}")
        write(root + "/api/bootstrap/app.php", "->withRouting(health: '/up')")
        write(root + "/api/.env", "APP_NAME=Bakery\nQUEUE_CONNECTION=redis\n")
        write(root + "/web/package.json", #"{"scripts":{"dev":"next dev"}}"#)
        return (root as NSString).resolvingSymlinksInPath
    }

    func testAddsAProjectWithTheGuessedPartsIncludingAQueueWorker() throws {
        let root = bakery()
        let reply = try DevtopTools.addProject(["path": root], env())
        XCTAssertTrue(reply.contains("Saved bakery"), reply)
        let st = try XCTUnwrap(StackFile.load().first)
        XCTAssertEqual(st.root, root)
        XCTAssertEqual(st.parts.map(\.name), ["api", "api-queue", "web"])
        XCTAssertEqual(st.parts[0].health, "/up")
        XCTAssertEqual(st.parts[1].command, "php artisan queue:listen --tries=1")
        XCTAssertNil(st.parts[1].port)
        XCTAssertThrowsError(try DevtopTools.addProject(["path": root], env()), "already saved")
        XCTAssertThrowsError(try DevtopTools.addProject(["path": root + "/api"], env()), "inside a saved project")
    }

    func testNoQueueWorkerWhenJobsRunInline() {
        let root = bakery()
        write(root + "/api/.env", "QUEUE_CONNECTION=sync\n")
        XCTAssertFalse(StackSuggest.parts(root: root, registry: nil).contains { $0.name.hasSuffix("queue") })
    }

    func testGivenPartsAreCheckedAgainstTheRegistryAndOtherProjects() throws {
        let root = bakery()
        let reg = "| Port | Project | Service |\n|---|---|---|\n| 4300 | bakery | web |\n| 4301 | florist | web |\n"
        XCTAssertThrowsError(try DevtopTools.addProject(["path": root, "parts": [["name": "web", "command": "x", "port": 4301]]], env(registry: reg))) {
            XCTAssertTrue("\($0)".contains("florist"), "\($0)")
        }
        XCTAssertThrowsError(try DevtopTools.addProject(["path": root, "parts": [["name": "web", "command": "x", "port": 5000]]], env()))
        XCTAssertThrowsError(try DevtopTools.addProject(["path": root, "parts": [["name": "a b", "command": "x"]]], env()))
        XCTAssertThrowsError(try DevtopTools.addProject(["path": root, "parts": [["name": "w", "folder": "../elsewhere", "command": "x"]]], env()))
        _ = try DevtopTools.addProject(["path": root, "parts": [["name": "web", "folder": "web", "command": "next dev -p 4300", "port": 4300]]], env(registry: reg))
        XCTAssertEqual(StackFile.load().first?.parts.first?.folder, "web")
    }

    func testUpdatesAddsAndRemovesParts() throws {
        let root = bakery()
        _ = try DevtopTools.addProject(["path": root, "parts": [["name": "web", "folder": "web", "command": "next dev -p 4300", "port": 4300]]], env())
        _ = try DevtopTools.updateProject(["project": "bakery", "part": "web", "port": 4310], env())
        XCTAssertEqual(StackFile.load()[0].parts[0].command, "next dev -p 4310", "the command follows the port")
        _ = try DevtopTools.updateProject(["project": "bakery", "part": "api", "command": "php artisan serve --port=8300", "port": 8300, "part_folder": "api", "health": "up"], env())
        XCTAssertEqual(StackFile.load()[0].parts.map(\.name), ["web", "api"])
        XCTAssertEqual(StackFile.load()[0].parts[1].health, "/up")
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "bakery", "part": "worker"], env()), "a new part needs a command")
        _ = try DevtopTools.updateProject(["project": "bakery", "part": "web", "remove": true], env())
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "bakery", "part": "api", "remove": true], env()), "can't remove the last part")
        _ = try DevtopTools.removeProject(["project": "bakery"], env())
        XCTAssertTrue(StackFile.load().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/api/artisan"), "files are left alone")
    }

    func testAQueueWorkerCanRestartOnCodeChanges() throws {
        let root = bakery()
        _ = try DevtopTools.addProject(["path": root, "parts": [["name": "queue", "folder": "api", "command": "php artisan queue:listen --tries=1"]]], env())
        _ = try DevtopTools.updateProject(["project": "bakery", "part": "queue", "restart_on_change": true], env())
        var p = StackFile.load()[0].parts[0]
        XCTAssertEqual(p.watch, true)
        XCTAssertEqual(p.command, "php artisan queue:work --tries=1", "watched, the faster queue:work is safe")
        XCTAssertTrue(DevtopTools.listProjects(env()).contains("restarts when its code changes"))
        _ = try DevtopTools.updateProject(["project": "bakery", "part": "queue", "restart_on_change": false], env())
        p = StackFile.load()[0].parts[0]
        XCTAssertNil(p.watch)
        XCTAssertEqual(p.command, "php artisan queue:listen --tries=1", "unwatched, back to queue:listen so jobs never run old code")
        _ = try DevtopTools.updateProject(["project": "bakery", "part": "queue", "command": "php artisan queue:work", "restart_on_change": true], env())
        XCTAssertEqual(StackFile.load()[0].parts[0].command, "php artisan queue:work", "a command given with it is kept as it is")
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "bakery", "part": "queue", "restart_on_change": "yes"], env()))
    }

    func testWatchIgnoreCanBeChangedPerPart() throws {
        let root = bakery()
        _ = try DevtopTools.addProject(["path": root, "parts": [["name": "queue", "command": "node worker.js"]]], env())
        _ = try DevtopTools.updateProject(["project": "bakery", "parts": [
            ["part": "queue", "watch_ignore": ["./tests/output/"]],
            ["part": "worker", "command": "node other.js", "watch_ignore": ["reports"]]
        ]], env())
        XCTAssertEqual(StackFile.load()[0].parts.map(\.watchIgnore), [["tests/output"], ["reports"]])
        _ = try DevtopTools.updateProject(["project": "bakery", "part": "queue", "watch_ignore": ["artifacts"]], env())
        XCTAssertEqual(StackFile.load()[0].parts[0].watchIgnore, ["artifacts"])
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "bakery", "part": "queue", "watch_ignore": "reports"], env()))
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "bakery", "part": "queue", "watch_ignore": ["../outside"]], env()))
        _ = try DevtopTools.updateProject(["project": "bakery", "part": "queue", "watch_ignore": []], env())
        XCTAssertNil(StackFile.load()[0].parts[0].watchIgnore)
        XCTAssertEqual(StackFile.load()[0].parts[1].watchIgnore, ["reports"])
    }

    func testARunningProjectIsNotRemoved() throws {
        let root = bakery()
        _ = try DevtopTools.addProject(["path": root], env())
        var e = env()
        e.running = { [StackRunner.Started(root: root, part: "api", pid: 1, start: 1, log: "")] }
        XCTAssertThrowsError(try DevtopTools.removeProject(["project": "bakery"], e))
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "bakery", "part": "api", "remove": true], e))
    }

    func testSavesFromSeveralWritersAtOnceKeepEveryProject() {
        DispatchQueue.concurrentPerform(iterations: 20) { i in
            StackFile.update { $0.append(Stack(root: "/w/p\(i)", parts: [StackPart(name: "web", command: "x")])) }
        }
        XCTAssertEqual(StackFile.load().count, 20)
    }

    func testAScriptThatPinsItsPortIsRunAsItIs() {
        XCTAssertEqual(StackSuggest.pinned("next dev -p 4300"), 4300)
        XCTAssertEqual(StackSuggest.pinned("vite --port=4301"), 4301)
        XCTAssertEqual(StackSuggest.pinned("PORT=4302 node server.js"), 4302)
        XCTAssertNil(StackSuggest.pinned("next dev"))
        let root = bakery()
        write(root + "/web/package.json", #"{"scripts":{"dev":"next dev -p 4300"}}"#)
        let reg = "| Port | Project | Service |\n|---|---|---|\n| 4300 | bakery | web frontend |\n"
        let web = StackSuggest.parts(root: root, registry: PortRegistry(markdown: reg, home: "/Users/x")).first { $0.name == "web" }
        XCTAssertEqual(web?.command, "npm run dev")
        XCTAssertEqual(web?.port, 4300)
    }

    func testALaravelAPIWithoutAssetsIsntAskedForNodeModules() {
        let root = bakery()
        write(root + "/api/package.json", #"{"devDependencies":{"vite":"^6"}}"#)
        XCTAssertFalse(ProjectHealth.usesAssets(root + "/api"))
        write(root + "/api/resources/views/app.blade.php", "<head>@vite(['resources/js/app.js'])</head>")
        XCTAssertTrue(ProjectHealth.usesAssets(root + "/api"))
    }

    func testAPartRunningUnderAnOldNameIsListedAndCanBeStopped() throws {
        let root = bakery()
        _ = try DevtopTools.addProject(["path": root, "parts": [["name": "web", "folder": "web", "command": "next dev -p 4300", "port": 4300]]], env())
        var e = env()
        let gone = StackRunner.Started(root: root, part: "worker", pid: 1, start: 1, log: "")
        e.running = { [gone] }
        XCTAssertTrue(DevtopTools.listProjects(e).contains("worker running, but no longer one of its parts"))
        let asked = Box()
        e.ask = { asked.urls.append($0); return true }
        e.wait = 0.2
        _ = try DevtopTools.control("stop", ["project": "bakery", "part": "worker"], e)
        XCTAssertEqual(asked.urls.first?.query, "root=\(root)&part=worker&key=\(LinkKey.current()!)")
    }

    func testALaravelAppThatSchedulesCommandsGetsASchedulerPart() {
        let root = bakery()
        XCTAssertFalse(StackSuggest.parts(root: root, registry: nil).contains { $0.name == "api-scheduler" })
        write(root + "/api/app/Console/Kernel.php", "// $schedule->command('inspire')->hourly();")
        XCTAssertFalse(StackSuggest.parts(root: root, registry: nil).contains { $0.name == "api-scheduler" }, "a commented-out line")
        write(root + "/api/routes/console.php", "Schedule::command('orders:prune')->daily();")
        XCTAssertEqual(StackSuggest.parts(root: root, registry: nil).first { $0.name == "api-scheduler" }?.command, "php artisan schedule:work")
    }

    func testSuggestsTheDomainsTheDomainsScreenWould() {
        let st = Stack(root: "/w/bakery", parts: [StackPart(name: "api", folder: "api", command: "php artisan serve --port=8300", port: 8300),
                                                  StackPart(name: "api-queue", folder: "api", command: "php artisan queue:listen"),
                                                  StackPart(name: "web", folder: "web", command: "npm run dev", port: 4300)])
        let s = DevtopTools.domainSuggestions(st, taken: [])
        XCTAssertEqual(s.map(\.name), ["bakery.test", "api.bakery.test"])
        XCTAssertEqual(s.map(\.part), ["web", "api"])
        XCTAssertEqual(DevtopTools.domainSuggestions(st, taken: ["bakery.test"]).map(\.name), ["web.bakery.test", "api.bakery.test"])
        XCTAssertEqual(DevtopTools.domainSuggestions(st, taken: [], base: "shop.bakery").map(\.name), ["shop.bakery.test", "api.shop.bakery.test"])
    }

    func testAPartGetsItsOwnEnvironmentAndCanTrustDevtopsCertificates() throws {
        let root = bakery()
        _ = try DevtopTools.addProject(["path": root], env())
        let web = try XCTUnwrap(StackFile.load().first?.parts.first { $0.folder == "web" }?.name)
        var reply = try DevtopTools.updateProject(["project": "bakery", "part": web, "env": ["API_URL": "http://localhost:8300", "SECRET": "x"], "trust_devtop_ca": true], env())
        var part = try XCTUnwrap(StackFile.load().first?.parts.first { $0.name == web })
        XCTAssertEqual(part.env?["API_URL"], "http://localhost:8300")
        XCTAssertEqual(part.env?["NODE_EXTRA_CA_CERTS"], LocalDomainsConfig.caCertificate)
        XCTAssertTrue(reply.contains("sets API_URL, SECRET") && reply.contains("trusts Devtop's HTTPS"), reply)
        XCTAssertFalse(reply.contains("x\n") || reply.contains("localhost:8300"), "values aren't shown")
        XCTAssertEqual(StackRunner.environment(for: part, base: [:])["API_URL"], "http://localhost:8300")
        // null removes one; false takes the certificates off.
        _ = try DevtopTools.updateProject(["project": "bakery", "part": web, "env": ["SECRET": NSNull()], "trust_devtop_ca": false], env())
        part = try XCTUnwrap(StackFile.load().first?.parts.first { $0.name == web })
        XCTAssertEqual(part.env, ["API_URL": "http://localhost:8300"])
        XCTAssertThrowsError(try DevtopTools.updateProject(["project": "bakery", "part": web, "env": ["BAD NAME": "1"]], env()))
        // PHP doesn't read Node's setting: say what it needs instead.
        let api = try XCTUnwrap(StackFile.load().first?.parts.first { $0.folder == "api" && $0.port != nil }?.name)
        reply = try DevtopTools.updateProject(["project": "bakery", "part": api, "trust_devtop_ca": true], env())
        XCTAssertTrue(reply.contains("openssl.cafile"), reply)
    }

    func testAPHPPartTrustsDevtopThroughItsEnvironmentOnly() throws {
        let root = bakery()
        let ca = dir + "/ca.pem"
        write(ca, "-----BEGIN CERTIFICATE-----\nMADEUP\n-----END CERTIFICATE-----\n")
        DevtopTrust.caCertificate = ca
        try FileManager.default.createDirectory(atPath: DevtopTrust.herdConfig + "/84", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: DevtopTrust.herdConfig + "/82", withIntermediateDirectories: true)
        _ = try DevtopTools.addProject(["path": root], env())
        let api = try XCTUnwrap(StackFile.load().first?.parts.first { $0.folder == "api" && $0.port != nil }?.name)
        let reply = try DevtopTools.updateProject(["project": "bakery", "part": api, "env": ["APP_DEBUG": "true"], "trust_devtop_ca": true], env())
        var part = try XCTUnwrap(StackFile.load().first?.parts.first { $0.name == api })
        XCTAssertEqual(part.env?["PHP_INI_SCAN_DIR"], ":" + DevtopTrust.phpFolder)
        XCTAssertEqual(part.env?["NODE_EXTRA_CA_CERTS"], ca)
        XCTAssertNil(part.env?["SSL_CERT_FILE"], "not a Python part")
        XCTAssertTrue(reply.contains("PHP: PHP_INI_SCAN_DIR") && reply.contains("HERD_PHP_<version>_INI_SCAN_DIR") && reply.contains("Node: NODE_EXTRA_CA_CERTS"), reply)
        XCTAssertTrue(reply.contains("sets APP_DEBUG") && reply.contains("trusts Devtop's HTTPS (Node, PHP)"), reply)
        // The bundle holds the system's roots and Devtop's authority; the .ini points PHP at it.
        let bundle = try String(contentsOfFile: DevtopTrust.bundle, encoding: .utf8)
        XCTAssertTrue(bundle.hasSuffix("MADEUP\n-----END CERTIFICATE-----\n"))
        XCTAssertGreaterThan(bundle.components(separatedBy: "BEGIN CERTIFICATE").count, 10, "the system's roots come first")
        let ini = try String(contentsOfFile: DevtopTrust.phpFolder + "/zz-devtop-ca.ini", encoding: .utf8)
        XCTAssertTrue(ini.contains("curl.cainfo=\"\(DevtopTrust.bundle)\"") && ini.contains("openssl.cafile=\"\(DevtopTrust.bundle)\""), ini)
        // At start: a scan folder the developer has stays first; each Herd version keeps its own folder before Devtop's.
        var started = StackRunner.environment(for: part, base: ["PHP_INI_SCAN_DIR": "/opt/php/conf.d"])
        XCTAssertEqual(started["PHP_INI_SCAN_DIR"], "/opt/php/conf.d:" + DevtopTrust.phpFolder)
        XCTAssertEqual(started["HERD_PHP_84_INI_SCAN_DIR"], DevtopTrust.herdConfig + "/84/:" + DevtopTrust.phpFolder)
        XCTAssertEqual(started["HERD_PHP_82_INI_SCAN_DIR"], DevtopTrust.herdConfig + "/82/:" + DevtopTrust.phpFolder)
        started = StackRunner.environment(for: part, base: [:])
        XCTAssertEqual(started["PHP_INI_SCAN_DIR"], ":" + DevtopTrust.phpFolder)
        // A new authority is picked up when the part starts.
        write(ca, "-----BEGIN CERTIFICATE-----\nNEWONE\n-----END CERTIFICATE-----\n")
        _ = StackRunner.environment(for: part, base: [:])
        XCTAssertTrue(try String(contentsOfFile: DevtopTrust.bundle, encoding: .utf8).contains("NEWONE"))
        // false takes all of it off and leaves the part's own settings.
        _ = try DevtopTools.updateProject(["project": "bakery", "part": api, "trust_devtop_ca": false], env())
        part = try XCTUnwrap(StackFile.load().first?.parts.first { $0.name == api })
        XCTAssertEqual(part.env, ["APP_DEBUG": "true"])
        XCTAssertNil(StackRunner.environment(for: part, base: [:])["HERD_PHP_84_INI_SCAN_DIR"])
    }

    func testAPythonPartGetsTheBundle() throws {
        let root = bakery()
        write(root + "/ml/requirements.txt", "requests\n")
        _ = try DevtopTools.addProject(["path": root], env())
        let reply = try DevtopTools.updateProject(["project": "bakery", "part": "ml", "command": "python3 serve.py", "part_folder": "ml", "port": 8350, "trust_devtop_ca": true], env())
        let part = try XCTUnwrap(StackFile.load().first?.parts.first { $0.name == "ml" })
        XCTAssertEqual(part.env?["SSL_CERT_FILE"], DevtopTrust.bundle)
        XCTAssertEqual(part.env?["REQUESTS_CA_BUNDLE"], DevtopTrust.bundle)
        XCTAssertNil(part.env?["PHP_INI_SCAN_DIR"])
        XCTAssertTrue(reply.contains("Python: SSL_CERT_FILE and REQUESTS_CA_BUNDLE"), reply)
        XCTAssertTrue(FileManager.default.fileExists(atPath: DevtopTrust.bundle))
        XCTAssertEqual(DevtopTrust.trusted(part.env), [.node, .python])
    }

    func testTheServerTellsASessionAboutTheProjectItIsIn() {
        let root = bakery()
        let withRoot = Stack(root: root, parts: [StackPart(name: "web", folder: "web", command: "npm run dev", port: 4310)])
        let route = DomainRoute(domain: "bakery.test", target: "http://127.0.0.1:4310", project: root, part: "web")
        let inWeb = DevtopTools.instructions(cwd: root + "/web", stacks: [withRoot], routes: [route])
        XCTAssertTrue(inWeb.contains("This session is in bakery") && inWeb.contains("web :4310 (https://bakery.test)"), inWeb)
        let unsaved = DevtopTools.instructions(cwd: root + "/web", stacks: [], routes: [])
        XCTAssertTrue(unsaved.contains("isn't saved in Devtop yet"), unsaved)
        XCTAssertEqual(DevtopTools.instructions(cwd: dir, stacks: [], routes: []), DevtopTools.instructions)
    }
}
