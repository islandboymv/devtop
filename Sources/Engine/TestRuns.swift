import Foundation

// A project's tests: which command runs them in each of its apps, running it with a report the runner writes, and
// reading the result: passed, failed and skipped, and each failure with its message and file:line.

/// The test runner a command uses. It decides how to ask for a machine-readable report and how to re-run failures.
public enum TestTool: String, Codable, Sendable, CaseIterable {
    case artisan, pest, phpunit, vitest, jest, npm, pytest, go, cargo, swift, rspec, rails, other

    public var name: String {
        switch self {
        case .artisan: "Laravel"
        case .pest: "Pest"
        case .phpunit: "PHPUnit"
        case .vitest: "Vitest"
        case .jest: "Jest"
        case .npm: "Test script"
        case .pytest: "pytest"
        case .go: "Go"
        case .cargo: "Cargo"
        case .swift: "Swift"
        case .rspec: "RSpec"
        case .rails: "Rails"
        case .other: "Command"
        }
    }
    /// Whether "Run Failed Again" can pick out just the failures.
    public var rerunsFailures: Bool { ![.npm, .other].contains(self) }

    /// The runner a command line uses, from its words.
    public static func guess(_ command: String) -> TestTool {
        let w = command.split(whereSeparator: { $0 == " " || $0 == "\t" }).map { ($0 as NSString).lastPathComponent.lowercased() }
        func has(_ a: String, _ b: String) -> Bool { zip(w, w.dropFirst()).contains { $0 == a && $1 == b } }
        if w.contains("artisan"), w.contains("test") { return .artisan }
        if w.contains("pest") { return .pest }
        if w.contains("phpunit") { return .phpunit }
        if w.contains("vitest") { return .vitest }
        if w.contains("jest") { return .jest }
        if w.contains("pytest") { return .pytest }
        if has("go", "test") { return .go }
        if has("cargo", "test") { return .cargo }
        if has("swift", "test") { return .swift }
        if w.contains("rspec") { return .rspec }
        if has("rails", "test") { return .rails }
        if ["npm", "pnpm", "yarn", "bun"].contains(w.first ?? ""), w.contains("test") { return .npm }
        return .other
    }
}

/// How an app's tests run: its folder in the project, the command, and the runner it uses.
public struct TestPlan: Sendable, Equatable, Identifiable, Codable {
    /// Relative to the project; "" is the root.
    public var folder: String
    public var command: String
    public var tool: TestTool
    /// Set by the person rather than detected.
    public var custom: Bool
    /// The runner is called at the end of the command, so flags for a report or a filter can go after it. False for
    /// "a && b" and for package scripts that run more than one thing.
    public var structured: Bool
    /// Something to know before running it: "It starts its own servers on 4000 and 8100, which the project's parts use."
    public var note: String?
    public var id: String { folder }
    public init(folder: String = "", command: String, tool: TestTool? = nil, custom: Bool = false, structured: Bool? = nil) {
        self.folder = folder; self.command = command; self.tool = tool ?? TestTool.guess(command); self.custom = custom
        self.structured = structured ?? !TestPlan.compound(command)
    }
    static func compound(_ s: String) -> Bool { ["&&", "||", ";", "|", "\n"].contains { s.contains($0) } }

    /// Whether "Run Failed Again" works for it.
    public var rerunsFailures: Bool { tool.rerunsFailures && structured }

    /// Whether a run limited to `only` really runs fewer tests: some of them have a key to pick them out by. Without
    /// one the whole suite runs, and the result counts as a full run.
    /// Whether a re-run can pick out exactly these failures. One that can't be named (a file that didn't load, a Swift
    /// Testing test known by its display name) would never run again, so then everything runs.
    public func filters(_ only: [TestFailure]) -> Bool { rerunsFailures && !only.isEmpty && only.allSatisfy { !$0.key.isEmpty } }

    /// A PCRE pattern between slashes matching any of `keys`, for PHPUnit's and Pest's --filter. Given delimited,
    /// PHPUnit uses it as it is: names with "/" aren't escaped twice, and "#2" or "@x" aren't read as data-set picks.
    static func phpFilter(_ keys: [String]) -> String {
        "/(?:" + keys.map { k in
            k.unicodeScalars.map { c -> String in
                let plain = c.properties.isAlphabetic || ("0"..."9").contains(c) || c == "_" || c == " " || c.value > 127
                return plain ? String(c) : "\\" + String(c)
            }.joined()
        }.joined(separator: "|") + ")/"
    }

    /// The command line to run: with the runner's report written to `report` where it can write one, and limited to
    /// `only` (earlier failures) when given.
    public func invocation(report: String, only: [TestFailure] = []) -> String {
        guard structured else { return command }
        var flags: [String] = []
        let q = Shell.quote
        let keys = Array(Set(only.map(\.key).filter { !$0.isEmpty })).sorted()
        func pattern(_ k: [String]) -> String { k.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|") }
        switch tool {
        case .artisan, .pest, .phpunit:
            flags = ["--log-junit", q(report)]
            if !keys.isEmpty { flags += ["--filter", q(Self.phpFilter(keys))] }
        case .vitest:
            flags = ["--reporter=default", "--reporter=junit", "--outputFile.junit=" + q(report)]
            if !keys.isEmpty { flags += ["-t", q(pattern(keys))] }
        case .jest:
            flags = ["--json", "--outputFile=" + q(report), "--testLocationInResults"]
            if !keys.isEmpty { flags += ["-t", q(pattern(keys))] }
        case .pytest:
            flags = ["--junitxml=" + q(report), "-o", "junit_family=xunit1"] + keys.map(q)
        case .go:
            flags = ["-json"]
            if !keys.isEmpty { flags += ["-run", q("^(" + pattern(keys) + ")$")] }
            // Go's own flags go before the package list.
            if command.hasPrefix("go test") { return "go test " + flags.joined(separator: " ") + command.dropFirst("go test".count) }
        case .cargo:
            if !keys.isEmpty { flags = (command.contains(" -- ") ? [] : ["--"]) + ["--exact"] + keys.map(q) }
        case .swift:
            if !keys.isEmpty { flags = ["--filter", q(pattern(keys))] }
        case .rspec:
            flags = ["--format", "progress", "--format", "json", "--out", q(report)] + keys.map(q)
        case .rails:
            flags = keys.map(q)
        case .npm, .other:
            return command
        }
        guard !flags.isEmpty else { return command }
        // `npm test` passes arguments on to the script only after "--"; pnpm, yarn and bun pass them straight on.
        let words = command.split(separator: " ")
        let npm = words.first == "npm" && !words.contains("--")
        return command + (npm ? " --" : "") + " " + flags.joined(separator: " ")
    }
}

/// One failed test.
public struct TestFailure: Codable, Sendable, Hashable, Identifiable {
    /// The test's name as the runner shows it ("UserTest::test_login", "math > adds", "tests/test_math.py::test_div").
    public var name: String
    /// Its class, file or package.
    public var suite: String
    public var message: String
    /// Absolute once resolved; relative to the app's folder before.
    public var file: String?
    public var line: Int?
    /// What picks it out again when re-running failures: a name, a filter, a pytest node id, "spec/a_spec.rb:12".
    public var key: String
    public var id: String { suite + "|" + name + "|" + key }
    /// The test itself, the same whether it passes or fails: matches an entry of `TestReport.passedTests`.
    public var identity: String { TestReport.identity(suite: suite, name: name) }
    public init(name: String, suite: String = "", message: String, file: String? = nil, line: Int? = nil, key: String) {
        self.name = name; self.suite = suite; self.message = message; self.file = file; self.line = line; self.key = key
    }
    /// "tests/Feature/LoginTest.php:24", relative to `root` when inside it.
    /// The suite as shown: a test file's path relative to the project (Jest names files by their full path).
    public func shownSuite(in root: String) -> String { suite.hasPrefix(root + "/") ? String(suite.dropFirst(root.count + 1)) : suite }

