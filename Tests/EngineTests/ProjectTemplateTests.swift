import XCTest
import Network
@testable import Engine

final class ProjectTemplateTests: XCTestCase {
    func testPinsTheDevScript() throws {
        let dir = NSTemporaryDirectory() + "tpl-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try #"{ "scripts": { "dev": "vite", "build": "vite build" } }"#.write(toFile: dir + "/package.json", atomically: true, encoding: .utf8)
        let vite = ProjectTemplate.all.first { $0.id == "vite" }!
        XCTAssertTrue(vite.pinPort(root: dir, port: 4021))
        XCTAssertEqual(try String(contentsOfFile: dir + "/package.json", encoding: .utf8), #"{ "scripts": { "dev": "vite --port 4021 --strictPort", "build": "vite build" } }"#)
    }
    func testPreferredStarters() {
        XCTAssertEqual(ProjectTemplate.preferred(chosen: ["rails", "next"], used: ["Laravel": 5]).map(\.id), ["next", "rails"])
        XCTAssertEqual(ProjectTemplate.preferred(chosen: nil, used: ["Laravel": 3, "Next.js": 1, "Cobol": 9]).map(\.id), ["laravel", "next"])
        XCTAssertEqual(ProjectTemplate.preferred(chosen: nil, used: [:]).map(\.id), ["next", "vite", "astro", "express", "laravel", "fastapi"])
        XCTAssertEqual(ProjectTemplate.preferred(chosen: [], used: [:]).map(\.id), ["next", "vite", "astro", "express", "laravel", "fastapi"])
        XCTAssertEqual(Set(ProjectTemplate.all.map(\.id)).count, ProjectTemplate.all.count)
    }
    func testToolsAreFoundLikeATerminal() {
        XCTAssertEqual(ToolCheck.available(["ls", "devtop-no-such-tool"]), ["ls"])
        XCTAssertTrue(Shell.userArgs("true").last!.contains("source ~/.zshrc"))
    }
    /// Runs every starter's real generator, as New Project does. Slow and online: DEVTOP_GENERATORS=1 swift test --filter Generators
    func testGenerators() throws {
        guard ProcessInfo.processInfo.environment["DEVTOP_GENERATORS"] == "1" else { throw XCTSkip("set DEVTOP_GENERATORS=1") }
        let tools = ToolCheck.available(Set(ProjectTemplate.all.flatMap(\.needs)))
        let base = NSTemporaryDirectory() + "gen-\(UUID().uuidString.prefix(6))"
        try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: base) }
        for t in ProjectTemplate.all where t.needs.allSatisfy(tools.contains) {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = Shell.userArgs("cd \(Shell.quote(base)) && \(t.command("app-" + t.id))")
            var env = ProcessInfo.processInfo.environment; env["CI"] = "1"; env["npm_config_yes"] = "true"; p.environment = env
            p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try p.run(); p.waitUntilExit()
            let root = base + "/app-" + t.id
            XCTAssertEqual(p.terminationStatus, 0, t.name)
            XCTAssertTrue(FileManager.default.fileExists(atPath: root), t.name)
            if t.pin != nil { XCTAssertTrue(t.pinPort(root: root, port: 4999), "\(t.name): dev script not pinned") }
        }
    }
    func testNames() {
        XCTAssertTrue(ProjectTemplate.validName("shop-web2"))
        XCTAssertFalse(ProjectTemplate.validName("Shop Web"))
        XCTAssertFalse(ProjectTemplate.validName("2shop"))
XCTAssertEqual(ProjectPlan(name: "shop", parent: "/x", apps: [.init(name: "web", template: ProjectTemplate.all[0], port: 4021)], domains: true).config, "name: shop\ncommand: npm run dev\nport: 4021\ndomain: shop.test\nhttps: true\n")
    }
}

final class RuntimesTests: XCTestCase {
    func testInstallCommandsUseTheRequestedVersion() {
        XCTAssertTrue(Runtimes.installCommand("node", ">=22")?.contains("22") ?? false)
        XCTAssertTrue(Runtimes.installCommand("python", "3.12.4")?.contains("3.12") ?? false)
        XCTAssertNil(Runtimes.installCommand("cobol", "1"))
    }
}

