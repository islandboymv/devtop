import XCTest
@testable import Engine

final class EnvSecretsTests: XCTestCase {
    var dir = "", outside = ""
    override func setUpWithError() throws {
        let base = NSTemporaryDirectory() + "secrets-\(UUID().uuidString)"
        dir = base + "/project"; outside = base + "/elsewhere"
        for d in [dir, outside] { try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true) }
        EnvSecrets.backupRoot = base + "/devtop/env-backups"
        EnvSecrets.Approvals.fileOverride = base + "/devtop/1password-vaults.json"
    }
    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: (dir as NSString).deletingLastPathComponent)
        EnvSecrets.backupRoot = nil; EnvSecrets.Approvals.fileOverride = nil
    }
    /// The copies kept of the project's .env, oldest first.
    func copies(_ name: String = ".env") -> [String] {
        let d = EnvSecrets.backups(of: dir + "/" + name)
        return ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).filter { $0 != "path" }.sorted().map { d + "/" + $0 }
    }
    func leftovers() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".tmp") || $0.contains("backup") } }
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

    /// Before 1Password is read, each reference is shown with its vault, item and field; vaults this project hasn't read
    /// from before, and references only the example makes, are pointed out. Approved vaults are remembered per project.
    func testReviewBeforeReading() throws {
        let refs = [EnvSecrets.Reference(key: "STRIPE", ref: "op://Dev/Shop Stripe/api/secret", source: ".env.devtop"),
                    EnvSecrets.Reference(key: "OTP", ref: "op://Private/Bank/otp?attribute=otp", source: ".env.example")]
        XCTAssertEqual(refs[0].parts.vault, "Dev"); XCTAssertEqual(refs[0].parts.item, "Shop Stripe"); XCTAssertEqual(refs[0].parts.field, "api/secret")
        XCTAssertEqual(refs[1].parts.field, "otp?attribute=otp")
        var r = EnvSecrets.review(refs, root: dir)
        XCTAssertEqual(r.newVaults, ["Dev", "Private"])
        XCTAssertEqual(r.fromExample, ["OTP"])
        XCTAssertEqual(r.lines[0], "STRIPE ← vault Dev · item Shop Stripe · field api/secret  (.env.devtop)")
        XCTAssertEqual(r.warnings.count, 2)
        EnvSecrets.Approvals.approve(dir, vaults: ["Dev"])
        r = EnvSecrets.review(refs, root: dir)
        XCTAssertEqual(r.newVaults, ["Private"])
        XCTAssertEqual(EnvSecrets.review(refs, root: outside).newVaults, ["Dev", "Private"], "per project")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/1password-vaults.json"))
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
        // The old file is kept in Devtop's folder, readable by you alone, and nothing is left in the project.
        let kept = copies()
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(try String(contentsOfFile: kept[0], encoding: .utf8), "# shop\nAPP_NAME=shop\nSTRIPE_SECRET=op://Dev/Stripe/secret\n")
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: kept[0])[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: (kept[0] as NSString).deletingLastPathComponent)[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        XCTAssertEqual(leftovers(), [])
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
        for v in ["plain-value_1", "has space", "dollar $HOME", "it's", "two\nlines", "back\\slash \"quoted\"", "#hash", "", "it's $5", "a\\b"] {
            let l = EnvSecrets.line("K", v)
            XCTAssertEqual(EnvSecrets.values(l)["K"], v, l)
            XCTAssertFalse(l.contains("\n"), "one line: \(l)")
        }
    }

    /// Single quotes whenever they can be used (every loader keeps them literal); double quotes only for a single quote
    /// or a line break, with escapes only when the value needs them.
    func testQuotingPrefersWhatEveryLoaderReads() {
        XCTAssertEqual(EnvSecrets.line("K", "abc-1"), "K=abc-1")
        XCTAssertEqual(EnvSecrets.line("K", "pa$$ \\w\"#"), "K='pa$$ \\w\"#'")
        XCTAssertEqual(EnvSecrets.line("K", "it's"), "K=\"it's\"")
        XCTAssertEqual(EnvSecrets.line("K", "a\nb"), "K=\"a\\nb\"")
        XCTAssertEqual(EnvSecrets.line("K", "it's $x"), "K=\"it's \\$x\"")
    }

    // MARK: Writing .env safely

    func testAnUnreadableOrNonUTF8EnvIsNeverReplaced() throws {
        try put(".env", "KEEP=1\n")
        chmod(dir + "/.env", 0o000)
        XCTAssertThrowsError(try EnvSecrets.write(dir, [("NEW", "x")])) { e in
            guard case .unreadable = e as? EnvSecrets.WriteError else { return XCTFail("\(e)") }
        }
        chmod(dir + "/.env", 0o600)
        XCTAssertEqual(read(".env"), "KEEP=1\n")
        let latin1 = Data([0x4B, 0x3D, 0xE9, 0x0A]) // K=é in Latin-1
        try latin1.write(to: URL(fileURLWithPath: dir + "/.env"))
        XCTAssertThrowsError(try EnvSecrets.write(dir, [("NEW", "x")])) { e in
            guard case .notUTF8 = e as? EnvSecrets.WriteError else { return XCTFail("\(e)") }
        }
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: dir + "/.env")), latin1)
        XCTAssertThrowsError(try DBTools.applyEnv(root: dir, lines: ["A=1"], folder: dir))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: dir + "/.env")), latin1, "applyEnv too")
        XCTAssertEqual(copies(), [], "no backup of what couldn't be read")
        XCTAssertEqual(leftovers(), [])
    }

    func testALinkedEnvOrFolderOutsideTheProjectIsRefused() throws {
        try "SECRET=theirs\n".write(toFile: outside + "/.env", atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: dir + "/.env", withDestinationPath: outside + "/.env")
        XCTAssertThrowsError(try EnvSecrets.write(dir, [("A", "1")])) { e in
            guard case .outside = e as? EnvSecrets.WriteError else { return XCTFail("\(e)") }
        }
        XCTAssertThrowsError(try DBTools.applyEnv(root: dir, lines: ["A=1"]))
        XCTAssertEqual(try String(contentsOfFile: outside + "/.env", encoding: .utf8), "SECRET=theirs\n")
        // A part of the project that is a link to another folder.
        try FileManager.default.removeItem(atPath: dir + "/.env")
        try FileManager.default.createSymbolicLink(atPath: dir + "/api", withDestinationPath: outside)
        XCTAssertThrowsError(try EnvSecrets.write(dir + "/api", [("A", "1")], root: dir))
        XCTAssertEqual(EnvSecrets.plan(dir, [.init(folder: "api", key: "A", value: "1")]).map(\.kind), [.noFolder])
        XCTAssertEqual(try String(contentsOfFile: outside + "/.env", encoding: .utf8), "SECRET=theirs\n")
        // A link that stays inside the project is written through.
        try put("shared/.env", "X=1\n")
        try FileManager.default.createDirectory(atPath: dir + "/web", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: dir + "/web/.env", withDestinationPath: "../shared/.env")
        try EnvSecrets.write(dir + "/web", [("Y", "2")], root: dir)
        XCTAssertEqual(read("shared/.env"), "X=1\n\nY=2\n")
    }

    func testAnAppFolderLinkedOutsideTheProjectIsNotWrittenThrough() throws {
        // apps/web is a link to a folder elsewhere: its .env is the other place's, so Devtop refuses it.
        try FileManager.default.createDirectory(atPath: dir + "/apps", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: dir + "/apps/web", withDestinationPath: outside)
        try "A=\nB=2\n".write(toFile: outside + "/.env.example", atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try EnvSecrets.createEnv(dir + "/apps/web", from: ".env.example", root: dir)) { e in
            guard case .outside = e as? EnvSecrets.WriteError else { return XCTFail("\(e)") }
            XCTAssertTrue(e.localizedDescription.contains("outside the project"), e.localizedDescription)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside + "/.env"))
        XCTAssertThrowsError(try DBTools.applyEnv(root: dir, lines: ["MAIL_HOST=127.0.0.1"], folder: dir + "/apps/web"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside + "/.env"))
        // An example linked to a file outside isn't copied in either.
        try FileManager.default.createDirectory(atPath: dir + "/api", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: dir + "/api/.env.example", withDestinationPath: outside + "/.env.example")
        XCTAssertThrowsError(try EnvSecrets.createEnv(dir + "/api", from: ".env.example", root: dir))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/api/.env"))
        // A real app folder gets its .env, a copy of the example readable by you alone; an existing one is left alone.
        try put("shop/.env.example", "A=\nB=2\n")
        try EnvSecrets.createEnv(dir + "/shop", from: ".env.example", root: dir)
        XCTAssertEqual(read("shop/.env"), "A=\nB=2\n")
        XCTAssertEqual(perms("shop/.env"), 0o600)
        try put("shop/.env", "MINE=1\n")
        XCTAssertThrowsError(try EnvSecrets.createEnv(dir + "/shop", from: ".env.example", root: dir))
        XCTAssertEqual(read("shop/.env"), "MINE=1\n")
        try DBTools.applyEnv(root: dir, lines: ["MAIL_PORT=8135"], folder: dir + "/shop")
        XCTAssertEqual(read("shop/.env"), "MINE=1\n\nMAIL_PORT=8135\n")
    }

    func testAnUnclosedQuoteDoesNotSwallowTheLinesAfterIt() throws {
        // A value ending in an escaped quote never closes on its line; the next quote is another key's opening one.
        let text = "A=\"abc\\\"\nB=1\nC=\"x\"\nD=4\n"
        XCTAssertEqual(EnvSecrets.keys(text), ["A", "B", "C", "D"])
        XCTAssertEqual(EnvSecrets.values(text)["C"], "x")
        XCTAssertEqual(EnvSecrets.merge(text, ["A=new"]), "A=new\nB=1\nC=\"x\"\nD=4\n")
        XCTAssertEqual(EnvSecrets.merge(text, ["B=2"]), "A=\"abc\\\"\nB=2\nC=\"x\"\nD=4\n", "B is replaced, not added again")
        // An opening quote that never closes.
        let open = "A=\"abc\nB=1\nC='x'\n"
        XCTAssertEqual(EnvSecrets.keys(open), ["A", "B", "C"])
        XCTAssertEqual(EnvSecrets.merge(open, ["A=1"]), "A=1\nB=1\nC='x'\n")
        // A real multi-line value still spans lines, a comment after its closing quote included.
        let pem = "K=\"one\ntwo\" # key\nB=1\n"
        XCTAssertEqual(EnvSecrets.values(pem)["K"], "one\ntwo")
        XCTAssertEqual(EnvSecrets.keys(pem), ["K", "B"])
    }

    func testAByteOrderMarkIsNotPartOfTheFirstKey() throws {
        let text = "\u{FEFF}APP_NAME=shop\nB=1\n"
        XCTAssertEqual(EnvSecrets.keys(text), ["APP_NAME", "B"])
        XCTAssertEqual(EnvSecrets.values(text)["APP_NAME"], "shop")
        // Dropped when the file is written back, and the key isn't added a second time.
        XCTAssertEqual(EnvSecrets.merge(text, ["APP_NAME=blog"]), "APP_NAME=blog\nB=1\n")
        try Data(text.utf8).write(to: URL(fileURLWithPath: dir + "/.env"))
        try EnvSecrets.write(dir, [("APP_NAME", "blog")])
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: dir + "/.env")), Data("APP_NAME=blog\nB=1\n".utf8))
    }

    func testValuesWithOtherLineSeparatorsAreRefusedByName() throws {
        for v in ["a\u{2028}b", "a\u{2029}b", "a\u{85}b", "a\u{0B}b", "a\u{0C}b"] {
            XCTAssertNotNil(EnvSecrets.unwritable(v), v)
            XCTAssertThrowsError(try EnvSecrets.write(dir, [("OK", "1"), ("ODD", v)])) { e in
                guard case .badValue(let k, _) = e as? EnvSecrets.WriteError else { return XCTFail("\(e)") }
                XCTAssertEqual(k, "ODD")
            }
        }
        XCTAssertNil(EnvSecrets.unwritable("two\nlines\r\n"))
        // Filling from 1Password: that key is reported, the others are written.
        let refs = [EnvSecrets.Reference(key: "GOOD", ref: "op://Dev/A/x", source: ".env.devtop"),
                    EnvSecrets.Reference(key: "ODD", ref: "op://Dev/B/x", source: ".env.devtop")]
        let r = try EnvSecrets.fill(dir, references: refs, op: "/fake/op") { _, args in args.last! == "op://Dev/A/x" ? (0, "fine", "") : (0, "a\u{2028}b", "") }
        XCTAssertEqual(r.filled, ["GOOD"])
        XCTAssertEqual(r.failed.map(\.key), ["ODD"])
        XCTAssertEqual(read(".env"), "GOOD=fine\n")
        // Importing: that setting is skipped, the others still apply.
        let plan = EnvSecrets.plan(dir, [.init(key: "ODD", value: "a\u{0C}b"), .init(key: "NEW", value: "n")])
        XCTAssertEqual(plan.map(\.kind), [.unwritable, .add])
        try EnvSecrets.apply(dir, plan)
        XCTAssertEqual(read(".env"), "GOOD=fine\n\nNEW=n\n")
    }

    func testMultiLineValuesAreReadAndReplacedWhole() throws {
        let key = "-----BEGIN PRIVATE KEY-----\nMIIBVQIBADANBg==\nabc+/def==\n-----END PRIVATE KEY-----"
        try put(".env", "A=1\nJWT_KEY=\"\(key)\"\nB='two\nlines'\nC=3\n")
        let v = EnvSecrets.values(read(".env"))
        XCTAssertEqual(v["JWT_KEY"], key)
        XCTAssertEqual(v["B"], "two\nlines")
        XCTAssertEqual(v["C"], "3")
        XCTAssertEqual(EnvSecrets.keys(read(".env")), ["A", "JWT_KEY", "B", "C"], "continuation lines aren't keys")
        XCTAssertEqual(EnvSecrets.shareable(dir).first { $0.entry.key == "JWT_KEY" }?.entry.value, key)
        try EnvSecrets.write(dir, [("JWT_KEY", "new"), ("B", "x")])
        XCTAssertEqual(read(".env"), "A=1\nJWT_KEY=new\nB=x\nC=3\n", "no old continuation lines left")
    }

    func testDuplicatesExportAndLineEndings() {
        // Every copy of a key is replaced, so loaders where the first wins (phpdotenv) and the last (Node) agree.
        XCTAssertEqual(EnvSecrets.merge("A=1\nB=2\nA=3\n", ["A=9"]), "A=9\nB=2\nA=9\n")
        XCTAssertEqual(EnvSecrets.values("A=1\nA=3\n")["A"], "3")
        XCTAssertEqual(EnvSecrets.merge("export A=1\n  B=2\n", ["A=9", "B=8"]), "export A=9\n  B=8\n")
        XCTAssertEqual(EnvSecrets.merge("A=1\r\nB=2\r\n", ["B=8", "C=3"]), "A=1\r\nB=8\r\n\r\nC=3\r\n")
        XCTAssertEqual(EnvSecrets.values("A=1\r\nB='x y'\r\n")["B"], "x y")
        XCTAssertEqual(EnvSecrets.merge("", ["A=1"]), "A=1\n")
        XCTAssertEqual(EnvSecrets.merge("# only\n", ["export A=1"]), "# only\n\nexport A=1\n")
    }

    func testOnlyTheLastFewCopiesAreKept() throws {
        try put(".env", "N=0\n")
        for i in 1...8 { try EnvSecrets.write(dir, [("N", "\(i)")]) }
        let kept = copies()
        XCTAssertEqual(kept.count, 5)
        XCTAssertEqual(try String(contentsOfFile: kept.last!, encoding: .utf8), "N=7\n")
        XCTAssertEqual(try String(contentsOfFile: EnvSecrets.backups(of: dir + "/.env") + "/path", encoding: .utf8), EnvSecrets.real(dir + "/.env")! + "\n")
        XCTAssertEqual(leftovers(), [])
    }

    func testStrangeKeysAreRefused() {
        XCTAssertThrowsError(try EnvSecrets.write(dir, [("A\nB", "1")]))
        XCTAssertThrowsError(try DBTools.applyEnv(root: dir, lines: ["BAD KEY=1"], folder: dir))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/.env"))
        XCTAssertTrue(EnvSecrets.isValidKey("APP_KEY")); XCTAssertTrue(EnvSecrets.isValidKey("_x.y1"))
        XCTAssertFalse(EnvSecrets.isValidKey("1A")); XCTAssertFalse(EnvSecrets.isValidKey("A-B")); XCTAssertFalse(EnvSecrets.isValidKey(""))
        XCTAssertTrue(EnvSecrets.isValidFolder("")); XCTAssertTrue(EnvSecrets.isValidFolder("apps/api"))
        for f in ["../x", "a/../b", "/etc", "~/x", "a//b", "a/\u{1B}[2J", "./a"] { XCTAssertFalse(EnvSecrets.isValidFolder(f), f) }
        XCTAssertEqual(EnvSecrets.printable("ok\u{1B}[31mred\n"), "ok?[31mred?")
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

    /// Names and folders in a team file come from whoever made it: a key with a line break or a folder leading out of
    /// the project makes the whole file refused.
    func testATeamFileWithUnsafeEntriesIsRefused() throws {
        for e in [EnvSecrets.Entry(key: "A\nINJECTED", value: "1"), .init(key: "\u{1B}[2J", value: "1"),
                  .init(folder: "../outside", key: "A", value: "1"), .init(folder: "/tmp", key: "A", value: "1")] {
            let text = try EnvSecrets.seal([.init(key: "OK", value: "1"), e], passphrase: "correct horse battery")
            XCTAssertThrowsError(try EnvSecrets.open(text, passphrase: "correct horse battery")) { err in
                guard case .unsafeEntry(let shown) = err as? EnvSecrets.FileError else { return XCTFail("\(err)") }
                XCTAssertFalse(shown.contains("\n") || shown.contains("\u{1B}"), shown)
            }
        }
    }

    func testATeamFileSettingAKeyTwiceIsRefused() throws {
        let text = try EnvSecrets.seal([.init(key: "A", value: "1"), .init(folder: "api", key: "A", value: "2"), .init(key: "A", value: "3")],
                                       passphrase: "correct horse battery")
        XCTAssertThrowsError(try EnvSecrets.open(text, passphrase: "correct horse battery")) { e in
            XCTAssertEqual(e as? EnvSecrets.FileError, .duplicate("A"))
        }
        // The same key in two folders is fine.
        let ok = try EnvSecrets.seal([.init(key: "A", value: "1"), .init(folder: "api", key: "A", value: "2")], passphrase: "correct horse battery")
        XCTAssertEqual(try EnvSecrets.open(ok, passphrase: "correct horse battery").count, 2)
    }

    func testPassphrasePolicy() {
        XCTAssertNotNil(EnvSecrets.passphraseProblem("short"))
        XCTAssertNotNil(EnvSecrets.passphraseProblem("elevenchars"))
        XCTAssertNotNil(EnvSecrets.passphraseProblem("aaaaaaaaaaaaaaaa"))
        XCTAssertNotNil(EnvSecrets.passphraseProblem("123456789012345"))
        XCTAssertNotNil(EnvSecrets.passphraseProblem("abcdefghijklm"))
        XCTAssertNotNil(EnvSecrets.passphraseProblem("password1234!"))
        XCTAssertNil(EnvSecrets.passphraseProblem("correct horse battery"))
        let a = EnvSecrets.suggestPassphrase(), b = EnvSecrets.suggestPassphrase()
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(a.count, 23); XCTAssertEqual(a.filter { $0 == "-" }.count, 3)
        XCTAssertNil(EnvSecrets.passphraseProblem(a))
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