    public func location(in root: String) -> String? {
        guard let file else { return nil }
        let f = file.hasPrefix(root + "/") ? String(file.dropFirst(root.count + 1)) : file
        return line.map { "\(f):\($0)" } ?? f
    }
}

/// What a run found.
public struct TestReport: Codable, Sendable, Equatable {
    public var passed: Int, failed: Int, skipped: Int
    public var failures: [TestFailure]
    /// The identities of the tests that passed, where the runner names them; nil when it only gives counts. Kept only
    /// for a run of earlier failures, to tell which of them pass now.
    public var passedTests: [String]?
    /// Every test by class or file, as the output told them; nil for a runner that only prints dots, or says nothing.
    public var suites: [TestSuiteRun]?
    public init(passed: Int = 0, failed: Int = 0, skipped: Int = 0, failures: [TestFailure] = [], passedTests: [String]? = nil) {
        self.passed = passed; self.failed = failed; self.skipped = skipped; self.failures = failures; self.passedTests = passedTests
    }
    static func identity(suite: String, name: String) -> String { suite + "|" + name }
    /// Notes a passing test, by the same suite and name a failure of it would have.
    mutating func pass(suite: String, name: String) {
        passed += 1
        passedTests = (passedTests ?? []) + [Self.identity(suite: suite, name: name)]
    }
    public var total: Int { passed + failed + skipped }
    /// "12 passed, 1 failed, 2 skipped"
    public var summary: String {
        var p = ["\(passed) passed"]
        if failed > 0 { p.append("\(failed) failed") }
        if skipped > 0 { p.append("\(skipped) skipped") }
        return p.joined(separator: ", ")
    }

    /// Failures' files made absolute: relative paths against the app's folder, bare file names found inside it.
    public func resolved(in dir: String) -> TestReport {
        var r = self
        var index: [String: [String]]?
        r.failures = failures.map { f in
            guard let file = f.file, !file.hasPrefix("/") else { return f }
            var n = f
            let clean = file.hasPrefix("./") ? String(file.dropFirst(2)) : file
            if FileManager.default.fileExists(atPath: dir + "/" + clean) { n.file = dir + "/" + clean; return n }
            if index == nil { index = Self.files(in: dir) }
            let name = (clean as NSString).lastPathComponent
            let found = (index?[name] ?? []).filter { $0.hasSuffix("/" + clean) || !clean.contains("/") }
            if let best = found.min(by: { $0.count < $1.count }) { n.file = best }
            return n
        }
        return r
    }
    /// Files under a folder by name, leaving out dependencies and build output.
    static func files(in dir: String, limit: Int = 50_000) -> [String: [String]] {
        let skip: Set<String> = ["node_modules", "vendor", ".build", "target", ".git", "dist", "build", ".venv", "venv", "__pycache__", "storage"]
        var out: [String: [String]] = [:], n = 0
        guard let e = FileManager.default.enumerator(atPath: dir) else { return [:] }
        for case let rel as String in e {
            n += 1; if n > limit { break }
            let name = (rel as NSString).lastPathComponent
            if skip.contains(name) { e.skipDescendants(); continue }
            out[name, default: []].append(dir + "/" + rel)
        }
        return out
    }
}

/// One run of an app's tests.
public struct TestResult: Codable, Sendable, Equatable {
    public var root: String, folder: String, command: String
    public var started: Date, seconds: Double
    /// Exit status; nil when it was stopped or couldn't start.
    public var status: Int32?
    public var cancelled: Bool
    /// Nil when the output said nothing that could be counted.
    public var report: TestReport?
    /// Only earlier failures were run.
    public var onlyFailed: Bool
    /// Something to tell about the result, such as a re-run of failures that didn't find them.
    public var note: String?
    public init(root: String, folder: String, command: String, started: Date, seconds: Double, status: Int32?, cancelled: Bool = false, report: TestReport?, onlyFailed: Bool = false, note: String? = nil) {
        self.root = root; self.folder = folder; self.command = command; self.started = started; self.seconds = seconds
        self.status = status; self.cancelled = cancelled; self.report = report; self.onlyFailed = onlyFailed; self.note = note
    }
    public var ok: Bool { !cancelled && status == 0 && (report?.failed ?? 0) == 0 }
    public var key: String { TestFile.key(root, folder) }
    /// "2.4s", "38s", "3m 05s"
    public var took: String {
        seconds < 10 ? String(format: "%.1fs", seconds) : seconds < 60 ? "\(Int(seconds.rounded()))s" : String(format: "%dm %02ds", Int(seconds) / 60, Int(seconds) % 60)
    }

