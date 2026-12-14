import Darwin
import XCTest
@testable import Engine

/// connect_mail for apps that send through an HTTP API, read_mail's filters, wait_for_mail, and smoke checks
/// against a small HTTP server started (and stopped) here. Everything lives in a temporary folder.
final class MailAndSmokeTests: XCTestCase {
    var dir = ""
    var oldStacks = ""

    override func setUpWithError() throws {
        dir = NSTemporaryDirectory() + "mail-smoke-\(UUID().uuidString.prefix(8))"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        dir = URL(fileURLWithPath: dir).resolvingSymlinksInPath().path
        oldStacks = StackFile.path; StackFile.path = dir + "/data/stacks.json"
    }
    override func tearDown() { StackFile.path = oldStacks; try? FileManager.default.removeItem(atPath: dir) }

    func write(_ path: String, _ text: String) {
        let p = dir + "/" + path
        try? FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: p, contents: Data(text.utf8))
    }
    func read(_ path: String) -> String { (try? String(contentsOfFile: dir + "/" + path, encoding: .utf8)) ?? "" }

    func app(_ name: String = "kiln") -> DevtopTools.Env {
        let st = Stack(root: dir + "/" + name, parts: [StackPart(name: "web", command: "npm run dev", port: 4391)])
        var e = DevtopTools.Env()
        e.stacks = { [st] }; e.routes = { [] }; e.running = { [] }; e.procs = { [] }
        return e
    }

    // MARK: connect_mail and HTTP APIs

    func testAnAppThatOnlySendsThroughAnAPIIsToldSo() throws {
        let e = app()
        write("kiln/package.json", #"{"dependencies":{"next":"16.0.0","resend":"^4.0.0"}}"#)
        write("kiln/.env.local", "RESEND_API_KEY=re_supersecret123\nNEXTAUTH_SECRET=hunter2\n")
        let text = try DevtopTools.connectMail(["project": "kiln"], e)
        XCTAssertTrue(text.contains("sends its mail through Resend's API"), text)
        XCTAssertTrue(text.contains("RESEND_API_KEY (.env.local)") && text.contains("package resend"), text)
        XCTAssertTrue(text.contains("can't receive it") && text.contains("delivered@resend.dev"), text)
        XCTAssertFalse(text.contains("re_supersecret123") || text.contains("hunter2"), text)
        XCTAssertEqual(read("kiln/.env.local"), "RESEND_API_KEY=re_supersecret123\nNEXTAUTH_SECRET=hunter2\n", "nothing is written")
    }

    func testProvidersAreFoundFromPackagesAlone() {
        write("kiln/composer.json", #"{"require":{"php":"^8.3","wildbit/postmark-php":"^6.0"}}"#)
        let r = MailAPI.detect(dir + "/kiln", files: [])
        XCTAssertEqual(r.found.map(\.provider.name), ["Postmark"])
        XCTAssertTrue(r.apiOnly)
        write("kiln/package.json", #"{"dependencies":{"@microsoft/microsoft-graph-client":"3"},"devDependencies":{"nodemailer":"6"}}"#)
        let both = MailAPI.detect(dir + "/kiln", files: [])
        XCTAssertEqual(Set(both.found.map(\.provider.name)), ["Postmark", "Microsoft Graph"])
        XCTAssertEqual(both.smtpPackages, ["nodemailer"])
        XCTAssertFalse(both.apiOnly)
        // GRAPHQL_URL isn't Microsoft Graph; SESSION_DRIVER isn't SES.
        XCTAssertTrue(MailAPI.detect(dir + "/none", files: [MailEnv.File(name: ".env", values: [:], keys: ["GRAPHQL_URL", "SESSION_DRIVER"])]).found.isEmpty)
        XCTAssertEqual(MailAPI.provider(forValue: "ses+api://KEY:SECRET@default")?.name, "Amazon SES")
        XCTAssertNil(MailAPI.shown("re_abcdefghijklmnopqrstuvwxyz0123456789abcdef"))
    }

    func testAnAPIAppWithNodemailerIsAskedForItsSMTPNames() throws {
        let e = app()
        write("kiln/package.json", #"{"dependencies":{"@sendgrid/mail":"8","nodemailer":"6"}}"#)
        write("kiln/.env", "SENDGRID_API_KEY=SG.secret\n")
        let text = try DevtopTools.connectMail(["project": "kiln"], e)
        XCTAssertTrue(text.contains("SendGrid's API") && text.contains("nodemailer, which can send over SMTP"), text)
        XCTAssertTrue(text.contains("`keys`"), text)
        XCTAssertFalse(text.contains("SG.secret"))
    }

    func testATransportSwitchWithoutSMTPNamesSaysWhichKeyToSwitch() throws {
        let e = app()
        write("kiln/.env.local", "MAIL_TRANSPORT=graph\nMS_GRAPH_CLIENT_SECRET=topsecret\n")
        let text = try DevtopTools.connectMail(["project": "kiln"], e)
        XCTAssertTrue(text.contains("MAIL_TRANSPORT (in .env.local) says mail goes through graph (Microsoft Graph's API)"), text)
        XCTAssertTrue(text.contains("MAIL_TRANSPORT is the setting to switch") && text.contains("switch_transport: true"), text)
        XCTAssertFalse(text.contains("topsecret"))
        // Asked to switch, but still without host and port names: nothing half-done is written.
        XCTAssertTrue(try DevtopTools.connectMail(["project": "kiln", "switch_transport": true], e).contains("Nothing was written"))
        XCTAssertEqual(read("kiln/.env.local"), "MAIL_TRANSPORT=graph\nMS_GRAPH_CLIENT_SECRET=topsecret\n")
        // With the names, it switches and points them here.
        let done = try DevtopTools.connectMail(["project": "kiln", "switch_transport": true, "keys": ["host": "SMTP_HOST", "port": "SMTP_PORT", "transport": "MAIL_TRANSPORT"]], e)
        XCTAssertTrue(done.contains("Mail now goes to Devtop"), done)
        let env = read("kiln/.env.local")
        XCTAssertTrue(env.contains("MAIL_TRANSPORT=smtp") && env.contains("SMTP_HOST=127.0.0.1") && env.contains("SMTP_PORT=8135"), env)
    }

    func testADSNThatPicksAnAPICanBeSwitched() throws {
        let e = app()
        write("kiln/.env", "MAILER_DSN=resend+api://re_secretkey@default\n")
        let text = try DevtopTools.connectMail(["project": "kiln"], e)
        XCTAssertTrue(text.contains("MAILER_DSN (in .env) says mail goes through resend+api (Resend's API)"), text)
        XCTAssertTrue(text.contains("switch_transport"), text)
        XCTAssertFalse(text.contains("re_secretkey"))
        _ = try DevtopTools.connectMail(["project": "kiln", "switch_transport": true], e)
        XCTAssertEqual(read("kiln/.env"), "MAILER_DSN=smtp://127.0.0.1:8135\n")
    }

    func testLaravelSaysWhichAPIItSwitchedFrom() throws {
        let e = app()
        write("kiln/artisan", "")
        write("kiln/.env", "APP_NAME=Kiln\nMAIL_MAILER=postmark\nPOSTMARK_TOKEN=secret-token\n")
        let text = try DevtopTools.connectMail(["project": "kiln"], e)
        XCTAssertTrue(text.contains("MAIL_MAILER picked Postmark's API before") && text.contains("Set it back to postmark"), text)
        XCTAssertFalse(text.contains("secret-token"))
        XCTAssertTrue(read("kiln/.env").contains("MAIL_MAILER=smtp"))
    }

    // MARK: read_mail and wait_for_mail

    func mail(_ ms: Int64, to: String, from: String = "Kiln <hello@kiln.test>", subject: String, body: String) {
        write("mail/\(ms)-abc123.eml", "From: \(from)\r\nTo: \(to)\r\nSubject: \(subject)\r\nContent-Type: text/plain\r\n\r\n\(body)\r\n")
    }

    func testReadMailFiltersBySubjectAndSender() {
        var e = app(); e.mail = dir + "/mail"
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        mail(now - 2000, to: "ana@example.com", subject: "Welcome to Kiln", body: "Hi Ana")
        mail(now - 1000, to: "ana@example.com", from: "Security <sec@kiln.test>", subject: "Your sign-in code", body: "Your verification code is:\n  482913\nIt expires soon. Visit https://kiln.test/help")
        let codeMail = DevtopTools.readMail(["subject": "SIGN-IN"], e)
        XCTAssertTrue(codeMail.contains("Subject: Your sign-in code") && !codeMail.contains("Welcome"), codeMail)
        XCTAssertTrue(codeMail.contains("Code: 482913"), codeMail)
        XCTAssertTrue(codeMail.contains("cursor: mail-\(now - 1000)"), codeMail)
        let welcome = DevtopTools.readMail(["from": "hello@kiln"], e)
        XCTAssertTrue(welcome.contains("Welcome to Kiln") && !welcome.contains("sign-in code"), welcome)
        XCTAssertTrue(DevtopTools.readMail(["to": "ana", "subject": "invoice"], e).hasPrefix("No mail to ana with “invoice” in the subject"))
        XCTAssertNil(DevtopTools.verificationCode("See https://kiln.test/verify/123456 for the code"))
    }

    func testWaitForMailReturnsWhenAMatchArrives() throws {
        var e = app(); e.mail = dir + "/mail"
        let start = Int64(Date().timeIntervalSince1970 * 1000)
        mail(start - 5000, to: "bob@example.com", subject: "Reset your password", body: "old one")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) {
            self.mail(start + 1, to: "carol@example.com", subject: "Reset your password", body: "not for bob")
            self.mail(start + 2, to: "bob@example.com", subject: "Reset your password", body: "Reset: https://kiln.test/reset?token=t1")
        }
        let t0 = Date()
        let text = try DevtopTools.waitForMail(["to": "bob", "subject": "reset", "timeout_seconds": 10], e, MCPCall(), poll: 0.05)
        XCTAssertLessThan(Date().timeIntervalSince(t0), 5)
        XCTAssertTrue(text.contains("https://kiln.test/reset?token=t1"), text)
        XCTAssertFalse(text.contains("old one") || text.contains("not for bob"), text)
        XCTAssertTrue(text.contains("cursor: mail-\(start + 2)"), text)
        // A cursor from before catches mail that arrived before the call.
        let again = try DevtopTools.waitForMail(["to": "carol", "since": "mail-\(start - 5000)", "timeout_seconds": 1], e, MCPCall(), poll: 0.05)
        XCTAssertTrue(again.contains("not for bob"), again)
        // Nothing new: it says so when the time is up.
        let none = try DevtopTools.waitForMail(["to": "dave", "timeout_seconds": 0.3], e, MCPCall(), poll: 0.05)
        XCTAssertTrue(none.hasPrefix("No new mail to dave in 0.3 seconds."), none)
    }

    func testWaitForMailCanBeCancelled() {
        var e = app(); e.mail = dir + "/mail"
        let call = MCPCall()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { call.cancel() }
        let t0 = Date()
        XCTAssertThrowsError(try DevtopTools.waitForMail(["timeout_seconds": 60], e, call)) { XCTAssertEqual($0.localizedDescription, "Cancelled.") }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 5)
    }

    // MARK: Smoke checks

    func testExpectations() {
        XCTAssertEqual(Smoke.Expect.parse("200"), .status(200))
        XCTAssertEqual(Smoke.Expect.parse("3XX"), .statusClass(3))
        XCTAssertEqual(Smoke.Expect.parse("redirect to /login"), .redirect("/login"))
        XCTAssertNil(Smoke.Expect.parse("ok"))
        let c = SmokeCheck(url: "https://a.test/admin", expect: "redirect to /login")
        XCTAssertTrue(Smoke.passes(c, .init(status: 302, location: "https://a.test/login?next=%2Fadmin")))
        XCTAssertFalse(Smoke.passes(c, .init(status: 302, location: "https://a.test/home")))
        XCTAssertFalse(Smoke.passes(c, .init(status: 200)))
        XCTAssertTrue(Smoke.passes(SmokeCheck(url: "x", expect: "redirect to sso.a.test/auth"), .init(status: 303, location: "https://sso.a.test/auth?state=s")))
        XCTAssertEqual(Smoke.shortLocation("https://sso.a.test/auth?code=secret"), "sso.a.test/auth")
        XCTAssertNotNil(Smoke.problem(SmokeCheck(url: "/up", expect: "200")))
        // An HTTPS address on a local domain trusts Devtop's authority; anything else uses the system's.
        let ca = dir + "/ca.pem"; write("ca.pem", "x")
        let route = DomainRoute(domain: "*.kiln.test", target: "http://127.0.0.1:4391", tls: .local)
        XCTAssertEqual(Smoke.ca(for: "https://app.kiln.test/", routes: [route], caPath: ca), ca)
        XCTAssertNil(Smoke.ca(for: "http://app.kiln.test/", routes: [route], caPath: ca))
        XCTAssertNil(Smoke.ca(for: "https://example.com/", routes: [route], caPath: ca))
        // Written by hand with a number, it still reads.
        let decoded = try? JSONDecoder().decode(SmokeCheck.self, from: Data(#"{"url":"http://a.test/","expect":204}"#.utf8))
        XCTAssertEqual(decoded?.expect, "204")
    }

    func testSmokeChecksRunAgainstARealServer() throws {
        let server = try TestHTTPServer()
        defer { server.stop() }
        let base = "http://127.0.0.1:\(server.port)"
        let root = dir + "/kiln"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        StackFile.save([Stack(root: root, parts: [StackPart(name: "web", command: "npm run dev", port: server.port)])])
        var e = DevtopTools.Env()
        e.stacks = { StackFile.load() }; e.routes = { [] }; e.running = { [] }; e.procs = { [] }
        e.connects = { Health.connects($0, timeout: 0.5) }

        XCTAssertTrue(try DevtopTools.smokeProject(["project": "kiln"], e).contains("no smoke checks yet"))
        XCTAssertThrowsError(try DevtopTools.setSmoke(["project": "kiln", "checks": [["url": base + "/", "expect": "fine"]]], e)) {
            XCTAssertTrue($0.localizedDescription.contains("Nothing was saved"))
        }
        let saved = try DevtopTools.setSmoke(["project": "kiln", "checks": [
            ["url": base + "/", "expect": "2xx"],
            ["url": base + "/admin", "expect": "redirect to /login"],
            ["url": base + "/admin", "expect": 200],
            ["url": base + "/missing", "expect": "404"],
        ]], e)
        XCTAssertTrue(saved.contains("Saved 4 smoke checks"), saved)
        XCTAssertEqual(StackFile.load().first?.smoke?.count, 4)

        let text = try DevtopTools.smokeProject(["project": "kiln"], e)
        XCTAssertTrue(text.hasPrefix("kiln: 1 of 4 smoke checks fail."), text)
        XCTAssertTrue(text.contains("✓ \(base)/ → 200"), text)
        XCTAssertTrue(text.contains("✓ \(base)/admin → 302 to 127.0.0.1:\(server.port)/login"), text)
        XCTAssertTrue(text.contains("✗ \(base)/admin → 302 to 127.0.0.1:\(server.port)/login (expected 200)"), text)
        XCTAssertTrue(text.contains("✓ \(base)/missing → 404"), text)
        XCTAssertFalse(text.contains("token=secret"), "a redirect's query isn't shown")
        XCTAssertFalse(server.paths.contains("/login"), "redirects aren't followed")

        // project_health runs them while the project is running.
        let health = try DevtopTools.projectHealth(["project": "kiln"], e)
        XCTAssertTrue(health.contains("✗ Smoke \(base)/admin: 302 to 127.0.0.1:\(server.port)/login (expected 200)"), health)
        XCTAssertTrue(health.contains("✓ Smoke \(base)/: 200"), health)

        // An empty list removes them.
        XCTAssertTrue(try DevtopTools.setSmoke(["project": "kiln", "checks": []], e).contains("Removed"))
        XCTAssertNil(StackFile.load().first?.smoke)
    }

    func testSmokeIsSkippedInHealthWhileStopped() throws {
        let port = TestHTTPServer.closedPort()
        var st = Stack(root: dir + "/kiln", parts: [StackPart(name: "web", command: "npm run dev", port: port)])
        st.smoke = [SmokeCheck(url: "http://127.0.0.1:\(port)/", expect: "200")]
        var e = DevtopTools.Env()
        e.stacks = { [st] }; e.running = { [] }; e.connects = { _ in false }; e.routes = { [] }
        XCTAssertTrue(DevtopTools.smokeHealthChecks(st, e).isEmpty)
        let text = try DevtopTools.smokeProject(["project": "kiln"], e)
        XCTAssertTrue(text.contains("✗ http://127.0.0.1:\(port)/ → no answer") && text.contains("doesn't look like it's running"), text)
    }
}

/// A tiny HTTP server on a free port on 127.0.0.1: / answers 200, /admin redirects to /login, anything else is 404.
final class TestHTTPServer: @unchecked Sendable {
    let fd: Int32
    let port: UInt16
    private let lock = NSLock()
    private var seen: [String] = []
    private let done = DispatchSemaphore(value: 0)
    var paths: [String] { lock.lock(); defer { lock.unlock() }; return seen }

    init() throws {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = 0; a.sin_addr.s_addr = inet_addr("127.0.0.1")
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard bound == 0, Darwin.listen(s, 16) == 0 else { close(s); throw NSError(domain: "TestHTTPServer", code: 1) }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(s, $0, &len) } }
        fd = s
        port = UInt16(bigEndian: a.sin_port)
        let t = Thread { [self] in serve() }
        t.start()
    }

    private func serve() {
        defer { done.signal() }
        while true {
            let c = accept(fd, nil, nil)
            if c < 0 { return }
            DispatchQueue.global().async { [self] in answer(c) }
        }
    }

    private func answer(_ c: Int32) {
        defer { close(c) }
        var buf = [UInt8](repeating: 0, count: 8192), got = Data()
        while String(decoding: got, as: UTF8.self).range(of: "\r\n\r\n") == nil {
            let n = recv(c, &buf, buf.count, 0)
            if n <= 0 { break }
            got.append(buf, count: n)
        }
        let line = String(decoding: got, as: UTF8.self).split(separator: "\r\n").first ?? ""
        let path = line.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        lock.lock(); seen.append(path); lock.unlock()
        let reply: String
        switch path {
        case "/": reply = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok"
        case "/admin": reply = "HTTP/1.1 302 Found\r\nLocation: /login?token=secret\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        default: reply = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        }
        _ = reply.withCString { send(c, $0, strlen($0), 0) }
    }

    func stop() {
        shutdown(fd, SHUT_RDWR)
        close(fd)
        _ = done.wait(timeout: .now() + 2)
    }

    /// A port nothing listens on: bound, then closed.
    static func closedPort() -> UInt16 {
        guard let s = try? TestHTTPServer() else { return 1 }
        let p = s.port; s.stop(); return p
    }
}
