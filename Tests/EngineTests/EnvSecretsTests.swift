import XCTest
@testable import Engine

final class EnvSecretsTests: XCTestCase {
    var dir = ""
    override func setUpWithError() throws {
        dir = NSTemporaryDirectory() + "secrets-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: dir) }
    func put(_ name: String, _ text: String) throws {
        try FileManager.default.createDirectory(atPath: ((dir + "/" + name) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: dir + "/" + name, atomically: true, encoding: .utf8)
    }
    func read(_ name: String) -> String { (try? String(contentsOfFile: dir + "/" + name, encoding: .utf8)) ?? "" }
    func perms(_ name: String) -> Int { ((try? FileManager.default.attributesOfItem(atPath: dir + "/" + name))?[.posixPermissions] as? NSNumber)?.intValue ?? -1 }

    // MARK: References

    func testReferenceParsing() {
        XCTAssertTrue(EnvSecrets.isReference("op://Dev/Shop Stripe/secret key"))
        XCTAssertTrue(EnvSecrets.isReference("op://Dev/Stripe/secret"))
        XCTAssertTrue(EnvSecrets.isReference("op://Dev/Stripe/api/secret"))
        XCTAssertTrue(EnvSecrets.isReference("op://Dev/Login/one-time password?attribute=otp"))
        XCTAssertFalse(EnvSecrets.isReference("op://Dev/Stripe/secret\nX=1"))
        XCTAssertTrue(EnvSecrets.isReference("op://Dev/Login/otp?attribute=otp"))
        XCTAssertFalse(EnvSecrets.isReference("op://Dev/Stripe"))
        XCTAssertFalse(EnvSecrets.isReference("op://Dev//secret"))
        XCTAssertFalse(EnvSecrets.isReference("https://example.test"))
        XCTAssertFalse(EnvSecrets.isReference(""))
    }

    func testReferencesFromEveryPlaceAndWhatIsUnfilled() throws {
        try put(".env.example", "APP_NAME=shop\nSTRIPE_SECRET=op://Dev/Stripe/secret\nMAIL_PASSWORD=\"op://Dev/Mail/password\"\nSENTRY_DSN=op://Dev/Sentry/dsn\n")
        try put(".env.devtop", "# references only\nSENTRY_DSN=op://Team/Sentry/dsn\n")
        try put(".devtop.yaml", "name: shop\nsecrets:\n  PUSHER_KEY: op://Dev/Pusher/key\n")
        try put(".env", "APP_NAME=shop\nSTRIPE_SECRET=op://Dev/Stripe/secret\nMAIL_PASSWORD=already-set\n")
        let refs = EnvSecrets.references(dir)
        XCTAssertEqual(refs.map(\.key), ["SENTRY_DSN", "PUSHER_KEY", "STRIPE_SECRET", "MAIL_PASSWORD"])
        XCTAssertEqual(refs[0].ref, "op://Team/Sentry/dsn", ".env.devtop wins over the example")
        XCTAssertEqual(refs[0].source, ".env.devtop")
        XCTAssertEqual(refs[3].ref, "op://Dev/Mail/password", "quotes are removed")
        // STRIPE_SECRET still holds the reference copied from the example, so it counts as unfilled.
        XCTAssertEqual(EnvSecrets.unfilled(dir).map(\.key), ["SENTRY_DSN", "PUSHER_KEY", "STRIPE_SECRET"])
    }

    func testHealthOffersTheFill() throws {
        try put(".env.example", "STRIPE_SECRET=op://Dev/Stripe/secret\n")
        try put(".env", "STRIPE_SECRET=\n")
        let c = ProjectHealth.files(dir, env: EnvCheck.check(dir)).first { $0.id == "secrets" }
        XCTAssertEqual(c?.fix, .fillSecrets(keys: ["STRIPE_SECRET"]))
        try put(EnvSecrets.teamFile, "x")
        try put(".env", "")
        try put(".env.example", "STRIPE_SECRET=\nMAIL_HOST=\n")
        let t = ProjectHealth.files(dir, env: EnvCheck.check(dir)).first { $0.id == "secrets-file" }
        XCTAssertEqual(t?.fix, .importSecrets(file: EnvSecrets.teamFile))
    }

    // MARK: 1Password

    func testLocatesOp() {
        XCTAssertEqual(EnvSecrets.OnePassword.locate(environment: ["PATH": "/usr/bin:/opt/tools/bin"]) { $0 == "/opt/tools/bin/op" }, "/opt/tools/bin/op")
        XCTAssertEqual(EnvSecrets.OnePassword.locate(environment: ["PATH": "/opt/tools/bin"]) { $0 == "/opt/tools/bin/op" || $0 == "/opt/homebrew/bin/op" }, "/opt/homebrew/bin/op")
        XCTAssertNil(EnvSecrets.OnePassword.locate(environment: [:]) { _ in false })
    }

    func testFillWritesOnlyWhatOpRead() throws {
        try put(".env", "# shop\nAPP_NAME=shop\nSTRIPE_SECRET=op://Dev/Stripe/secret\n")
        chmod(dir + "/.env", 0o640)
        let refs = [EnvSecrets.Reference(key: "STRIPE_SECRET", ref: "op://Dev/Stripe/secret", source: ".env.example"),
                    EnvSecrets.Reference(key: "MAIL_PASSWORD", ref: "op://Dev/Mail/password", source: ".env.example"),
                    EnvSecrets.Reference(key: "GONE", ref: "op://Dev/Gone/x", source: ".env.example")]
        let calls = Calls()
        let r = try EnvSecrets.fill(dir, references: refs, op: "/fake/op") { tool, args in
            calls.add(tool + " " + args.joined(separator: " "))
            switch args.last! {
            case "op://Dev/Stripe/secret": return (0, "sk_test_made_up_1234", "")
            case "op://Dev/Mail/password": return (0, "pa$$ word#1", "")
            default: return (1, "", "[ERROR] 2026/12/01 10:00:00 \"Gone\" isn't an item in the \"Dev\" vault.\n")
            }
        }
        XCTAssertEqual(calls.list.first, "/fake/op read --no-newline op://Dev/Stripe/secret")
        XCTAssertEqual(r.filled, ["STRIPE_SECRET", "MAIL_PASSWORD"])
        XCTAssertEqual(r.failed, [.init(key: "GONE", reason: "\"Gone\" isn't an item in the \"Dev\" vault.")])
        XCTAssertEqual(read(".env"), "# shop\nAPP_NAME=shop\nSTRIPE_SECRET=sk_test_made_up_1234\n\nMAIL_PASSWORD='pa$$ word#1'\n")
        XCTAssertEqual(EnvSecrets.values(read(".env"))["MAIL_PASSWORD"], "pa$$ word#1")
        XCTAssertEqual(perms(".env"), 0o640, "keeps the file's permissions")
        XCTAssertEqual(perms(".env.devtop-backup"), 0o640)
    }

    func testFillStopsWhenSignedOutOrMissing() throws {
        try put(".env", "A=1\n")
        let refs = [EnvSecrets.Reference(key: "B", ref: "op://Dev/B/x", source: ".env.example")]
        XCTAssertThrowsError(try EnvSecrets.fill(dir, references: refs, op: nil) { _, _ in (0, "", "") }) {
            XCTAssertEqual($0 as? EnvSecrets.FillError, .notInstalled)
        }
        XCTAssertThrowsError(try EnvSecrets.fill(dir, references: refs, op: "/fake/op") { _, _ in (1, "", "[ERROR] 2026/12/01 10:00:00 You are not currently signed in. Please run `op signin --help` for instructions\n") }) {
            guard case .signedOut = $0 as? EnvSecrets.FillError else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(read(".env"), "A=1\n", "nothing written")
    }

    func testNewEnvIsPrivate() throws {
        try EnvSecrets.write(dir, [("TOKEN", "abc")])
        XCTAssertEqual(read(".env"), "TOKEN=abc\n")
        XCTAssertEqual(perms(".env"), 0o600)
    }

    func testQuotingRoundTrips() {
        for v in ["plain-value_1", "has space", "dollar $HOME", "it's", "two\nlines", "back\\slash \"quoted\"", "#hash", ""] {
            let l = EnvSecrets.line("K", v)
            XCTAssertEqual(EnvSecrets.values(l)["K"], v, l)
            XCTAssertFalse(l.contains("\n"), "one line: \(l)")
        }
    }

    func testMaskShowsLittle() {
        XCTAssertEqual(EnvSecrets.mask("short"), "••••")
        XCTAssertEqual(EnvSecrets.mask("sk_test_made_up_1a2b"), "••••1a2b")
        XCTAssertEqual(EnvSecrets.mask(""), "(empty)")
    }

    // MARK: Team file

    func testSealAndOpen() throws {
        let entries = [EnvSecrets.Entry(key: "STRIPE_SECRET", value: "sk_test_made_up"), EnvSecrets.Entry(folder: "apps/api", key: "JWT_SECRET", value: "two\nlines é")]
        let text = try EnvSecrets.seal(entries, passphrase: "correct horse battery")
        XCTAssertFalse(text.contains("sk_test"), "values are encrypted")
        XCTAssertFalse(text.contains("STRIPE_SECRET"), "names are encrypted too")
        let lines = text.split(separator: "\n")
        XCTAssertTrue(lines[0].hasPrefix("#"))
        XCTAssertEqual(lines[1], "DEVTOP-SECRETS 1")
        let kdf = lines[2].split(separator: " ")
        XCTAssertEqual(kdf[0...1], ["kdf", "pbkdf2-sha256"])
        XCTAssertGreaterThanOrEqual(Int(kdf[2])!, 310_000)
        XCTAssertEqual(Data(base64Encoded: String(kdf[3]))?.count, 16)
        XCTAssertTrue(lines[3].hasPrefix("aes-256-gcm "))
        XCTAssertEqual(try EnvSecrets.open(text, passphrase: "correct horse battery"), entries)
        // A fresh salt and nonce each time.
        XCTAssertNotEqual(try EnvSecrets.seal(entries, passphrase: "correct horse battery"), text)
    }

    func testWrongPassphraseAndTampering() throws {
        let text = try EnvSecrets.seal([.init(key: "A", value: "1")], passphrase: "right one")
        XCTAssertThrowsError(try EnvSecrets.open(text, passphrase: "wrong one")) { XCTAssertEqual($0 as? EnvSecrets.FileError, .wrongPassphrase) }
        // The KDF line is authenticated: fewer rounds can't be swapped in.
        let tampered = text.replacingOccurrences(of: "pbkdf2-sha256 \(EnvSecrets.rounds) ", with: "pbkdf2-sha256 400000 ")
        XCTAssertThrowsError(try EnvSecrets.open(tampered, passphrase: "right one")) { XCTAssertEqual($0 as? EnvSecrets.FileError, .wrongPassphrase) }
        let weak = text.replacingOccurrences(of: "pbkdf2-sha256 \(EnvSecrets.rounds) ", with: "pbkdf2-sha256 1000 ")
        XCTAssertThrowsError(try EnvSecrets.open(weak, passphrase: "right one")) { XCTAssertEqual($0 as? EnvSecrets.FileError, .damaged) }
        XCTAssertThrowsError(try EnvSecrets.open("APP_KEY=x\n", passphrase: "x")) { XCTAssertEqual($0 as? EnvSecrets.FileError, .notASecretsFile) }
        XCTAssertThrowsError(try EnvSecrets.open(text.replacingOccurrences(of: "DEVTOP-SECRETS 1", with: "DEVTOP-SECRETS 2"), passphrase: "right one")) {
            XCTAssertEqual($0 as? EnvSecrets.FileError, .unsupportedVersion("2"))
        }
    }

    func testImportFillsOnlyMissingUnlessTicked() throws {
        try put(".env", "# shop\nAPP_NAME=shop\nSTRIPE_SECRET=mine\nMAIL_PASSWORD=\nSAME=1\n")
        try put("apps/api/.env", "PORT=8100\n")
        let entries = [EnvSecrets.Entry(key: "STRIPE_SECRET", value: "theirs"), .init(key: "MAIL_PASSWORD", value: "m"),
                       .init(key: "SAME", value: "1"), .init(key: "NEW_KEY", value: "n"),
                       .init(folder: "apps/api", key: "JWT_SECRET", value: "j"), .init(folder: "apps/gone", key: "X", value: "x"),
                       .init(folder: "../outside", key: "X", value: "x")]
        let plan = EnvSecrets.plan(dir, entries)
        XCTAssertEqual(plan.map(\.kind), [.replace, .add, .same, .add, .add, .noFolder, .noFolder])
        XCTAssertEqual(plan.filter(\.preselected).map(\.id), ["MAIL_PASSWORD", "NEW_KEY", "apps/api/JWT_SECRET"])
        try EnvSecrets.apply(dir, plan.filter(\.preselected))
        XCTAssertEqual(read(".env"), "# shop\nAPP_NAME=shop\nSTRIPE_SECRET=mine\nMAIL_PASSWORD=m\nSAME=1\n\nNEW_KEY=n\n")
        XCTAssertEqual(read("apps/api/.env"), "PORT=8100\n\nJWT_SECRET=j\n")
        // Ticking the different one replaces it where it is.
        try EnvSecrets.apply(dir, EnvSecrets.plan(dir, entries).filter { $0.kind == .replace })
        XCTAssertEqual(EnvSecrets.values(read(".env"))["STRIPE_SECRET"], "theirs")
        XCTAssertEqual(EnvSecrets.plan(dir, entries).filter(\.writable).count, 0)
    }

    func testShareableSuggestsRealValues() throws {
        try put(".env.example", "APP_NAME=shop\nSTRIPE_SECRET=\nSENTRY_DSN=op://Dev/Sentry/dsn\n")
        try put(".env", "APP_NAME=shop\nSTRIPE_SECRET=sk_test_made_up\nSENTRY_DSN=op://Dev/Sentry/dsn\nEMPTY=\n")
        try put("apps/web/.env", "API_TOKEN=t0ken\n")
        let s = EnvSecrets.shareable(dir)
        XCTAssertEqual(s.map(\.entry.id), ["APP_NAME", "STRIPE_SECRET", "SENTRY_DSN", "EMPTY", "apps/web/API_TOKEN"])
        XCTAssertEqual(s.filter(\.suggested).map(\.entry.id), ["STRIPE_SECRET", "apps/web/API_TOKEN"])
    }
}

/// Records the runner's calls from its @Sendable closure.
final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
    var list: [String] { lock.lock(); defer { lock.unlock() }; return items }
}