    /// A run of only earlier failures, counted together with the full run before it, test by test: an earlier failure
    /// that passes now counts as passed, one that fails again as failed, and one the re-run didn't report stays failed.
    /// Tests the filter left out (Jest and Vitest report them as skipped) don't count. When none of the earlier
    /// failures show up in the re-run, the earlier result stands and a note says so.
    public func merged(after full: TestReport?) -> TestResult {
        guard onlyFailed, let full else { return self }
        var r = self
        r.report?.passedTests = nil
        let unmatched = "The re-run didn't find the earlier failures, so they still count as failed. Run all the tests to check."
        guard let now = report else {
            r.report = full; r.note = unmatched; return r
        }
        let failing = Dictionary(now.failures.map { ($0.identity, $0) }, uniquingKeysWith: { a, _ in a })
        let passing = Set(now.passedTests ?? [])
        // A runner that only gives counts: earlier failures picked by the filter and not failing now passed, when as
        // many tests passed.
        let absent = full.failures.filter { !$0.key.isEmpty && failing[$0.identity] == nil }
        let countsOnly = now.passedTests == nil && !absent.isEmpty && now.passed >= absent.count
        var fixed = 0, matched = false
        var still: [TestFailure] = []
        for f in full.failures {
            if let again = failing[f.identity] { still.append(again); matched = true }
            else if passing.contains(f.identity) || (countsOnly && !f.key.isEmpty) { fixed += 1; matched = true }
            else { still.append(f) }
        }
        guard matched else { r.report = full; r.note = unmatched; return r }
        // Tests that passed in the full run and fail now (a filter that picked out more than the failures).
        let earlier = Set(full.failures.map(\.identity))
        let newly = now.failures.filter { !earlier.contains($0.identity) }
        var m = full
        m.failures = still + newly
        m.failed = max(0, full.failed - fixed) + newly.count
        m.passed = max(0, full.passed + fixed - newly.count)
        m.passedTests = nil
        m.suites = TestReport.overlay(full.suites, now.suites)
        r.report = m; r.note = nil
        return r
    }
}

// MARK: Finding the command

public enum TestDetect {
    /// The test command of each of the project's apps (a monorepo's backend and frontend each have their own), with
    /// the person's own commands in place of the detected ones.
    public static func plans(_ root: String, overrides: [String: String]? = nil, ports: Set<UInt16> = []) -> [TestPlan] {
        let own = overrides ?? TestFile.commands()[root] ?? [:]
        var folders = ProjectPart.read(root).map(\.folder)
        for f in own.keys where !folders.contains(f) { folders.append(f) }
        let apps = appPlans(root, folders: folders, own: own)
        let taken = Set(apps.map(\.folder))
        // An end-to-end suite beside an app's unit tests is a suite of its own, listed by the folder its tests are in
        // and run against the app's config from there.
        let suites = suites(root).compactMap { s -> TestPlan? in
            guard taken.contains(s.folder) else { return s }
            let dir = s.folder.isEmpty ? root : root + "/" + s.folder
            guard let e2e = ["e2e", "tests/e2e", "tests-e2e"].first(where: { FileManager.default.fileExists(atPath: dir + "/" + $0) }) else { return nil }
            let up = String(repeating: "../", count: e2e.split(separator: "/").count)
            let config = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).first { $0.hasPrefix("playwright.config.") || $0.hasPrefix("cypress.config.") }
            guard let config else { return nil }
            let cmd = config.hasPrefix("playwright") ? "npx playwright test -c \(up)\(config)" : "npx cypress run --project \(up.isEmpty ? "." : String(up.dropLast()))"
            return TestPlan(folder: (s.folder.isEmpty ? "" : s.folder + "/") + e2e, command: cmd, tool: .other)
        }
        // An app whose own scripts already run Playwright or Cypress covers a config kept in one of its folders.
        let covering = apps.filter { a in
            let j = (try? String(contentsOfFile: (a.folder.isEmpty ? root : root + "/" + a.folder) + "/package.json", encoding: .utf8)) ?? ""
            return j.contains("playwright test") || j.contains("cypress run")
        }.map(\.folder)
        let standalone = suites.filter { s in !taken.contains(s.folder) && !covering.contains { c in c.isEmpty || s.folder.hasPrefix(c + "/") } }
        return (apps + standalone).map { p in
            var p = p
            if p.note == nil, !ports.isEmpty { p.note = clash(root, p, ports: ports) }
            return p
        }
    }

    /// Suites that aren't an app's own tests: Playwright and Cypress projects, and e2e folders with a runner script,
    /// anywhere in the project (scripts/e2e, tests/e2e, e2e/).
    static func suites(_ root: String) -> [TestPlan] {
        let fm = FileManager.default
        let skip: Set<String> = ["node_modules", ".git", ".venv", "venv", "vendor", "dist", "build", ".next", "Pods", "ios", "android", "__pycache__", "target", ".turbo"]
        guard let e = fm.enumerator(atPath: root) else { return [] }
        var out: [TestPlan] = []
        while let f = e.nextObject() as? String {
            let name = (f as NSString).lastPathComponent
            if e.level > 4 || skip.contains(name) || name.hasPrefix(".") { e.skipDescendants(); continue }
            let dir = (f as NSString).deletingLastPathComponent
            if name.hasPrefix("playwright.config.") { out.append(TestPlan(folder: dir, command: "npx playwright test", tool: .other)) }
            else if name.hasPrefix("cypress.config.") { out.append(TestPlan(folder: dir, command: "npx cypress run", tool: .other)) }
            else if ["run.sh", "run"].contains(name), ["e2e", "integration-tests", "acceptance"].contains((dir as NSString).lastPathComponent),
                    fm.isExecutableFile(atPath: root + "/" + f) || name == "run.sh" {
                out.append(TestPlan(folder: dir, command: (fm.isExecutableFile(atPath: root + "/" + f) ? "./" : "bash ") + name, tool: .other))
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.folder).inserted }.sorted { $0.folder < $1.folder }
    }

