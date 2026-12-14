import XCTest
@testable import Engine

/// add_domain, remove_domain, test_domain, connect_mail, check_env and fill_env_from_example, on made-up projects in a
/// temporary folder. Domain tools talk to a devtopd socket that doesn't exist, so nothing real is touched.
final class SetupToolsTests: XCTestCase {
    var dir = ""
    var offline: DaemonClient { DaemonClient(socket: dir + "/no-devtopd.sock") }

    override func setUpWithError() throws {
        dir = NSTemporaryDirectory() + "setup-tools-\(UUID().uuidString.prefix(8))"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        dir = URL(fileURLWithPath: dir).resolvingSymlinksInPath().path
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }

    func write(_ path: String, _ text: String) {
        let p = dir + "/" + path
        try? FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: p, contents: Data(text.utf8))
    }
    func read(_ path: String) -> String { (try? String(contentsOfFile: dir + "/" + path, encoding: .utf8)) ?? "" }

    /// A Laravel back end in backend/ and a Next.js front end in frontend/, saved as two parts.
    func monorepo() -> DevtopTools.Env {
        write("bakery/backend/artisan", "")
        write("bakery/backend/composer.json", "{}")
        write("bakery/frontend/package.json", #"{"scripts":{"dev":"next dev"}}"#)
        let st = Stack(root: dir + "/bakery", parts: [StackPart(name: "api", folder: "backend", command: "php artisan serve", port: 8190),
                                                      StackPart(name: "web", folder: "frontend", command: "npm run dev", port: 4190)])
        var e = DevtopTools.Env()
        e.stacks = { [st] }
        return e
    }

    // MARK: Domains

    func testDomainRouteUsesThePartsPortAndLinksTheProject() throws {
        let e = monorepo()
        let r = try DevtopTools.domainRoute(["domain": "https://Bakery.test/", "project": "bakery", "part": "web"], e)
        XCTAssertEqual(r.domain, "bakery.test")
        XCTAssertEqual(r.target, "http://127.0.0.1:4190")
        XCTAssertEqual(r.project, dir + "/bakery")
        XCTAssertEqual(r.part, "web")
        XCTAssertEqual(r.tls, .local)
        XCTAssertTrue(r.preserveHost)

        let byPort = try DevtopTools.domainRoute(["domain": "api.bakery.test", "port": 8190, "project": "bakery", "http_only": true], e)
        XCTAssertEqual(byPort.part, "api")
        XCTAssertEqual(byPort.tls, .none)

        let plain = try DevtopTools.domainRoute(["domain": "*.bakery.test", "url": "http://127.0.0.1:9999"], e)
        XCTAssertNil(plain.project)
        XCTAssertFalse(plain.preserveHost)
    }

    func testDomainRouteRefusesBadInput() {
        let e = monorepo()
        XCTAssertThrowsError(try DevtopTools.domainRoute(["domain": "bakery"], e)) { XCTAssertTrue("\($0.localizedDescription)".contains("isn't a domain")) }
        XCTAssertThrowsError(try DevtopTools.domainRoute(["domain": "127.0.0.1", "port": 4000], e))
        XCTAssertThrowsError(try DevtopTools.domainRoute(["domain": "bakery.test"], e)) { XCTAssertTrue("\($0.localizedDescription)".contains("port")) }
        XCTAssertThrowsError(try DevtopTools.domainRoute(["domain": "bakery.test", "port": 70000], e))
        XCTAssertThrowsError(try DevtopTools.domainRoute(["domain": "bakery.test", "url": "ftp://x"], e)) { XCTAssertTrue("\($0.localizedDescription)".contains("http://")) }
        XCTAssertThrowsError(try DevtopTools.domainRoute(["domain": "bakery.test", "project": "bakery"], e)) { XCTAssertTrue("\($0.localizedDescription)".contains("several parts")) }
        XCTAssertThrowsError(try DevtopTools.domainRoute(["domain": "bakery.test", "project": "bakery", "part": "worker"], e)) { XCTAssertTrue("\($0.localizedDescription)".contains("no part called worker")) }
    }

    func testDomainToolsSayWhenLocalDomainsArentSetUp() {
        let e = monorepo()
        for work in [{ try DevtopTools.addDomain(["domain": "bakery.test", "port": 4190], e, client: self.offline) },
                     { try DevtopTools.removeDomain(["domain": "bakery.test"], client: self.offline) },
                     { try DevtopTools.testDomain(["domain": "bakery.test"], DevtopTools.Env(), client: self.offline) }] {
            XCTAssertThrowsError(try work()) { XCTAssertTrue($0.localizedDescription.contains("Devtop › Domains"), $0.localizedDescription) }
        }
    }

    func testAddDomainsTakesAListAndReportsEach() {
        let e = monorepo()
        XCTAssertThrowsError(try DevtopTools.addDomains(["project": "bakery", "domains": [["domain": "bakery.test", "part": "web"], ["domain": "api.bakery.test", "part": "api"], ["domain": "nope"]]], e, client: offline)) {
            let m = $0.localizedDescription
            XCTAssertTrue(m.contains("Devtop › Domains"), m)
            XCTAssertTrue(m.contains("nope: not added."), m)
        }
        XCTAssertThrowsError(try DevtopTools.addDomains(["domains": [["domain": "nope"]]], e, client: offline)) { XCTAssertTrue($0.localizedDescription.contains("isn't a domain")) }
        XCTAssertThrowsError(try DevtopTools.addDomains(["domains": [] as [Any]], e, client: offline))
    }

    func testAddDomainListsSettingsThatStillPointAtThePort() throws {
        _ = monorepo()
        write("bakery/frontend/.env.local", "NEXTAUTH_URL=http://localhost:4190\nNEXT_PUBLIC_API_URL=http://127.0.0.1:8190/api\nSECRET=http://localhost:41900\n")
        write("bakery/backend/.env", "APP_URL=http://127.0.0.1:8190\nFRONTEND_URL=http://localhost:4190/\nLOGTO_ENDPOINT=http://localhost:4190\n")
        let st = Stack(root: dir + "/bakery", parts: [StackPart(name: "api", folder: "backend", command: "php artisan serve", port: 8190),
                                                      StackPart(name: "web", folder: "frontend", command: "npm run dev", port: 4190)])
        let text = try XCTUnwrap(DevtopTools.portReferences(st, port: 4190, part: "web", url: "https://bakery.test"))
        XCTAssertTrue(text.contains("frontend: NEXTAUTH_URL (.env.local)."), text)
        XCTAssertTrue(text.contains("In bakery's other parts: backend: FRONTEND_URL, LOGTO_ENDPOINT (.env)."), text)
        XCTAssertTrue(text.contains("https://bakery.test") && text.contains("redirect URIs"), text)
        XCTAssertFalse(text.contains("SECRET") || text.contains("localhost:"), text)
        XCTAssertNil(DevtopTools.portReferences(st, port: 9999, part: nil, url: "https://x.test"))
    }

    func testAddDomainTakesPathRoutes() throws {
        let e = monorepo()
        let r = try DevtopTools.domainRoute(["domain": "auth.bakery.test", "port": 4190, "project": "bakery",
                                             "routes": [["path": "/efaas/logout/*", "port": 8190], ["path": "/hooks", "url": "http://127.0.0.1:9100/in"]]], e)
        XCTAssertEqual(r.paths, [PathRoute(prefix: "/efaas/logout", target: "http://127.0.0.1:8190"), PathRoute(prefix: "/hooks", target: "http://127.0.0.1:9100/in")])
        XCTAssertEqual(r.target(forPath: "/efaas/logout/callback"), "http://127.0.0.1:8190")
        XCTAssertEqual(r.target(forPath: "/"), "http://127.0.0.1:4190")
        XCTAssertEqual(try DevtopTools.pathRoutes([["path": "/*", "port": 4000]]).first?.prefix, "/")
        for bad: Any in [[["path": "api", "port": 4000]], [["path": "/a/*/b", "port": 4000]], [["path": "/a"]], [["path": "/a", "port": 1], ["path": "/a/*", "port": 2]],
                         [["path": "/a", "port": 70000]], "/a"] {
            XCTAssertThrowsError(try DevtopTools.pathRoutes(bad), "\(bad)")
        }
        XCTAssertThrowsError(try DevtopTools.domainRoute(["domain": "x.test", "port": 4000, "routes": [["path": "/a", "url": "ftp://x"]]], e))
    }

    func testSwitchToDomainRewritesOnlyThatPortsSettings() throws {
        var e = monorepo()
        e.routes = { [] }
        write("bakery/backend/.env", "APP_URL=http://localhost:8190/app?x=1\nFRONTEND_URL=http://localhost:4190\nDB_HOST=127.0.0.1:8190\n"
              + "LOGTO_REDIRECT_URI=http://localhost:8190/sso/callback?prompt=login\nOTHER=http://localhost:81900\nSECRET=hunter2\n")
        write("bakery/frontend/.env.local", "NEXT_PUBLIC_API=http://127.0.0.1:8190/api\nREVERB=ws://localhost:8190/ws\nCORS_ORIGINS=http://localhost:4190,http://localhost:8190\n")
        let before = (read("bakery/backend/.env"), read("bakery/frontend/.env.local"))
        let a: [String: Any] = ["project": "bakery", "part": "api", "domain": "api.bakery.test"]
        let dry = try DevtopTools.switchToDomain(a, e, client: offline, forwarded: true)
        XCTAssertTrue(dry.contains("dry run"), dry)
        XCTAssertTrue(dry.contains("backend: APP_URL, LOGTO_REDIRECT_URI (.env)"), dry)
        XCTAssertTrue(dry.contains("frontend: NEXT_PUBLIC_API, REVERB, CORS_ORIGINS (.env.local)"), dry)
        XCTAssertTrue(dry.contains("Left alone") && dry.contains("DB_HOST (.env)"), dry)
        XCTAssertTrue(dry.contains("LOGTO_REDIRECT_URI (backend/.env): https://api.bakery.test/sso/callback"), dry)
        XCTAssertTrue(dry.contains("CORS_ORIGINS (frontend/.env.local): https://api.bakery.test"), dry)
        XCTAssertTrue(dry.contains("no domain called api.bakery.test"), dry)
        for v in ["x=1", "prompt=login", "hunter2", "localhost:", "127.0.0.1:8190", "FRONTEND_URL", "OTHER"] { XCTAssertFalse(dry.contains(v), "\(v) in \(dry)") }
        XCTAssertEqual(read("bakery/backend/.env"), before.0)
        XCTAssertEqual(read("bakery/frontend/.env.local"), before.1)

        var applied = a; applied["apply"] = true
        let done = try DevtopTools.switchToDomain(applied, e, client: offline, forwarded: true)
        XCTAssertTrue(done.contains("Changed:") && done.contains("kept a copy"), done)
        XCTAssertEqual(read("bakery/backend/.env"), "APP_URL='https://api.bakery.test/app?x=1'\nFRONTEND_URL=http://localhost:4190\nDB_HOST=127.0.0.1:8190\n"
                       + "LOGTO_REDIRECT_URI='https://api.bakery.test/sso/callback?prompt=login'\nOTHER=http://localhost:81900\nSECRET=hunter2\n")
        XCTAssertEqual(read("bakery/frontend/.env.local"), "NEXT_PUBLIC_API=https://api.bakery.test/api\nREVERB=wss://api.bakery.test/ws\nCORS_ORIGINS=http://localhost:4190,https://api.bakery.test\n")
        let copies = (try? FileManager.default.contentsOfDirectory(atPath: EnvSecrets.backups(of: dir + "/bakery/backend/.env"))) ?? []
        XCTAssertTrue(copies.contains { $0 != "path" }, "a copy of the old .env is kept")
        XCTAssertFalse(done.contains("hunter2") || done.contains("x=1"))
        // Nothing left to move; without the ports' 80/443 forwarding the address keeps Devtop's port.
        XCTAssertTrue(try DevtopTools.switchToDomain(applied, e, client: offline, forwarded: true).contains("Nothing was changed"))
        write("bakery/backend/.env.local", "APP_URL=http://localhost:8190\n")
        _ = try DevtopTools.switchToDomain(["project": "bakery", "port": 8190, "domain": "api.bakery.test", "apply": true], e, client: offline, forwarded: false)
        XCTAssertEqual(read("bakery/backend/.env.local"), "APP_URL=https://api.bakery.test:\(LocalDomainsSettings.load().httpsPort)\n")
    }

    func testSwitchToDomainFindsTheDomainFromDevtopsRoutes() throws {
        var e = monorepo()
        e.routes = { [DomainRoute(domain: "bakery.test", target: "http://127.0.0.1:4190", tls: .none, project: self.dir + "/bakery", part: "web")] }
        write("bakery/backend/.env", "FRONTEND_URL=http://localhost:4190/\n")
        let text = try DevtopTools.switchToDomain(["project": "bakery", "part": "web"], e, client: offline, forwarded: true)
        XCTAssertTrue(text.contains("port 4190 → http://bakery.test"), text)
        XCTAssertTrue(text.contains("backend: FRONTEND_URL (.env)"), text)
        XCTAssertThrowsError(try DevtopTools.switchToDomain(["project": "bakery", "port": 9999], e, client: offline, forwarded: true)) {
            XCTAssertTrue($0.localizedDescription.contains("no local domain"), $0.localizedDescription)
        }
        XCTAssertThrowsError(try DevtopTools.switchToDomain(["project": "bakery", "domain": "*.bakery.test", "port": 4190], e, client: offline, forwarded: true))
    }

    func testDomainTestReadsLikeTheCommandLine() {
        let t = DomainTest(domain: "bakery.test", target: "http://127.0.0.1:4190", checks: [.init("DNS", .ok, "bakery.test resolves to 127.77.0.1"),
                                                                                          .init("App", .failed, "Nothing answers on 4190", fix: "Start the app.")])
        let text = DevtopTools.domainTestText(t)
        XCTAssertTrue(text.hasPrefix("bakery.test: needs attention (goes to http://127.0.0.1:4190)"))
        XCTAssertTrue(text.contains("OK DNS:"))
        XCTAssertTrue(text.contains("FAILED App: Nothing answers on 4190\n  Fix: Start the app."))
    }

    // MARK: Mail

    func testConnectMailPointsTheLaravelPartAtDevtop() throws {
        let e = monorepo()
        write("bakery/backend/.env", "APP_NAME=Bakery\nMAIL_MAILER=log\nMAIL_HOST=127.0.0.1\nMAIL_PORT=2525\n")
        // Two parts, but only the Laravel one sends mail, so it is picked.
        let text = try DevtopTools.connectMail(["project": "bakery"], e)
        XCTAssertTrue(text.contains("bakery · backend sent its mail to the log"), text)
        XCTAssertTrue(text.contains("Mail now goes to Devtop's mail catcher"), text)
        let env = read("bakery/backend/.env")
        XCTAssertTrue(env.hasPrefix("APP_NAME=Bakery\nMAIL_MAILER=smtp\nMAIL_HOST=127.0.0.1\nMAIL_PORT=8135\n"), env)
        XCTAssertTrue(env.contains("MAIL_ENCRYPTION=null"))
        XCTAssertEqual(read("bakery/frontend/.env"), "")
        XCTAssertTrue(try DevtopTools.connectMail(["project": "bakery", "part": "api"], e).contains("already sends"))
    }

    func testConnectMailOnANodePartUsesTheNamesItHas() throws {
        let e = monorepo()
        write("bakery/frontend/.env", "MAIL_HOST=smtp.example.com\nMAIL_PORT=587\nSECRET=hunter2\n")
        let text = try DevtopTools.connectMail(["folder": dir + "/bakery/frontend/src"], e)
        XCTAssertTrue(text.contains("SMTP smtp.example.com:587"), text)
        XCTAssertTrue(text.contains("Mail now goes to Devtop's mail catcher"), text)
        XCTAssertFalse(text.contains("hunter2"))
        let env = read("bakery/frontend/.env")
        XCTAssertEqual(env, "MAIL_HOST=127.0.0.1\nMAIL_PORT=8135\nSECRET=hunter2\n")
        XCTAssertTrue(try DevtopTools.connectMail(["project": "bakery", "part": "web"], e).contains("already sends"))
    }

    func testConnectMailEditsTheFileThatHoldsTheSettings() throws {
        let e = monorepo()
        // A Next.js app reading MAIL_* from .env.local; .env only sets an unrelated key.
        write("bakery/frontend/.env.local", "MAIL_HOST=smtp.office365.com\nMAIL_PORT=587\nMAIL_SECURE=true\nMAIL_USER=a@b.mv\n")
        write("bakery/frontend/.env", "MAIL_PORT=25\nOTHER=1\n")
        let text = try DevtopTools.connectMail(["project": "bakery", "part": "web"], e)
        XCTAssertTrue(text.contains("Set MAIL_HOST, MAIL_PORT, MAIL_SECURE in .env.local"), text)
        XCTAssertEqual(read("bakery/frontend/.env.local"), "MAIL_HOST=127.0.0.1\nMAIL_PORT=8135\nMAIL_SECURE=false\nMAIL_USER=a@b.mv\n")
        XCTAssertEqual(read("bakery/frontend/.env"), "MAIL_PORT=25\nOTHER=1\n", "the file that loses is left alone")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/bakery/frontend/.env.development"))
        XCTAssertFalse(read("bakery/frontend/.env.local").contains("SMTP_"))
    }

    func testConnectMailSplitsKeysByTheFileThatWins() {
        write("shop/.env", "SMTP_HOST=mail.example.com\nSMTP_PORT=465\n")
        write("shop/.env.development.local", "SMTP_HOST=dev-mail.example.com\n")
        let p = MailEnv.plan(dir + "/shop", port: 8135)
        XCTAssertEqual(p.writes.map { "\($0.file) \($0.key)=\($0.value)" }, [".env.development.local SMTP_HOST=127.0.0.1", ".env SMTP_PORT=8135"])
    }

    func testConnectMailRewritesAnSMTPURL() throws {
        XCTAssertEqual(MailEnv.catcherURL("smtps://me:p%40ss@smtp.example.com:465?verify_peer=0", port: 8135), "smtp://me:p%40ss@127.0.0.1:8135?verify_peer=0")
        XCTAssertEqual(MailEnv.catcherURL("smtp://smtp.example.com", port: 8135), "smtp://127.0.0.1:8135")
        XCTAssertNil(MailEnv.catcherURL("ses+api://KEY:SECRET@default", port: 8135))
        write("shop/.env", "MAILER_DSN=smtp://u:pw@smtp.example.com:587\n")
        XCTAssertEqual(MailEnv.plan(dir + "/shop", port: 8135).writes.map(\.value), ["smtp://u:pw@127.0.0.1:8135"])
        // An API transport is reported, not changed, unless asked.
        write("shop/.env", "MAILER_DSN=ses+api://KEY:SECRET@default\n")
        let p = MailEnv.plan(dir + "/shop", port: 8135)
        XCTAssertTrue(p.writes.isEmpty)
        XCTAssertEqual(p.transport?.key, "MAILER_DSN")
        XCTAssertEqual(p.transport?.value, "ses+api")
        XCTAssertEqual(MailEnv.plan(dir + "/shop", port: 8135, switchTransport: true).writes.map(\.value), ["smtp://127.0.0.1:8135"])
    }

    func testConnectMailLearnsTheNamesFromTheCode() throws {
        let e = monorepo()
        write("bakery/frontend/.env.local", "NEXTAUTH_URL=http://localhost:4190\n")
        write("bakery/frontend/src/lib/mail.ts", "createTransport({ host: process.env.APP_SMTP_HOST, port: Number(process.env['APP_SMTP_PORT']), secure: process.env.APP_SMTP_SECURE === 'true' })\n")
        write("bakery/frontend/node_modules/x/index.js", "process.env.VENDOR_MAIL_HOST\n")
        let text = try DevtopTools.connectMail(["project": "bakery", "part": "web"], e)
        XCTAssertTrue(text.contains("the names its code reads (src/lib/mail.ts)"), text)
        XCTAssertEqual(read("bakery/frontend/.env.local"), "NEXTAUTH_URL=http://localhost:4190\n\nAPP_SMTP_HOST=127.0.0.1\nAPP_SMTP_PORT=8135\nAPP_SMTP_SECURE=false\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/bakery/frontend/.env"))
    }

    func testConnectMailWritesNothingWhenItCantTell() throws {
        let e = monorepo()
        write("bakery/frontend/.env.local", "NEXTAUTH_SECRET=hunter2\n")
        let text = try DevtopTools.connectMail(["project": "bakery", "part": "web"], e)
        XCTAssertTrue(text.contains("nothing was written"), text)
        XCTAssertTrue(text.contains("Env files: .env.local"), text)
        XCTAssertFalse(text.contains("hunter2"))
        XCTAssertEqual(read("bakery/frontend/.env.local"), "NEXTAUTH_SECRET=hunter2\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/bakery/frontend/.env"))
        // The caller decides.
        let given = try DevtopTools.connectMail(["project": "bakery", "part": "web", "file": ".env.local", "keys": ["host": "OUT_HOST", "port": "OUT_PORT"]], e)
        XCTAssertTrue(given.contains("the names you gave"), given)
        XCTAssertEqual(read("bakery/frontend/.env.local"), "NEXTAUTH_SECRET=hunter2\n\nOUT_HOST=127.0.0.1\nOUT_PORT=8135\n")
        XCTAssertThrowsError(try DevtopTools.connectMail(["project": "bakery", "part": "web", "file": "../.env"], e))
    }

    func testConnectMailReportsATransportThatIsntSMTP() throws {
        let e = monorepo()
        write("bakery/frontend/.env.local", "MAIL_TRANSPORT=graph\nMAIL_HOST=smtp.example.com\nMAIL_PORT=587\n")
        let text = try DevtopTools.connectMail(["project": "bakery", "part": "web"], e)
        XCTAssertTrue(text.contains("MAIL_TRANSPORT (in .env.local) says mail goes through graph"), text)
        XCTAssertTrue(text.contains("switch_transport"), text)
        XCTAssertTrue(read("bakery/frontend/.env.local").hasPrefix("MAIL_TRANSPORT=graph\nMAIL_HOST=127.0.0.1\nMAIL_PORT=8135\n"), read("bakery/frontend/.env.local"))
        let again = try DevtopTools.connectMail(["project": "bakery", "part": "web"], e)
        XCTAssertTrue(again.contains("already point at Devtop") && again.contains("graph"), again)
        let switched = try DevtopTools.connectMail(["project": "bakery", "part": "web", "switch_transport": true], e)
        XCTAssertTrue(switched.contains("Mail now goes to Devtop"), switched)
        XCTAssertTrue(read("bakery/frontend/.env.local").hasPrefix("MAIL_TRANSPORT=smtp\n"))
    }

    func testConnectMailAsksWhichPartWhenItCantTell() {
        let e = monorepo()
        try? FileManager.default.removeItem(atPath: dir + "/bakery/backend/artisan")
        XCTAssertThrowsError(try DevtopTools.connectMail(["project": "bakery"], e)) { XCTAssertTrue($0.localizedDescription.contains("Say which one")) }
    }

    func testMailLines() {
        XCTAssertEqual(DevtopTools.mailLines(laravel: true).first, "MAIL_MAILER=smtp")
        XCTAssertEqual(DevtopTools.mailLines(laravel: false), ["SMTP_HOST=127.0.0.1", "SMTP_PORT=8135", "SMTP_SECURE=false"])
        XCTAssertTrue(DevtopTools.mailLines(laravel: false, existing: "EMAIL_HOST=x\n").contains("EMAIL_PORT=8135"))
    }

    // MARK: .env

    func testCheckEnvNamesKeysButNeverValues() throws {
        let e = monorepo()
        write("bakery/backend/.env.example", "APP_KEY=\nDB_PASSWORD=\nSTRIPE_KEY=your-stripe-key\nMAIL_FROM=hello@example.com\nQUEUE=sync\n")
        write("bakery/backend/.env", "APP_KEY=base64:topsecretvalue\nDB_PASSWORD=\nSTRIPE_KEY=your-stripe-key\nMAIL_FROM=\n")
        write("bakery/frontend/.env.example", "NEXT_PUBLIC_API_URL=http://127.0.0.1:8190\n")
        let text = try DevtopTools.checkEnv(["project": "bakery"], e, installed: { _, _ in nil })
        XCTAssertTrue(text.contains("Missing from .env (.env.example has them): QUEUE"), text)
        XCTAssertTrue(text.contains("Empty, though the example gives a value: MAIL_FROM"), text)
        XCTAssertTrue(text.contains("Still the example's placeholder: STRIPE_KEY"), text)
        XCTAssertTrue(text.contains("Empty here and in the example (often fine): DB_PASSWORD"), text)
        XCTAssertTrue(text.contains("bakery · frontend:\n  No .env yet. fill_env_from_example creates it from .env.example."), text)
        for secret in ["topsecretvalue", "your-stripe-key", "hello@example.com", "8190"] { XCTAssertFalse(text.contains(secret), secret) }
    }

    func testCheckEnvReportsRuntimeVersionsThatDontMatch() throws {
        let e = monorepo()
        write("bakery/frontend/.nvmrc", "22\n")
        let text = try DevtopTools.checkEnv(["project": "bakery", "part": "web"], e, installed: { tool, _ in tool == "node" ? "20.11.0" : nil })
        XCTAssertTrue(text.contains("node 20.11.0 is installed, but .nvmrc asks for 22."), text)
        XCTAssertFalse(text.contains("backend"))
    }

    func testFillEnvCreatesOrAddsWithoutChangingWhatIsThere() throws {
        let e = monorepo()
        write("bakery/backend/.env.example", "APP_KEY=\nQUEUE=sync\nCACHE=file\n")
        write("bakery/backend/.env", "APP_KEY=base64:mine\nCACHE=redis\n")
        write("bakery/frontend/.env.example", "NEXT_PUBLIC_API_URL=http://127.0.0.1:8190\n")
        let text = try DevtopTools.fillEnv(["project": "bakery"], e)
        XCTAssertTrue(text.contains("bakery · backend: added QUEUE from .env.example"), text)
        XCTAssertTrue(text.contains("bakery · frontend: created .env from .env.example with 1 settings"), text)
        XCTAssertEqual(read("bakery/backend/.env"), "APP_KEY=base64:mine\nCACHE=redis\n\nQUEUE=sync\n")
        XCTAssertEqual(read("bakery/frontend/.env"), "NEXT_PUBLIC_API_URL=http://127.0.0.1:8190\n")
        XCTAssertTrue(try DevtopTools.fillEnv(["project": "bakery", "part": "backend"], e).contains("already has every setting"))
    }

    func testToolsAreListedAndMarkChanges() {
        let tools = Dictionary(uniqueKeysWithValues: DevtopTools.setupTools(DevtopTools.Env()).map { ($0.name, $0) })
        XCTAssertEqual(Set(tools.keys), ["add_domain", "remove_domain", "test_domain", "switch_to_domain", "connect_mail", "check_env", "fill_env_from_example"])
        XCTAssertEqual(Set(tools.values.filter(\.changes).map(\.name)), ["add_domain", "remove_domain", "switch_to_domain", "connect_mail", "fill_env_from_example"])
    }

    func testDatabaseURLUnderOtherKeys() {
        let a = ProjectDB.parse("DB_URL=postgresql://baker:pw@127.0.0.1:5433/bakery\n", project: "bakery")
        XCTAssertEqual(a.first?.engine, "postgresql"); XCTAssertEqual(a.first?.port, 5433); XCTAssertEqual(a.first?.database, "bakery")
        let b = ProjectDB.parse("ORCHARD_STORE=mysql://root@localhost/orchard\n", project: "orchard")
        XCTAssertEqual(b.first?.engine, "mysql"); XCTAssertEqual(b.first?.port, 3306)
        let c = ProjectDB.parse("PGHOST=127.0.0.1\nPGPORT=5440\nPGDATABASE=mill\n", project: "mill")
        XCTAssertEqual(c.first?.port, 5440); XCTAssertEqual(c.first?.database, "mill")
        // DATABASE_URL still wins over other URLs.
        let d = ProjectDB.parse("PRIMARY_DB_URL=mysql://x@127.0.0.1:3307/one\nDATABASE_URL=postgres://x@127.0.0.1/two\n", project: "p")
        XCTAssertEqual(d.first?.database, "two")
        XCTAssertTrue(ProjectDB.parse("APP_URL=http://localhost:4000\n", project: "p").isEmpty)
    }

    func testRedirectToLocalhost() {
        XCTAssertEqual(DomainTest.loopbackRedirect("http://localhost:3001/unknown-session"), "localhost:3001")
        XCTAssertEqual(DomainTest.loopbackRedirect("http://127.0.0.1:8000/login"), "127.0.0.1:8000")
        XCTAssertNil(DomainTest.loopbackRedirect("https://bakery.test/login"))
        XCTAssertNil(DomainTest.loopbackRedirect(""))
        let t = DomainTest(domain: "bakery.test", target: nil, checks: [.init("Redirect", .failed, "bakery.test/ sends the browser to localhost:4000, so whoever opens the domain ends up on localhost.")])
        XCTAssertEqual(t.redirectPort, 4000)
        XCTAssertFalse(t.ok)
    }
}