final class PackageAuditTests: XCTestCase {
    func testReadsAudits() {
        XCTAssertEqual(PackageAudit.npmSeverities(#"{"metadata":{"vulnerabilities":{"info":0,"low":1,"moderate":0,"high":2,"critical":1,"total":4}}}"#), ["low": 1, "high": 2, "critical": 1])
        XCTAssertEqual(PackageAudit.composerSeverities(#"{"advisories":{"guzzlehttp/guzzle":[{"severity":"high"},{"severity":"medium"}]},"abandoned":[]}"#), ["high": 1, "medium": 1])
        XCTAssertEqual(PackageAudit.jsonCount(#"{"react":{"current":"18.0.0"},"next":{"current":"14.0.0"}}"#), 2)
        var a = PackageAudit(manager: "npm"); a.advisories = ["high": 2]; a.outdated = 3
        XCTAssertEqual(a.summary, "2 high in npm audit · 3 outdated")
    }
}

final class BranchSnapshotTests: XCTestCase {
    func testReadsNotesAndBranches() throws {
        let b = DBTools.Backup(path: "/x/shop-2026-12-08T12-15-30+05-00-branch-feature_cart.dump", database: "shop", date: Date(), bytes: 1)
        XCTAssertEqual(DBTools.note(of: b), "branch-feature_cart")
        XCTAssertEqual(DBTools.branchNote("feature/cart"), "branch-feature_cart")
        XCTAssertNil(DBTools.note(of: DBTools.Backup(path: "/x/shop-2026-12-08T12-15-30+05-00.dump", database: "shop", date: Date(), bytes: 1)))
        let dir = NSTemporaryDirectory() + "git-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir + "/.git", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try "ref: refs/heads/feature/cart\n".write(toFile: dir + "/.git/HEAD", atomically: true, encoding: .utf8)
        XCTAssertEqual(Git.branch(dir), "feature/cart")
    }
}

final class BranchPreviewTests: XCTestCase {
    func testNamesAndWorktrees() throws {
        XCTAssertEqual(BranchPreview.slug("feature/Cart_v2"), "feature-cart-v2")
        XCTAssertEqual(BranchPreview.domain("shop.test", branch: "feature/cart"), "feature-cart.shop.test")
        XCTAssertEqual(BranchPreview.domain("*.shop.test", branch: "fix"), "fix.shop.test")
        XCTAssertEqual(BranchPreview.folder(root: "/dev/shop", branch: "fix/login"), "/dev/shop-fix-login")
        let p = BranchPreview.parse("worktree /dev/shop\nHEAD abc\nbranch refs/heads/main\n\nworktree /dev/shop-fix\nHEAD def\nbranch refs/heads/fix\n", main: "/dev/shop")
        XCTAssertEqual(p, [.init(folder: "/dev/shop-fix", branch: "fix")])

        // A real worktree in a throwaway repository, with the .env copied across.
        let base = NSTemporaryDirectory() + "bp-\(UUID().uuidString.prefix(6))", root = base + "/shop"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: base) }
        for a in [["init", "-q", "-b", "main"], ["-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-q", "--allow-empty", "-m", "x"]] { XCTAssertTrue(BranchPreview.git(root, a).ok) }
        try "PORT=4100\n".write(toFile: root + "/.env", atomically: true, encoding: .utf8)
        let f = try BranchPreview.create(root: root, branch: "feature/cart", create: true)
        XCTAssertEqual(try String(contentsOfFile: f + "/.env", encoding: .utf8), "PORT=4100\n")
        XCTAssertEqual(Git.branch(f), "feature/cart")
        XCTAssertEqual(BranchPreview.previews(root).map(\.branch), ["feature/cart"])
        XCTAssertEqual(BranchPreview.branches(root), ["feature/cart"])
        try BranchPreview.remove(root: root, folder: f)
        XCTAssertTrue(BranchPreview.previews(root).isEmpty)
    }
}

final class StartDiagnosisTests: XCTestCase {
    func testKnownCauses() {
        func d(_ s: String) -> StartDiagnosis.Finding? { StartDiagnosis.diagnose(s.components(separatedBy: "\n"), root: "/nonexistent") }
        XCTAssertEqual(d("Error: listen EADDRINUSE: address already in use :::4000")?.fix, .anotherPort)
        XCTAssertEqual(d("No application encryption key has been specified.")?.fix, .command("php artisan key:generate"))
        XCTAssertEqual(d("Error: connect ECONNREFUSED 127.0.0.1:6379")?.fix, .startService(6379))
        XCTAssertEqual(d("redis.exceptions.ConnectionError: Error 61 connecting to localhost:6380. Connection refused.")?.fix, .startService(6380))
        XCTAssertEqual(d("SQLSTATE[HY000] [1049] Unknown database 'shop'")?.fix, .createDatabase("shop"))
        XCTAssertEqual(d("sh: next: command not found")?.fix, .command("npm install"))
        XCTAssertEqual(d("ModuleNotFoundError: No module named 'fastapi'")?.title, "Python packages aren't installed")
        XCTAssertNil(d("ready on http://localhost:4000"))
        var b = RestartBackoff(), t = Date()
        XCTAssertEqual(b.next(now: t), 2); XCTAssertEqual(b.next(now: t), 5); XCTAssertEqual(b.next(now: t), 15); XCTAssertNil(b.next(now: t))
        XCTAssertEqual(b.next(now: t.addingTimeInterval(400)), 2)
    }
}

final class EnvDriftTests: XCTestCase {
    func testPlaceholdersAndDrift() {
        let ex = "APP_NAME=Shop\nSTRIPE_KEY=your-stripe-key\nMAIL_FROM=\"hello@example.com\"\nAPI_TOKEN=<token>\n"
        let env = "APP_NAME=Shop\nSTRIPE_KEY=your-stripe-key\nMAIL_FROM=hello@example.com\nAPI_TOKEN=abc123\n"
        XCTAssertEqual(ProjectHealth.placeholders(env: env, example: ex), ["STRIPE_KEY"])
        XCTAssertEqual(ProjectHealth.drift("PORT=4100\nAPP_URL=http://a.test\nQUEUE=redis\nDEBUG=true\n", "PORT=4000\nAPP_URL=http://b.test\nQUEUE=sync\nDEBUG=true\n"), ["QUEUE"])
    }
}

final class LaravelJobsTests: XCTestCase {
    /// A Laravel app beside its front end is found, and its own worker and scheduler are told from another app's.
    func testFindsAppsBesideTheirFrontEnd() throws {
        let root = NSTemporaryDirectory() + "devtop-jobs-\(UUID().uuidString)", fm = FileManager.default
        defer { try? fm.removeItem(atPath: root) }
        for d in ["bakery-backend", "bakery-frontend", "apps/orders", "vendor/kit"] { try fm.createDirectory(atPath: root + "/" + d, withIntermediateDirectories: true) }
        for f in ["bakery-backend/artisan", "apps/orders/artisan", "vendor/kit/artisan", "bakery-frontend/package.json"] { try "".write(toFile: root + "/" + f, atomically: true, encoding: .utf8) }
        XCTAssertEqual(LaravelJobs.folders(root), ["bakery-backend", "apps/orders"])
        XCTAssertEqual(LaravelJobs.folders(root + "/bakery-backend"), [""])
        XCTAssertEqual(LaravelJobs.folders(root + "/bakery-frontend"), [])

        let st = Stack(root: root, parts: [StackPart(name: "api", folder: "bakery-backend", command: "php artisan serve"),
                                           StackPart(name: "api-queue", folder: "bakery-backend", command: "php artisan queue:listen --tries=1"),
                                           StackPart(name: "orders-clock", command: "cd apps/orders && php artisan schedule:work")])
        XCTAssertEqual(LaravelJobs.runner(LaravelJobs.workerWords, folder: "bakery-backend", in: st)?.name, "api-queue")
        XCTAssertNil(LaravelJobs.runner(LaravelJobs.schedulerWords, folder: "bakery-backend", in: st))
        XCTAssertNil(LaravelJobs.runner(LaravelJobs.workerWords, folder: "apps/orders", in: st))
        XCTAssertEqual(LaravelJobs.runner(LaravelJobs.schedulerWords, folder: "apps/orders", in: st)?.name, "orders-clock")

        let env = root + "/bakery-backend/.env"
        for (text, sync) in [("QUEUE_CONNECTION=sync\n", true), ("QUEUE_CONNECTION=\"sync\" # local\n", true), ("QUEUE_CONNECTION=redis\n", false), ("# QUEUE_CONNECTION=sync\n", false), ("QUEUE_CONNECTION=\n", false)] {
            try text.write(toFile: env, atomically: true, encoding: .utf8)
            XCTAssertEqual(LaravelJobs.runsAtOnce(root + "/bakery-backend"), sync, text)
        }
    }
    func testParsesArtisan() {
        let failed = """

          2026-12-08 10:15:02 9f2c1d6e-58f0-4bb2-9b8a-0b7a6f2d1c11 ........ database@default App\\Jobs\\SendInvoice
          2026-12-08 10:16:40 1a2b3c4d-0000-4bb2-9b8a-0b7a6f2d1c12 ........ redis@emails App\\Mail\\OrderShipped

        """
        let f = LaravelJobs.parseFailed(failed)
        XCTAssertEqual(f.count, 2)
        XCTAssertEqual(f[1].queue, "redis@emails"); XCTAssertEqual(f[0].job, "App\\Jobs\\SendInvoice")
        let sched = """

          0 * * * *  php artisan inspire .......... Next Due: 15 minutes from now
          */5 * * * * Closure at: routes/console.php:12 ... Next Due: 2 minutes from now

        """
        let s = LaravelJobs.parseSchedule(sched)
        XCTAssertEqual(s.map(\.command), ["inspire", "Closure at: routes/console.php:12"])
        XCTAssertEqual(s[0].cron, "0 * * * *"); XCTAssertEqual(s[1].next, "2 minutes from now")
        XCTAssertEqual(LaravelJobs.parseSchedule(" 0 0 * * * php artisan sanctum:prune-expired --hours=24 Next Due: 16 hours from now").first?.command, "sanctum:prune-expired --hours=24")
    }
}

final class ProjectServiceTests: XCTestCase {
    func testEnvAndBucket() {
        let minio = ProjectService.all.first { $0.id == "minio" }!
        XCTAssertEqual(ProjectService.bucket(for: "/dev/Shop_Web"), "shop-web")
        XCTAssertEqual(ProjectService.bucket(for: "/dev/ab"), "app-ab")
        XCTAssertTrue(minio.env(laravel: true, bucket: "shop").contains("AWS_BUCKET=shop"))
        let redis = ProjectService.all.first { $0.id == "redis" }!
        XCTAssertEqual(redis.env(laravel: true, bucket: "", everything: true).count, 5)
        XCTAssertEqual(redis.env(laravel: false, bucket: "").last, "REDIS_URL=redis://127.0.0.1:6379")
    }
}

final class TrafficStatsTests: XCTestCase {
    func testPagesAndSlowdowns() {
        XCTAssertEqual(TrafficStats.pattern("/orders/1042/items?x=1"), "/orders/:id/items")
        XCTAssertEqual(TrafficStats.pattern("/u/9f2c1d6e-58f0-4bb2-9b8a-0b7a6f2d1c11"), "/u/:id")
        XCTAssertTrue(TrafficStats.isNoise("/_next/static/chunks/main.js"))
        XCTAssertTrue(TrafficStats.isNoise("/logo.png"))
        XCTAssertFalse(TrafficStats.isNoise("/api/orders"))
        let t0 = Date(timeIntervalSince1970: 1_000_000), change = t0.addingTimeInterval(100)
        func e(_ path: String, _ ms: Int, _ at: Double, status: Int = 200) -> AccessEntry {
            AccessEntry(time: t0.addingTimeInterval(at), domain: "shop.test", route: "r", method: "GET", path: path, status: status, millis: ms, error: nil, secure: true)
        }
        var list: [AccessEntry] = []
        for i in 0..<6 { list.append(e("/orders/\(i)", 120, Double(i))); list.append(e("/orders/\(i)", 400, 200 + Double(i))) }
        for i in 0..<6 { list.append(e("/", 30, Double(i))) }
        list.append(e("/api/pay", 50, 5, status: 500))
        let pages = TrafficStats.pages(list)
        XCTAssertEqual(pages.first?.path, "/orders/:id")
        XCTAssertEqual(pages.first(where: { $0.path == "/api/pay" })?.errors, 1)
        let slow = TrafficStats.slowdowns(list, after: change)
        XCTAssertEqual(slow.map(\.path), ["/orders/:id"])
        XCTAssertEqual(slow.first?.slower?.before, 120)
    }

    /// A project with several domains: the same path on two of them is two pages, each with its own times.
    func testTheSamePathOnTwoDomainsIsTwoPages() {
        func e(_ domain: String, _ ms: Int) -> AccessEntry {
            AccessEntry(time: Date(), domain: domain, route: "r", method: "GET", path: "/", status: 200, millis: ms, error: nil, secure: true)
        }
        let list = [e("orchard.test", 20), e("Orchard.test:443", 20), e("admin.orchard.test", 900)]
        let pages = TrafficStats.pages(list)
        XCTAssertEqual(pages.map(\.domain), ["admin.orchard.test", "orchard.test"])
        XCTAssertEqual(pages.map(\.p50), [900, 20])
        XCTAssertEqual(pages.map(\.count), [1, 2])
        XCTAssertEqual(TrafficStats.domains(list), ["admin.orchard.test", "orchard.test"])
    }
}

final class LinkGateTests: XCTestCase {
    func testPasswordAndForwarding() throws {
        XCTAssertTrue(LinkGate.authorized(nil, password: nil))
        XCTAssertFalse(LinkGate.authorized(nil, password: "pw"))
        XCTAssertTrue(LinkGate.authorized("Basic " + Data("anyone:pw".utf8).base64EncodedString(), password: "pw"))
        XCTAssertFalse(LinkGate.authorized("Basic " + Data("anyone:px".utf8).base64EncodedString(), password: "pw"))

        // A tiny upstream that echoes the Host header it got.
        let upstream = try NWListener(using: .tcp, on: .any)
        let q = DispatchQueue(label: "t")
        let ready = expectation(description: "up")
        upstream.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        upstream.newConnectionHandler = { c in
            c.start(queue: q)
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { d, _, _, _ in
                let req = String(decoding: d ?? Data(), as: UTF8.self)
                let host = req.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("host:") } ?? ""
                let body = host + (req.contains("Connection: close") ? " close" : "")
                c.send(content: Data("HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
            }
        }
        upstream.start(queue: q)
        wait(for: [ready], timeout: 5)
        defer { upstream.cancel() }
        let gate = LinkGate(target: upstream.port!.rawValue, hostHeader: "shop.test", password: "pw")
        let port = try gate.start()
        defer { gate.stop() }
        func get(_ auth: String?) throws -> (Int, String) {
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!)
            if let auth { r.setValue("Basic " + Data("x:\(auth)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization") }
            r.setValue("203.0.113.9", forHTTPHeaderField: "CF-Connecting-IP")
            let done = expectation(description: "get")
            var out = (0, "")
            URLSession(configuration: .ephemeral).dataTask(with: r) { d, resp, _ in
                out = ((resp as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: d ?? Data(), as: UTF8.self)); done.fulfill()
            }.resume()
            wait(for: [done], timeout: 10)
            return out
        }
        XCTAssertEqual(try get(nil).0, 401)
        let ok = try get("pw")
        XCTAssertEqual(ok.0, 200)
        XCTAssertEqual(ok.1, "Host: shop.test close")
        XCTAssertEqual(gate.counted.visitors, 1)
        XCTAssertGreaterThanOrEqual(gate.counted.refused, 1) // URLSession may try once without the header first
    }
}

final class PreviewDatabaseTests: XCTestCase {
    func testRenameInEnv() throws {
        let dir = NSTemporaryDirectory() + "env-\(UUID().uuidString.prefix(6))"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try "DB_DATABASE=shop\nDATABASE_URL=\"postgresql://postgres@127.0.0.1:5432/shop?schema=public\"\nOTHER=shop\n".write(toFile: dir + "/.env", atomically: true, encoding: .utf8)
        try DBTools.renameInEnv(root: dir, from: "shop", to: "shop_feature_cart")
        XCTAssertEqual(try String(contentsOfFile: dir + "/.env", encoding: .utf8),
                       "DB_DATABASE=shop_feature_cart\nDATABASE_URL=\"postgresql://postgres@127.0.0.1:5432/shop_feature_cart?schema=public\"\nOTHER=shop\n")
    }
}

final class OutdatedTests: XCTestCase {
    func testReadsOutdated() {
        let n = PackageAudit.npmOutdated(#"{"next":{"current":"14.2.3","wanted":"14.2.15","latest":"15.1.0"},"zod":{"current":"3.22.0","wanted":"3.23.8","latest":"3.23.8"}}"#, manager: "npm")
        XCTAssertEqual(n.map(\.name), ["next", "zod"])
        XCTAssertTrue(n[0].major); XCTAssertFalse(n[1].major)
        XCTAssertEqual(n[0].command(latest: false), "npm install next@14.2.15")
        let c = PackageAudit.composerOutdated(#"{"installed":[{"name":"laravel/framework","version":"v11.9.0","latest":"v11.31.0","latest-status":"semver-safe-update"}]}"#)
        XCTAssertEqual(c.first?.command(latest: false), "composer update laravel/framework --with-dependencies")
    }
}

final class WeekTimeTests: XCTestCase {
    func testDays() throws {
        let path = NSTemporaryDirectory() + "h-\(UUID().uuidString).db"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let h = try XCTUnwrap(History(path: path))
        let monday = Calendar.current.startOfDay(for: Date().addingTimeInterval(-4 * 86400)) // history keeps 30 days
        for m in 0..<90 { h.add(["/dev/shop": (m < 30 ? 20 : 1, 1e8)], at: monday.addingTimeInterval(9 * 3600 + Double(m) * 60)) }
        for m in 0..<45 { h.add(["/dev/shop": (2, 1e8)], at: monday.addingTimeInterval(86400 + 10 * 3600 + Double(m) * 60)) }
        h.flush()
        let d = try XCTUnwrap(h.days(since: monday, days: 7)["/dev/shop"])
        XCTAssertEqual(d[0], History.Day(running: 90, busy: 30))
        XCTAssertEqual(d[1].running, 45)
        XCTAssertEqual(d[2].running, 0)
    }
}

final class PhoneTrustTests: XCTestCase {
    func testProfileHoldsTheCertificate() throws {
        let der = Data([0x30, 0x82, 0x01, 0x0a])
        let pem = "-----BEGIN CERTIFICATE-----\n" + der.base64EncodedString() + "\n-----END CERTIFICATE-----\n"
        XCTAssertEqual(PhoneTrust.der(pem), der)
        let plist = try PropertyListSerialization.propertyList(from: PhoneTrust.profile(der: der), format: nil) as? [String: Any]
        let content = try XCTUnwrap((plist?["PayloadContent"] as? [[String: Any]])?.first)
        XCTAssertEqual(content["PayloadType"] as? String, "com.apple.security.root")
        XCTAssertEqual(content["PayloadContent"] as? Data, der)
    }
}

final class ToolInstallTests: XCTestCase {
    func testWhatEachToolNeeds() {
        func plan(_ m: [String], has: Set<String> = [], brew: Bool = true, nvm: String? = nil) -> ToolInstall? { ToolInstall.plan(m, has: has, brew: brew, nvm: nvm) }
        XCTAssertNil(plan([])); XCTAssertNil(plan(["cobol"]))
        XCTAssertEqual(plan(["php", "composer"])?.command, "brew install php composer"); XCTAssertEqual(plan(["php", "composer"])?.title, "PHP and Composer")
        XCTAssertEqual(plan(["rails"])?.command, "brew install ruby && gem install rails --no-document")
        XCTAssertEqual(plan(["rails"], has: ["ruby"], brew: false), ToolInstall(title: "Rails", command: "gem install rails --no-document", needsHomebrew: false), "a Ruby that is new enough is kept")
        XCTAssertEqual(plan(["go"], brew: false)?.needsHomebrew, true)
        XCTAssertEqual(plan(["node"], brew: false, nvm: "/w/nvm.sh")?.command, "source /w/nvm.sh && nvm install --lts && nvm alias default 'lts/*'")
        for t in Set(ProjectTemplate.all.flatMap(\.needs)) { XCTAssertNotNil(plan([t]), "every starter's tools can be installed: \(t)") }
    }
    /// A `ruby` that keeps its gems in a folder off the PATH, as Homebrew's does, beside a `rails` that only says to install it.
    func testRailsIsFoundWhereGemsPutIt() throws {
        let dir = NSTemporaryDirectory() + "gems-\(UUID().uuidString)"; defer { try? FileManager.default.removeItem(atPath: dir) }
        func tool(_ p: String, _ t: String) throws {
            try FileManager.default.createDirectory(atPath: (dir + "/" + p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try ("#!/bin/sh\n" + t).write(toFile: dir + "/" + p, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir + "/" + p)
        }
        try tool("bin/ruby", "printf %s '\(dir)/gems'"); try tool("bin/rails", "echo 'Rails is not currently installed'")
        func run() throws -> String {
            let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-c", "PATH='\(dir)/bin':$PATH; " + ProjectTemplate.all.first { $0.id == "rails" }!.command("shop")]
            p.standardOutput = out; p.standardError = Pipe(); try p.run(); let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return String(decoding: d, as: UTF8.self)
        }
        XCTAssertEqual(try run(), "", "not the stub")
        try tool("gems/rails", "echo made $2"); XCTAssertEqual(try run(), "made shop\n")
    }
}

/// A project of several apps, made with stand-in generators.
final class ProjectPlanTests: XCTestCase {
    var dir = ""
    override func setUp() { dir = NSTemporaryDirectory() + "plan-\(UUID().uuidString.prefix(8))"; try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }
    func template(_ id: String) -> ProjectTemplate { ProjectTemplate.all.first { $0.id == id }! }
    func bakery(domains: Bool = true) -> ProjectPlan {
        ProjectPlan(name: "bakery", parent: dir, apps: [.init(name: "web", template: template("next"), port: 4101), .init(name: "admin", template: template("vite"), port: 4102),
                                                        .init(name: "mobile", template: template("expo"), port: 4103), .init(name: "api", template: template("laravel"), port: 8101)], domains: domains)
    }

    func testEachAppKnowsItsPlace() {
        let p = bakery()
        XCTAssertEqual(p.apps.map { p.domain($0) }, ["bakery.test", "admin.bakery.test", nil, "api.bakery.test"])
        XCTAssertEqual(p.apps.map { p.env($0) }, [["NEXT_PUBLIC_API_URL=https://api.bakery.test"], ["VITE_API_URL=https://api.bakery.test"], ["EXPO_PUBLIC_API_URL=https://api.bakery.test"],
                                                  ["APP_URL=https://api.bakery.test", "SERVER_PORT=8101"]])
        XCTAssertEqual(p.parts.map(\.after), [["api"], ["api"], ["api"], nil])
        XCTAssertEqual(p.parts[3].env, ["FRONTEND_URL": "https://bakery.test,https://admin.bakery.test"])
        XCTAssertEqual(p.parts.map(\.folder), ["web", "admin", "mobile", "api"])
        XCTAssertNil(StartOrder.problem(p.parts), "the order can be used")
        XCTAssertEqual(bakery(domains: false).env(bakery().apps[0]).first, "NEXT_PUBLIC_API_URL=http://localhost:8101")
        var twice = p; twice.apps[1].name = "web"
        XCTAssertNotNil(twice.problem(twice.apps[1])); XCTAssertNil(p.problem(p.apps[0]))
        let alone = ProjectPlan(name: "kiln", parent: dir, apps: [.init(name: "web", template: template("laravel"), port: 8102)], domains: true)
        XCTAssertEqual(alone.domain(alone.apps[0]), "kiln.test"); XCTAssertEqual(alone.root(alone.apps[0]), dir + "/kiln"); XCTAssertNil(alone.parts[0].env)
    }

    func testATeammateGetsTheSameProject() throws {
        let p = bakery(), c = ProjectConfig.parse(p.config)
        XCTAssertEqual(c.name, "bakery")
        XCTAssertEqual(c.parts, p.parts)
        XCTAssertEqual(c.domains, ["bakery.test", "admin.bakery.test", "api.bakery.test"])
        XCTAssertEqual(c.addresses.map(\.part), ["web", "admin", "api"]); XCTAssertTrue(c.addresses.allSatisfy(\.https))
        try p.config.write(toFile: dir + "/.devtop.yaml", atomically: true, encoding: .utf8)
        XCTAssertEqual(StackSuggest.parts(root: dir, registry: nil), p.parts)
        // One app's command is a whole command line.
        XCTAssertEqual(ProjectConfig.parse("command: npm run dev\nport: 4000").part?.command, "npm run dev")
        // A file from elsewhere can't send a part outside the project.
        XCTAssertEqual(ProjectConfig.parse("parts:\n  a:\n    folder: ../../elsewhere\n    command: ls").parts.first?.folder, "")
    }

    func testRestartOnChange() throws {
        func watch(_ line: String) -> Bool? { ProjectConfig.parse("command: php artisan queue:work\n" + line).part?.watch }
        XCTAssertNil(watch(""))
        XCTAssertEqual(watch("restart_on_change: true"), true)
        XCTAssertEqual(watch("restart_on_change: Yes # reload the worker"), true)
        // Off is left out, as in a saved part; so is anything that doesn't say yes.
        XCTAssertNil(watch("restart_on_change: false"))
        XCTAssertNil(watch("restart_on_change: sometimes"))
        XCTAssertNil(watch("restart_on_change:"))
        XCTAssertNil(watch("restart_on_change: [true]"))

        // Each app says it for itself, and the part Devtop saves keeps it.
        let yaml = "parts:\n  web:\n    command: npm run dev\n  worker:\n    command: php artisan queue:work\n    restart_on_change: true\n"
        try yaml.write(toFile: dir + "/.devtop.yaml", atomically: true, encoding: .utf8)
        let parts = StackSuggest.parts(root: dir, registry: nil)
        XCTAssertEqual(parts.map(\.watch), [nil, true])
        XCTAssertEqual(try JSONDecoder().decode([StackPart].self, from: JSONEncoder().encode(parts)), parts)
    }

    func testMakingSeveralApps() throws {
        // Generators that behave like the real ones: one starts its own repository, one leaves a dev script to pin.
        let web = ProjectTemplate(id: "next", name: "Next.js", detail: "", icon: "", language: "", create: #"mkdir {name} && git init -q {name} && echo '{"scripts":{"dev": "next dev"}}' > {name}/package.json"#,
                                  run: "npm run dev", pin: (#""dev": "next dev"#, #""dev": "next dev -p {port}"#), needs: [])
        let api = ProjectTemplate(id: "express", name: "Express", detail: "", icon: "", language: "", create: "mkdir {name}", run: "PORT={port} npm run dev", needs: [])
        let p = ProjectPlan(name: "orchard", parent: dir, apps: [.init(name: "web", template: web, port: 4111), .init(name: "api", template: api, port: 8111)], domains: false)
        try p.prepare()
        for a in p.apps {
            let r = GitCLI.launch("/bin/sh", ["-c", p.command(a)], environment: ProcessInfo.processInfo.environment, timeout: 20)
            XCTAssertEqual(r.status, 0, r.err); p.finish(a)
        }
        try p.writeConfig(); p.startRepository()
        func read(_ f: String) -> String { (try? String(contentsOfFile: dir + "/orchard/" + f, encoding: .utf8)) ?? "" }
        XCTAssertTrue(read("web/package.json").contains("next dev -p 4111"))
        XCTAssertEqual(read("web/.env").trimmingCharacters(in: .whitespacesAndNewlines), "NEXT_PUBLIC_API_URL=http://localhost:8111")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/orchard/web/.git"), "one repository for the project")
        let status = GitCLI.run(dir + "/orchard", ["status", "--porcelain", "-uall"])
        XCTAssertTrue(String(decoding: status.data, as: UTF8.self).contains("web/package.json")); XCTAssertFalse(String(decoding: status.data, as: UTF8.self).contains(".env"))
        XCTAssertThrowsError(try p.prepare(), "a folder that exists is never written over")
    }

    func testPorts() {
        let r = PortRegistry(markdown: "# Ports — `~/dev`\n\nNext free: Choir FE **3014** · Choir BE **8014** · other FE **4023** · other BE **8142**.\n\n| Port | Project | Service |\n|---|---|---|\n| 4024 | kiln | web |\n")
        XCTAssertEqual(ProjectPlan.port(.web, registry: r, taken: []), 4023)
        XCTAssertEqual(ProjectPlan.port(.web, registry: r, taken: [4023]), 4025)
        XCTAssertEqual(ProjectPlan.port(.api, registry: r, taken: []), 8142)
        XCTAssertEqual(ProjectPlan.port(.api, registry: nil, taken: [8100]), 8101)
        XCTAssertEqual(ProjectPlan.port(.mobile, registry: nil, taken: []), 4100)
    }

    /// The real generators, side by side in one project. Slow and online: DEVTOP_GENERATORS=1 swift test --filter RealMonorepo
    func testRealMonorepo() throws {
        guard ProcessInfo.processInfo.environment["DEVTOP_GENERATORS"] == "1" else { throw XCTSkip("set DEVTOP_GENERATORS=1") }
        let p = ProjectPlan(name: "bakery", parent: dir, apps: [.init(name: "web", template: template("next"), port: 4101), .init(name: "api", template: template("laravel"), port: 8101),
                                                               .init(name: "orders", template: template("express"), port: 8103), .init(name: "oven", template: template("fastapi"), port: 8104),
                                                               .init(name: "mobile", template: template("expo"), port: 4103)], domains: false)
        try p.prepare()
        for a in p.apps {
            let q = Process(); q.executableURL = URL(fileURLWithPath: "/bin/zsh"); q.arguments = Shell.userArgs(p.command(a))
            var env = ProcessInfo.processInfo.environment; env["CI"] = "1"; env["npm_config_yes"] = "true"; q.environment = env
            let log = dir + "/\(a.name).log"; FileManager.default.createFile(atPath: log, contents: nil)
            q.standardInput = FileHandle.nullDevice; q.standardOutput = FileHandle(forWritingAtPath: log); q.standardError = q.standardOutput
            try q.run(); q.waitUntilExit(); p.finish(a)
            XCTAssertEqual(q.terminationStatus, 0, a.template.name + "\n" + ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").suffix(800))
            if a.template.pin != nil { XCTAssertTrue(((try? String(contentsOfFile: p.root(a) + "/package.json", encoding: .utf8)) ?? "").contains("\(a.port!)"), "\(a.name) isn't pinned") }
            XCTAssertFalse(FileManager.default.fileExists(atPath: p.root(a) + "/.git"), a.name)
        }
        let files = String(decoding: GitCLI.run(p.root, ["status", "--porcelain", "-uall"]).data, as: UTF8.self)
        for a in p.apps { XCTAssertTrue(files.contains("?? \(a.name)/"), a.name) }
        XCTAssertFalse(files.contains("node_modules/") || files.contains("vendor/") || files.contains("/.env\n"), String(files.prefix(600)))
        // The small APIs answer, and only the project's own website may call them.
        for name in ["orders", "oven"] {
            let a = p.apps.first { $0.name == name }!, q = Process(); q.executableURL = URL(fileURLWithPath: "/bin/zsh")
            q.arguments = Shell.userArgs("cd \(Shell.quote(p.root(a))) && export FRONTEND_URL=http://localhost:4101 && exec \(name == "orders" ? "env PORT=8103 node index.js" : ".venv/bin/uvicorn main:app --port 8104")")
            q.standardOutput = FileHandle.nullDevice; q.standardError = FileHandle.nullDevice; try q.run(); defer { q.terminate(); q.waitUntilExit() }
            var out = ""
            for _ in 0..<40 where !out.contains("200") { usleep(250_000); out = String(decoding: GitCLI.launch("/usr/bin/curl", ["-si", "-H", "Origin: http://localhost:4101", "http://127.0.0.1:\(a.port!)/"], environment: [:], timeout: 5).data, as: UTF8.self) }
            XCTAssertTrue(out.lowercased().contains("access-control-allow-origin: http://localhost:4101"), name + out)
            let other = String(decoding: GitCLI.launch("/usr/bin/curl", ["-si", "-H", "Origin: http://elsewhere.example", "http://127.0.0.1:\(a.port!)/"], environment: [:], timeout: 5).data, as: UTF8.self)
            XCTAssertFalse(other.contains("elsewhere.example"), name)
        }
    }
}