    /// Test files (*.test.*, *.spec.*, or a __tests__ folder) in an app, outside its dependencies.
    static func hasTestFiles(_ dir: String) -> Bool {
        guard let e = FileManager.default.enumerator(atPath: dir) else { return false }
        let skip: Set<String> = ["node_modules", ".git", "dist", "build", ".next", ".turbo", "coverage", "vendor"]
        var seen = 0
        while let f = e.nextObject() as? String, seen < 20_000 {
            seen += 1
            let name = (f as NSString).lastPathComponent
            if skip.contains(name) || name.hasPrefix(".") { e.skipDescendants(); continue }
            if name == "__tests__" || name.range(of: #"\.(test|spec)\.[cm]?[jt]sx?$"#, options: .regularExpression) != nil { return true }
        }
        return false
    }

    /// A suite whose script starts servers on ports the project's parts use can't run beside them.
    static func clash(_ root: String, _ p: TestPlan, ports: Set<UInt16>) -> String? {
        let dir = p.folder.isEmpty ? root : root + "/" + p.folder
        let script = p.command.split(separator: " ").last.map(String.init) ?? ""
        guard script.hasPrefix("./") || p.command.hasPrefix("bash "),
              let text = try? String(contentsOfFile: dir + "/" + script.replacingOccurrences(of: "./", with: ""), encoding: .utf8) else { return nil }
        let named = Set(text.split(whereSeparator: { !$0.isNumber }).filter { $0.count == 4 || $0.count == 5 }.compactMap { UInt16($0) }).intersection(ports).sorted()
        guard !named.isEmpty else { return nil }
        let list = named.map(String.init).joined(separator: ", ")
        return "It starts its own servers on \(list), which the project's parts use. Stop them before running it."
    }

    static func appPlans(_ root: String, folders: [String], own: [String: String]) -> [TestPlan] {
        folders.compactMap { f in
            if let c = own[f], !c.trimmingCharacters(in: .whitespaces).isEmpty {
                var p = TestPlan(folder: f, command: c, custom: true)
                // "npm test" runs the package's script: its runner decides the report.
                if p.tool == .npm, p.structured, let d = plan(in: f.isEmpty ? root : root + "/" + f), d.tool == .vitest || d.tool == .jest, c == d.command {
                    p.tool = d.tool
                }
                return p
            }
            guard var p = plan(in: f.isEmpty ? root : root + "/" + f) else { return nil }
            p.folder = f
            return p
        }
    }

    /// The test command for one app folder, from what is in it.
    public static func plan(in dir: String) -> TestPlan? {
        let fm = FileManager.default
        func exists(_ p: String) -> Bool { fm.fileExists(atPath: dir + "/" + p) }
        func text(_ p: String) -> String { (try? String(contentsOfFile: dir + "/" + p, encoding: .utf8)) ?? "" }

        // PHP
        let composer = text("composer.json")
        if exists("artisan") && (composer.contains("laravel/framework") || exists("vendor/laravel/framework")) {
            return TestPlan(command: "php artisan test", tool: .artisan)
        }
        if exists("vendor/bin/pest") || composer.contains("pestphp/pest") { return TestPlan(command: "vendor/bin/pest", tool: .pest) }
        if exists("vendor/bin/phpunit") || composer.contains("phpunit/phpunit") || exists("phpunit.xml") || exists("phpunit.xml.dist") {
            return TestPlan(command: "vendor/bin/phpunit", tool: .phpunit)
        }

        // JavaScript: the package's test script, unless it's npm's placeholder.
        if var script = StackSuggest.script(dir, "test"), !script.contains("no test specified") {
            // The workspace's package manager: an app in a pnpm monorepo has no lock file of its own.
            let r = StackSuggest.runner(dir)
            var pm = r == "bun" ? "bun run test" : r + " test"
            // A test script that runs everything (lint, types, every suite) has a quicker unit run beside it.
            if TestPlan.compound(script) || script.contains("run-s") || script.contains("npm-run-all"), let unit = StackSuggest.script(dir, "test:unit") {
                script = unit; pm = r + " run test:unit"
            }
            let s = script.lowercased()
            let tool: TestTool = s.contains("vitest") ? .vitest : s.contains("jest") || s.contains("react-scripts test") ? .jest : .npm
            // A runner set up with nothing to run yet isn't a test suite.
            if tool == .vitest || tool == .jest, !hasTestFiles(dir) { return nil }
            return TestPlan(command: pm, tool: tool, structured: !TestPlan.compound(script))
        }
        // Bun's own runner needs no script: a bun project with test files.
        if exists("bun.lock") || exists("bun.lockb"), hasTestFiles(dir) { return TestPlan(command: "bun test", tool: .other) }

        // Python
        let pyproject = text("pyproject.toml"), setup = text("setup.cfg"), tox = text("tox.ini")
        let requirements = ["requirements.txt", "requirements-dev.txt", "requirements/dev.txt", "requirements/test.txt"].map(text).joined()
        if exists("pytest.ini") || exists("conftest.py") || pyproject.contains("pytest") || setup.contains("[tool:pytest]") || tox.contains("[pytest]")
            || requirements.contains("pytest") || exists(".venv/bin/pytest") || exists("venv/bin/pytest") {
            let run = exists(".venv/bin/pytest") ? ".venv/bin/pytest" : exists("venv/bin/pytest") ? "venv/bin/pytest"
                : exists("uv.lock") ? "uv run pytest" : exists("poetry.lock") ? "poetry run pytest" : "python3 -m pytest"
            return TestPlan(command: run, tool: .pytest)
        }
        if exists("manage.py") { return TestPlan(command: "python3 manage.py test", tool: .other) }

        if exists("go.mod") { return TestPlan(command: "go test ./...", tool: .go) }
        if exists("Cargo.toml") { return TestPlan(command: "cargo test", tool: .cargo) }
        if exists("Package.swift") { return TestPlan(command: "swift test", tool: .swift) }

        // Ruby
        if exists("Gemfile") {
            let gems = text("Gemfile") + text("Gemfile.lock")
            if gems.contains("rspec") || exists("spec") { return TestPlan(command: "bundle exec rspec", tool: .rspec) }
            if exists("test") && (exists("bin/rails") || gems.contains("rails")) {
                return TestPlan(command: exists("bin/rails") ? "bin/rails test" : "bundle exec rails test", tool: .rails)
            }
        }
        return nil
    }
}

// MARK: Saved commands and last results

public enum TestFile {
    public static var path = Paths.support + "/test-commands.json"
    public static var resultsPath = Paths.support + "/test-results.json"
    public static func key(_ root: String, _ folder: String) -> String { folder.isEmpty ? root : root + "/" + folder }

    /// Project root → app folder → the command set for it.
    public static func commands() -> [String: [String: String]] { TaskFile.read(path) ?? [:] }
    public static func setCommand(_ command: String?, root: String, folder: String) {
        var all = commands()
        var mine = all[root] ?? [:]
        let c = command?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        mine[folder] = c.isEmpty ? nil : c
        all[root] = mine.isEmpty ? nil : mine
        TaskFile.write(all, path)
    }

    /// The last run of each app's tests.
    public static func results() -> [String: TestResult] { TaskFile.read(resultsPath) ?? [:] }
    /// Saves one app's result beside the others. Read, change and write happen under a file lock and one at a time,
    /// so apps of a monorepo finishing together, or the app and `devtop test`, don't lose each other's results.
    public static func save(_ r: TestResult) {
        saving.sync {
            let path = resultsPath
            try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            let fd = open(path + ".lock", O_CREAT | O_RDWR, 0o600)
            if fd >= 0 { while flock(fd, LOCK_EX) == -1 && errno == EINTR {} }
            defer { if fd >= 0 { flock(fd, LOCK_UN); close(fd) } }
            var all: [String: TestResult] = TaskFile.read(path) ?? [:]
            all[r.key] = r
            TaskFile.write(all, path) // written to a temporary file and moved into place
        }
    }
    private static let saving = DispatchQueue(label: "Devtop test results")
}

// MARK: Running

/// A test run in progress: its output arrives line by line, and it can be stopped.
public final class TestJob: @unchecked Sendable {
    public let plan: TestPlan, root: String, only: [TestFailure]
    private let lock = NSLock()
    private var pid: pid_t = 0
    private var stopped = false
    private var lines: [String] = []
    private var live: TestLive

    public init(plan: TestPlan, root: String, only: [TestFailure] = []) { self.plan = plan; self.root = root; self.only = only; live = TestLive(tool: plan.tool) }

    /// The folder it runs in.
    public var dir: String { plan.folder.isEmpty ? root : root + "/" + plan.folder }

