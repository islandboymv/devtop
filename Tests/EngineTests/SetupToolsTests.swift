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
                     { try DevtopTools.testDomain(["domain": "bakery.test"], client: self.offline) }] {
            XCTAssertThrowsError(try work()) { XCTAssertTrue($0.localizedDescription.contains("Devtop › Domains"), $0.localizedDescription) }
        }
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
        XCTAssertFalse(text.contains("hunter2"))
        let env = read("bakery/frontend/.env")
        XCTAssertTrue(env.contains("MAIL_HOST=127.0.0.1\nMAIL_PORT=8135\n"), env)
        XCTAssertTrue(env.contains("SMTP_HOST=127.0.0.1\nSMTP_PORT=8135\nSMTP_SECURE=false"), env)
        XCTAssertTrue(env.contains("SECRET=hunter2"))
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
        XCTAssertEqual(Set(tools.keys), ["add_domain", "remove_domain", "test_domain", "connect_mail", "check_env", "fill_env_from_example"])
        XCTAssertEqual(Set(tools.values.filter(\.changes).map(\.name)), ["add_domain", "remove_domain", "connect_mail", "fill_env_from_example"])
    }
}