    /// Runs it to the end (call off the main thread). `output` gets each line as it is printed, for showing.
    public func run(extraPath: String? = nil, output: @escaping @Sendable (String) -> Void = { _ in }) -> TestResult {
        let started = Date()
        let report = NSTemporaryDirectory() + "devtop-tests-\(UUID().uuidString).\(plan.tool == .jest || plan.tool == .rspec ? "json" : "xml")"
        defer { try? FileManager.default.removeItem(atPath: report) }
        let command = plan.invocation(report: report, only: plan.filters(only) ? only : [])
        output("$ " + command)
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else { return finish(started, command, status: nil, report: report) }
        let shell = "/bin/zsh"
        let argv = ([shell] + Shell.userArgs(Runtimes.shellPrefix(for: dir) + command)).map { strdup($0) } + [nil]
        var env = ProcessInfo.processInfo.environment
        env["FORCE_COLOR"] = "0"; env["NO_COLOR"] = "1"; env["TERM"] = "dumb"; env["CARGO_TERM_COLOR"] = "never"
        // Jest under Create React App (`react-scripts test`) and Vitest watch for changes unless CI is set. Only for them:
        // others change with it too (Playwright stops reusing a running dev server, retries and workers differ).
        if plan.tool == .jest || plan.tool == .vitest { env["CI"] = "true" }
        if let extraPath { env["PATH"] = extraPath }
        for k in env.keys where k.hasPrefix("DEVTOP_") || k.hasPrefix("__CF") || k == "XPC_SERVICE_NAME" { env[k] = nil }
        let envp = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        var fa: posix_spawn_file_actions_t?, attr: posix_spawnattr_t?
        posix_spawn_file_actions_init(&fa); posix_spawnattr_init(&attr)
        defer { posix_spawn_file_actions_destroy(&fa); posix_spawnattr_destroy(&attr) }
        posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&fa, fds[1], 1)
        posix_spawn_file_actions_adddup2(&fa, fds[1], 2)
        posix_spawn_file_actions_addchdir_np(&fa, dir)
        // Its own session, so stopping it stops everything it started too.
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var p: pid_t = 0
        lock.lock()
        let cancelledEarly = stopped
        let r = cancelledEarly ? -1 : posix_spawn(&p, shell, &fa, &attr, argv, envp)
        if r == 0 { pid = p }
        lock.unlock()
        close(fds[1])
        guard r == 0 else {
            close(fds[0])
            if !cancelledEarly { output("Couldn't start: \(String(cString: strerror(r)))") }
            return finish(started, command, status: nil, report: report)
        }
        // Read until the pipe closes, in whole lines.
        var pending = Data(), buf = [UInt8](repeating: 0, count: 65536)
        func emit(_ d: Data) {
            let s = LogText.clean(String(decoding: d, as: UTF8.self))
            lock.lock(); if lines.count < 200_000 { lines.append(s) }; lock.unlock()
            if let shown = TestParse.display(s, tool: plan.tool) { live.read(shown); output(shown) }
        }
        while true {
            let n = read(fds[0], &buf, buf.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { break }
            pending.append(contentsOf: buf[0..<n])
            while let nl = pending.firstIndex(of: 10) {
                emit(pending.subdata(in: pending.startIndex..<nl))
                pending.removeSubrange(pending.startIndex...nl)
            }
        }
        if !pending.isEmpty { emit(pending) }
        close(fds[0])
        var st: Int32 = 0
        while waitpid(p, &st, 0) == -1 && errno == EINTR {}
        let exited = (st & 0x7f) == 0
        return finish(started, command, status: exited ? (st >> 8) & 0xff : nil, report: report)
    }

    /// Stops it and everything it started.
    public func cancel() {
        lock.lock(); stopped = true; let p = pid; lock.unlock()
        guard p > 0 else { return }
        killpg(p, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { killpg(p, SIGKILL) }
    }
    public var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }

    private func finish(_ started: Date, _ command: String, status: Int32?, report path: String) -> TestResult {
        lock.lock(); let text = lines.joined(separator: "\n"); let stop = stopped; lock.unlock()
        let file = FileManager.default.contents(atPath: path)
        var report = stop ? nil : TestParse.report(tool: plan.tool, file: file, output: text, module: TestParse.goModule(dir))?.resolved(in: dir)
        // Only a run of earlier failures needs the passing tests' names, to merge with the run before.
        let filtered = plan.filters(only)
        if !filtered { report?.passedTests = nil }
        // Only when it agrees with the report: a layout that was misread isn't shown as fact.
        if let r = report, live.done == r.total, live.failed == r.failed, !live.suites.isEmpty { report?.suites = live.suites }
        return TestResult(root: root, folder: plan.folder, command: command, started: started, seconds: Date().timeIntervalSince(started),
                          status: stop ? nil : status, cancelled: stop, report: report, onlyFailed: filtered)
    }
}

// MARK: Reading results

public enum TestParse {
    /// The report from the runner's own file where it wrote one, else from its output.
    public static func report(tool: TestTool, file: Data?, output: String, module: String? = nil) -> TestReport? {
        if let file, !file.isEmpty {
            switch tool {
            case .jest: if let r = jest(file) { return r }
            case .rspec: if let r = rspec(file) { return r }
            default: if let r = junit(file, zeroBasedLines: tool == .pytest, pytest: tool == .pytest) { return r }
            }
        }
        switch tool {
        case .go: return goJSON(output, module: module)
        case .cargo: return cargo(output)
        case .swift: return swift(output)
        case .rails: return minitest(output)
        default: return counts(output)
        }
    }

    /// The line to show while it runs: Go's JSON events become the text they carry.
    public static func display(_ line: String, tool: TestTool) -> String? {
        guard tool == .go, line.hasPrefix("{"), let d = line.data(using: .utf8),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return line }
        guard j["Action"] as? String == "output" || j["Action"] as? String == "build-output", let o = j["Output"] as? String else { return nil }
        let t = o.hasSuffix("\n") ? String(o.dropLast()) : o
        return t
    }

    /// The module path in a go.mod, to turn package paths into folders.
    public static func goModule(_ dir: String) -> String? {
        guard let t = try? String(contentsOfFile: dir + "/go.mod", encoding: .utf8) else { return nil }
        return t.split(whereSeparator: \.isNewline).lazy.compactMap { l -> String? in
            let w = l.split(separator: " "); return w.count >= 2 && w[0] == "module" ? String(w[1]) : nil
        }.first
    }

    // MARK: JUnit XML (PHPUnit, Pest, Vitest, pytest)

    public static func junit(_ data: Data, zeroBasedLines: Bool = false, pytest: Bool = false) -> TestReport? {
        let p = JUnitReader()
        let x = XMLParser(data: data)
        x.delegate = p
        guard x.parse() || !p.cases.isEmpty, !p.cases.isEmpty || p.sawRoot else { return nil }
        var r = TestReport()
        for c in p.cases {
            switch c.state {
            case .passed: r.pass(suite: c.attrs["class"] ?? c.attrs["classname"] ?? "", name: c.attrs["name"] ?? "?")
            case .skipped: r.skipped += 1
            case .failed(let message, let text):
                r.failed += 1
                let suite = c.attrs["class"] ?? c.attrs["classname"] ?? ""
                let name = c.attrs["name"] ?? "?"
                // Pest writes "tests/Unit/CartTest.php::it adds items".
                var file = c.attrs["file"].map { $0.components(separatedBy: "::")[0] }, line = c.attrs["line"].flatMap(Int.init).map { zeroBasedLines ? $0 + 1 : $0 }
                // Vitest puts the test file in classname.
                if file == nil, let cn = c.attrs["classname"], cn.contains("/") || cn.contains(".") && cn.range(of: #"\.(t|j)sx?$|\.(vue|svelte|mjs|cjs|mts|cts)$"#, options: .regularExpression) != nil { file = cn }
                if let at = location(in: text, preferring: file) { file = at.file; line = at.line }
                let key: String
                if pytest, let f = c.attrs["file"] {
                    // The pytest node id: file, then the classes after the module's dotted path, then the test.
                    let module = (f as NSString).deletingPathExtension.replacingOccurrences(of: "/", with: ".")
                    let classes = suite.hasPrefix(module) ? suite.dropFirst(module.count).split(separator: ".").map(String.init) : []
                    key = ([f] + classes + [name]).joined(separator: "::")
                } else if name.contains(" > ") {
                    key = name.components(separatedBy: " > ").last ?? name
                } else {
                    key = name.components(separatedBy: " with data set ").first ?? name
                }
                r.failures.append(TestFailure(name: name, suite: suite, message: summary(message, text, header: [name, suite + "::" + name]),
                                              file: file, line: line, key: key))
            }
        }
        return r
    }

    /// The message to show: the runner's own short message, else the first lines of the failure text that aren't
    /// its name or a file path.
    static func summary(_ message: String?, _ text: String, header: [String]) -> String {
        if let m = message?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty { return String(m.prefix(600)) }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .map { l in
                // Pest writes the test's name straight in front of the message: "it adds itemsFailed asserting…".
                guard let h = header.first(where: { !$0.isEmpty && l.hasPrefix($0) && l.count > $0.count }) else { return l }
                return String(l.dropFirst(h.count)).trimmingCharacters(in: .whitespaces)
            }
            .filter { l in !l.isEmpty && !header.contains(l) && l.range(of: #"^(at |❯ )?\S+\.\w{1,5}:\d+"#, options: .regularExpression) == nil }
        return String(lines.prefix(4).joined(separator: "\n").prefix(600))
    }

    /// The best file:line in a failure's text: one in the test's own file, else the first outside dependencies.
    static func location(in text: String, preferring file: String?) -> (file: String, line: Int)? {
        guard let re = try? NSRegularExpression(pattern: #"((?:[A-Za-z]:)?[^\s'"()<>❯,]+\.[A-Za-z]{1,6}):(\d+)"#) else { return nil }
        let ns = text as NSString
        let all = re.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m -> (String, Int)? in
            var f = ns.substring(with: m.range(at: 1)); let l = Int(ns.substring(with: m.range(at: 2))) ?? 0
            if f.hasPrefix("file://") { f = String(f.dropFirst(7)) }
            if f.hasPrefix("./") { f = String(f.dropFirst(2)) }
            guard l > 0, !f.contains("://") else { return nil }
            return (f, l)
        }
        let deps = ["/vendor/", "/node_modules/", "vendor/", "node_modules/", "<frozen", "/lib/python", "site-packages"]
        if let want = file.map({ $0.hasPrefix("./") ? String($0.dropFirst(2)) : $0 }), let m = all.first(where: { $0.0.hasSuffix(want) || want.hasSuffix($0.0) }) { return m }
        return all.first { f in !deps.contains { f.0.contains($0) } }
    }

    final class JUnitReader: NSObject, XMLParserDelegate {
        enum State { case passed, skipped, failed(String?, String) }
        struct Case { var attrs: [String: String]; var state: State = .passed }
        var cases: [Case] = []
        var sawRoot = false
        private var current: Case?
        private var inFailure = false, message: String?, text = ""
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            switch name {
            case "testsuites", "testsuite": sawRoot = true
            case "testcase": current = Case(attrs: attributes)
            case "failure", "error":
                guard current != nil else { return }
                inFailure = true; text = ""
                if message == nil { message = attributes["message"] }
            case "skipped":
                if current != nil, case .passed = current!.state { current!.state = .skipped }
            default: break
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if inFailure { text += string } }
        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) { if inFailure { text += String(decoding: CDATABlock, as: UTF8.self) } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "failure", "error":
                guard current != nil else { return }
                inFailure = false
                if case .failed(let m, let t) = current!.state { current!.state = .failed(m, t + "\n" + text) }
                else { current!.state = .failed(message, text) }
            case "testcase":
                if let c = current { cases.append(c) }
                current = nil; message = nil
            default: break
            }
        }
    }

    // MARK: Jest JSON

    public static func jest(_ data: Data) -> TestReport? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let files = j["testResults"] as? [[String: Any]] else { return nil }
        var r = TestReport()
        for f in files {
            let path = f["name"] as? String ?? (f["testFilePath"] as? String ?? "")
            let tests = f["assertionResults"] as? [[String: Any]] ?? []
            if tests.isEmpty, f["status"] as? String == "failed" {
                // The file itself failed: a syntax error, a missing import.
                let msg = f["message"] as? String ?? ""
                let at = location(in: msg, preferring: path)
                r.failed += 1
                r.failures.append(TestFailure(name: (path as NSString).lastPathComponent, suite: path, message: summary(nil, msg, header: []),
                                              file: at?.file ?? path, line: at?.line, key: ""))
                continue
            }
            for t in tests {
                switch t["status"] as? String {
                case "passed": r.pass(suite: path, name: t["fullName"] as? String ?? t["title"] as? String ?? "?")
                case "failed":
                    r.failed += 1
                    let text = (t["failureMessages"] as? [String] ?? []).joined(separator: "\n")
                    let loc = t["location"] as? [String: Any]
                    let at = location(in: text, preferring: path)
                    let title = t["title"] as? String ?? "?"
                    r.failures.append(TestFailure(name: t["fullName"] as? String ?? title, suite: path,
                                                  message: summary(nil, text.components(separatedBy: "\n    at ").first ?? text, header: []),
                                                  file: at?.file ?? path, line: at?.line ?? (loc?["line"] as? Int), key: title))
                default: r.skipped += 1 // pending, skipped, todo, disabled
                }
            }
        }
        return r
    }

    // MARK: RSpec JSON

    public static func rspec(_ data: Data) -> TestReport? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let examples = j["examples"] as? [[String: Any]] else { return nil }
        var r = TestReport()
        for e in examples {
            switch e["status"] as? String {
            case "passed":
                let file = (e["file_path"] as? String).map { $0.hasPrefix("./") ? String($0.dropFirst(2)) : $0 }
                r.pass(suite: file ?? "", name: e["full_description"] as? String ?? e["description"] as? String ?? "?")
            case "failed":
                r.failed += 1
                let ex = e["exception"] as? [String: Any]
                let file = (e["file_path"] as? String).map { $0.hasPrefix("./") ? String($0.dropFirst(2)) : $0 }
                let trace = (ex?["backtrace"] as? [String] ?? []).joined(separator: "\n")
                let at = location(in: trace, preferring: file)
                let id = (e["id"] as? String).map { $0.hasPrefix("./") ? String($0.dropFirst(2)) : $0 }
                r.failures.append(TestFailure(name: e["full_description"] as? String ?? e["description"] as? String ?? "?", suite: file ?? "",
                                              message: ((ex?["message"] as? String) ?? (ex?["class"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                              file: at?.file ?? file, line: at?.line ?? (e["line_number"] as? Int),
                                              key: id ?? file.map { "\($0):\(e["line_number"] as? Int ?? 0)" } ?? ""))
            default: r.skipped += 1
            }
        }
        return r
    }

    // MARK: go test -json

    public static func goJSON(_ output: String, module: String?) -> TestReport? {
        struct T { var state = ""; var out: [String] = [] }
        var tests: [String: T] = [:], order: [String] = []
        var packageFailed = Set<String>(), loose: [String] = []
        var packageOut: [String: [String]] = [:]
        var any = false
        for raw in output.split(whereSeparator: \.isNewline) {
            guard raw.hasPrefix("{"), let d = raw.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
                if !raw.hasPrefix("$ ") { loose.append(String(raw)) }
                continue
            }
            any = true
            let pkg = j["Package"] as? String ?? (j["ImportPath"] as? String ?? "")
            let action = j["Action"] as? String ?? ""
            guard let name = j["Test"] as? String else {
                if action == "output" || action == "build-output", let o = j["Output"] as? String { packageOut[pkg, default: []].append(o) }
                if action == "fail" { packageFailed.insert(pkg) }
                continue
            }
            let k = pkg + "\t" + name
            if tests[k] == nil { tests[k] = T(); order.append(k) }
            switch action {
            case "output": tests[k]!.out.append(j["Output"] as? String ?? "")
            case "pass", "fail", "skip": tests[k]!.state = action
            default: break
            }
        }
        guard any else { return counts(output) }
        var r = TestReport()
        // A test with subtests is counted through them.
        var parents = Set<String>()
        for k in order { var p = k; while let slash = p.lastIndex(of: "/") { p = String(p[..<slash]); parents.insert(p) } }
        for k in order where !parents.contains(k) {
            let t = tests[k]!
            switch t.state {
            case "pass":
                let parts = k.split(separator: "\t", maxSplits: 1).map(String.init)
                r.pass(suite: parts[0], name: parts.count > 1 ? parts[1] : "")
            case "skip": r.skipped += 1
            case "fail":
                r.failed += 1
                let parts = k.split(separator: "\t", maxSplits: 1).map(String.init)
                let pkg = parts[0], name = parts.count > 1 ? parts[1] : ""
                let dir = module.flatMap { m in pkg == m ? "" : pkg.hasPrefix(m + "/") ? String(pkg.dropFirst(m.count + 1)) : nil }
                var file: String?, line: Int?, msg: [String] = []
                for o in t.out {
                    let l = o.trimmingCharacters(in: .newlines)
                    let s = l.trimmingCharacters(in: .whitespaces)
                    if s.hasPrefix("=== ") || s.hasPrefix("--- ") || s.isEmpty { continue }
                    if file == nil, let m = s.range(of: #"^[\w./-]+\.go:\d+: "#, options: .regularExpression) {
                        let loc = s[m].dropLast(2).split(separator: ":")
                        file = String(loc[0]); line = Int(loc[1])
                        msg.append(String(s[m.upperBound...]))
                    } else { msg.append(s) }
                }
                if let f = file, let dir, !f.contains("/") { file = dir.isEmpty ? f : dir + "/" + f }
                r.failures.append(TestFailure(name: name, suite: pkg, message: msg.prefix(4).joined(separator: "\n"), file: file, line: line,
                                              key: String(name.split(separator: "/").first ?? Substring(name))))
            default: break
            }
        }
        // A package that failed without a failing test didn't build.
        // Its compiler output is under "<package> [<package>.test]" (Go 1.24 and later) or printed as plain text (before).
        for pkg in packageFailed.sorted() where !r.failures.contains(where: { $0.suite == pkg }) {
            let out = packageOut.filter { $0.key == pkg || $0.key.hasPrefix(pkg + " [") }.sorted { $0.key > $1.key }.flatMap(\.value) + loose
            let lines = out.flatMap { $0.split(whereSeparator: \.isNewline) }.map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("FAIL") && $0 != "ok" }
            let at = location(in: lines.joined(separator: "\n"), preferring: nil)
            r.failed += 1
            r.failures.append(TestFailure(name: pkg, suite: pkg, message: lines.prefix(4).joined(separator: "\n"),
                                          file: at?.file, line: at?.line, key: ""))
        }
        return r
    }

    // MARK: cargo test

    public static func cargo(_ output: String) -> TestReport? {
        var r = TestReport(), any = false
        var block: (name: String, lines: [String])?
        var messages: [String: [String]] = [:]
        for raw in output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init) {
            if let m = raw.firstMatch(of: #/^test (.+) \.\.\. (ok|FAILED|ignored.*)$/#) {
                any = true
                switch m.2 { case "ok": r.pass(suite: "", name: String(m.1)); case "FAILED": r.failed += 1; r.failures.append(TestFailure(name: String(m.1), message: "", key: String(m.1))); default: r.skipped += 1 }
                continue
            }
            if let m = raw.firstMatch(of: #/^---- (.+) stdout ----$/#) {
                if let b = block { messages[b.name] = b.lines }
                block = (String(m.1), []); continue
            }
            if block != nil {
                if raw == "failures:" || raw.hasPrefix("test result:") { messages[block!.name] = block!.lines; block = nil } else { block!.lines.append(raw) }
            }
        }
        if let b = block { messages[b.name] = b.lines }
        guard any else { return nil }
        for i in r.failures.indices {
            let lines = messages[r.failures[i].name] ?? []
            var msg: [String] = []
            for l in lines where !l.hasPrefix("note: ") && !l.isEmpty {
                // thread 'x' panicked at src/lib.rs:12:9:   (newer)   or   panicked at 'msg', src/lib.rs:12:9   (older)
                if let m = l.firstMatch(of: #/panicked at (?:'(.*)', )?([^\s:]+):(\d+):\d+:?$/#) {
                    r.failures[i].file = String(m.2); r.failures[i].line = Int(m.3)
                    if let inline = m.1 { msg.append(String(inline)) }
                } else { msg.append(l.trimmingCharacters(in: .whitespaces)) }
            }
            r.failures[i].message = msg.prefix(4).joined(separator: "\n")
        }
        return r
    }

    // MARK: swift test (XCTest and Swift Testing)

    public static func swift(_ output: String) -> TestReport? {
        var r = TestReport(), any = false
        var issues: [String: (file: String, line: Int, message: String)] = [:]
        var failed: [String] = []
        for raw in output.split(whereSeparator: \.isNewline).map(String.init) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            // XCTest
            if let m = l.firstMatch(of: #/^Test Case '-\[(\S+) (\S+)\]' (passed|failed|skipped)/#) {
                any = true
                let name = "\(m.1)/\(m.2)"
                switch m.3 { case "passed": r.pass(suite: String(m.1), name: String(m.2)); case "skipped": r.skipped += 1; default: r.failed += 1; failed.append(name) }
                continue
            }
            if let m = l.firstMatch(of: #/^(\/.+\.swift):(\d+): error: -\[(\S+) (\S+)\] : (.*)$/#) {
                let name = "\(m.3)/\(m.4)"
                if issues[name] == nil { issues[name] = (String(m.1), Int(m.2) ?? 0, String(m.5)) }
                continue
            }
            // Swift Testing: "✔ Test add() passed after 0.001 seconds." and the issue lines before a failure.
            if let m = l.firstMatch(of: #/^\S+ Test (.+?) recorded an issue at ([^:]+):(\d+):\d+: (.*)$/#) {
                let name = String(m.1)
                if issues[name] == nil { issues[name] = (String(m.2), Int(m.3) ?? 0, String(m.4)) }
                continue
            }
            if let m = l.firstMatch(of: #/^\S+ Test (.+?) (passed|failed) after [\d.]+ seconds/#) {
                guard !m.1.hasPrefix("run with") else { continue }
                any = true
                if m.2 == "passed" {
                    let n = String(m.1)
                    r.pass(suite: "", name: n.hasPrefix("\"") && n.hasSuffix("\"") ? String(n.dropFirst().dropLast()) : n)
                } else { r.failed += 1; failed.append(String(m.1)) }
                continue
            }
            if let m = l.firstMatch(of: #/^\S+ Test (.+?) skipped/#), !m.1.hasPrefix("run with") { any = true; r.skipped += 1 }
        }
        guard any else { return nil }
        r.failures = failed.map { n in
            let i = issues[n]
            // "add()" and "\"Adds two numbers\"": the function name is what --filter matches.
            let display = n.hasPrefix("\"") && n.hasSuffix("\"") ? String(n.dropFirst().dropLast()) : n
            let suite = n.contains("/") ? String(n.split(separator: "/")[0]) : ""
            return TestFailure(name: n.contains("/") ? String(n.split(separator: "/")[1]) : display, suite: suite, message: i?.message ?? "",
                               file: i?.file, line: i?.line, key: n.hasPrefix("\"") ? "" : n)
        }
        return r
    }

    // MARK: Minitest (rails test)

    public static func minitest(_ output: String) -> TestReport? {
        let lines = output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        var r = TestReport(), counted = false
        var i = 0
        while i < lines.count {
            let l = lines[i].trimmingCharacters(in: .whitespaces)
            if let m = l.firstMatch(of: #/(\d+) runs, \d+ assertions, (\d+) failures, (\d+) errors, (\d+) skips/#) {
                counted = true
                let runs = Int(m.1)!, f = Int(m.2)!, e = Int(m.3)!, s = Int(m.4)!
                r.passed += runs - f - e - s; r.failed += f + e; r.skipped += s
            }
            if l == "Failure:" || l == "Error:", i + 1 < lines.count {
                let head = lines[i + 1].trimmingCharacters(in: .whitespaces)
                var f = TestFailure(name: head, message: "", key: "")
                if let m = head.firstMatch(of: #/^(\S+?)#(\S+) \[(.+?):(\d+)\]:?$/#) {
                    f.suite = String(m.1); f.name = String(m.2); f.file = String(m.3); f.line = Int(m.4)
                } else if let m = head.firstMatch(of: #/^(\S+?)#(\S+?):?$/#) { f.suite = String(m.1); f.name = String(m.2) }
                var msg: [String] = [], j = i + 2
                while j < lines.count, !lines[j].trimmingCharacters(in: .whitespaces).isEmpty {
                    let t = lines[j].trimmingCharacters(in: .whitespaces)
                    if f.file == nil, let m = t.firstMatch(of: #/^([^\s:]+_test\.rb):(\d+):in/#) { f.file = String(m.1); f.line = Int(m.2) }
                    else if t.firstMatch(of: #/^\S+\.rb:\d+:in/#) == nil { msg.append(t) }
                    j += 1
                }
                // Rails prints how to re-run it: "bin/rails test test/models/user_test.rb:6".
                while j < lines.count, lines[j].trimmingCharacters(in: .whitespaces).isEmpty { j += 1 }
                if j < lines.count, let m = lines[j].firstMatch(of: #/rails test (\S+:\d+)/#) { f.key = String(m.1); j += 1 }
                else if let file = f.file, let line = f.line { f.key = "\(file):\(line)" }
                f.message = msg.prefix(4).joined(separator: "\n")
                r.failures.append(f)
                i = j; continue
            }
            i += 1
        }
        guard counted || !r.failures.isEmpty else { return counts(output) }
        if !counted { r.failed = r.failures.count }
        return r
    }

    // MARK: Text summaries (when there's no report file)

    /// Counts from the summary line most runners print: PHPUnit, Pest, Vitest, Jest, pytest, unittest.
    public static func counts(_ output: String) -> TestReport? {
        var found: TestReport?
        func n(_ s: Substring, _ word: String) -> Int {
            guard let re = try? NSRegularExpression(pattern: "(\\d+) \(word)"), let m = re.firstMatch(in: String(s), range: NSRange(location: 0, length: s.utf16.count)) else { return 0 }
            return Int((String(s) as NSString).substring(with: m.range(at: 1))) ?? 0
        }
        var ran: Int?
        for raw in output.split(whereSeparator: \.isNewline) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            // PHPUnit: "OK (5 tests, 7 assertions)" / "Tests: 5, Assertions: 7, Failures: 1, Errors: 1, Skipped: 1."
            if let m = l.firstMatch(of: #/^OK \((\d+) tests?,/#) { found = TestReport(passed: Int(m.1)!); continue }
            if let m = l.firstMatch(of: #/^Tests: (\d+), Assertions/#) {
                func k(_ w: String) -> Int { (try? NSRegularExpression(pattern: w + #": (\d+)"#)).flatMap { $0.firstMatch(in: l, range: NSRange(location: 0, length: l.utf16.count)) }.flatMap { Int((l as NSString).substring(with: $0.range(at: 1))) } ?? 0 }
                let total = Int(m.1)!, failed = k("Failures") + k("Errors"), skipped = k("Skipped") + k("Incomplete")
                found = TestReport(passed: max(0, total - failed - skipped), failed: failed, skipped: skipped); continue
            }
            // Pest and Jest "Tests: 1 failed, 3 passed", Vitest "Tests  1 failed | 3 passed (4)".
            if l.hasPrefix("Tests:") || l.hasPrefix("Tests "), let rest = l.split(separator: " ", maxSplits: 1).last {
                let r = TestReport(passed: n(rest, "passed"), failed: n(rest, "failed"), skipped: n(rest, "skipped") + n(rest, "todo") + n(rest, "pending") + n(rest, "incomplete"))
                if r.total > 0 { found = r }
                continue
            }
            // pytest: "==== 1 failed, 2 passed, 1 skipped in 0.12s ===="
            if l.hasPrefix("="), l.range(of: #" in [\d.]+s"#, options: .regularExpression) != nil {
                let s = Substring(l)
                let r = TestReport(passed: n(s, "passed"), failed: n(s, "failed") + n(s, "errors?"), skipped: n(s, "skipped") + n(s, "xfailed"))
                if r.total > 0 { found = r }
                continue
            }
            // unittest: "Ran 5 tests in 0.010s" then "OK" or "FAILED (failures=1, errors=1, skipped=1)".
            if let m = l.firstMatch(of: #/^Ran (\d+) tests? in/#) { ran = Int(m.1); continue }
            if let total = ran, l.hasPrefix("OK") || l.hasPrefix("FAILED") {
                func k(_ w: String) -> Int { l.firstMatch(of: try! Regex("\(w)=(\\d+)")).flatMap { Int(String($0.output[1].substring ?? "")) } ?? 0 }
                let failed = k("failures") + k("errors"), skipped = k("skipped")
                found = TestReport(passed: max(0, total - failed - skipped), failed: failed, skipped: skipped); ran = nil
            }
        }
        return found
    }
}
