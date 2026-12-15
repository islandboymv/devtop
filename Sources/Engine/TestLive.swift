import Foundation

/// A test as a run's output shows it.
public struct TestCaseRun: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable { case passed, failed, skipped }
    public var name: String, state: State, seconds: Double?
    public init(name: String, state: State, seconds: Double? = nil) { self.name = name; self.state = state; self.seconds = seconds }
}

/// A test class, file or package, and what became of its tests.
public struct TestSuiteRun: Codable, Sendable, Equatable, Identifiable {
    public var name: String
    public var tests: [TestCaseRun]
    /// Counts the runner gave for the file without naming its tests (Vitest, pytest).
    public var counted: [Int]?
    /// The runner's own time for it, where it gives one.
    public var time: Double?
    public init(name: String, tests: [TestCaseRun] = [], counted: [Int]? = nil, time: Double? = nil) { self.name = name; self.tests = tests; self.counted = counted; self.time = time }
    public var id: String { name }
    private func count(_ i: Int, _ s: TestCaseRun.State) -> Int { counted.map { $0[i] } ?? tests.lazy.filter { $0.state == s }.count }
    public var passed: Int { count(0, .passed) }
    public var failed: Int { count(1, .failed) }
    public var skipped: Int { count(2, .skipped) }
    public var total: Int { passed + failed + skipped }
    public var seconds: Double? {
        if let time { return time }
        let t = tests.compactMap(\.seconds)
        return t.isEmpty ? nil : t.reduce(0, +)
    }
}

/// Follows a run's output line by line: which tests have finished and how, for showing progress before the runner
/// writes its report. Reads what Laravel, Pest, PHPUnit, Vitest, Jest, pytest, Go, Cargo, Swift, RSpec and Rails print;
/// anything else leaves it empty.
public struct TestLive: Sendable, Equatable {
    public let tool: TestTool
    public private(set) var suites: [TestSuiteRun] = []
    /// How many tests there are in all, once the runner says.
    public private(set) var total: Int?
    private var at: [String: Int] = [:]
    private var current: String?
    /// Finished tests whose package is named only after them (Go).
    private var unplaced: [TestCaseRun] = []
    private var dots = [0, 0, 0]
    private var over = false
    public init(tool: TestTool) { self.tool = tool }

    private func sum(_ i: Int, _ f: (TestSuiteRun) -> Int, _ s: TestCaseRun.State) -> Int {
        suites.reduce(0) { $0 + f($1) } + dots[i] + unplaced.lazy.filter { $0.state == s }.count
    }
    public var passed: Int { sum(0, \.passed, .passed) }
    public var failed: Int { sum(1, \.failed, .failed) }
    public var skipped: Int { sum(2, \.skipped, .skipped) }
    public var done: Int { passed + failed + skipped }
    /// Failed tests by name, in the order they came.
    public var failures: [(suite: String, name: String)] { suites.filter { $0.failed > 0 }.flatMap { s in s.tests.filter { $0.state == .failed }.map { (s.name, $0.name) } } }

    public mutating func read(_ line: String) {
        guard !over, !line.isEmpty else { return }
        switch tool {
        case .artisan, .pest, .phpunit: collision(line)
        case .vitest: vitest(line)
        case .jest: jest(line)
        case .pytest: pytest(line)
        case .go: go(line)
        case .cargo: cargo(line)
        case .swift: swift(line)
        case .rspec, .rails: dotted(line)
        case .npm, .other: if line.contains("✓") || line.contains("✕") || line.contains("×") || line.hasPrefix("PASS ") || line.hasPrefix("FAIL ") { line.hasPrefix(" ") ? vitest(line) : jest(line) }
        }
    }

    // MARK: Keeping

    private mutating func open(_ name: String) -> Int {
        current = name
        if let i = at[name] { return i }
        at[name] = suites.count
        suites.append(TestSuiteRun(name: name))
        return suites.count - 1
    }
    private mutating func add(_ name: String, _ state: TestCaseRun.State, _ seconds: Double?, in suite: String? = nil) {
        guard let s = suite ?? current else { unplaced.append(.init(name: name, state: state, seconds: seconds)); return }
        let i = open(s)
        suites[i].tests.append(.init(name: name, state: state, seconds: seconds))
    }

    // MARK: Reading

    /// "0.07s", "12ms", "(1.2 s)" at the end of a line, and the line without it.
    static func timed(_ s: String) -> (String, Double?) {
        guard let m = s.firstMatch(of: #/\s*\(?(\d+(?:\.\d+)?)\s?(ms|s)\)?\s*$/#), let n = Double(m.1) else { return (s.trimmingCharacters(in: .whitespaces), nil) }
        return (String(s[..<m.range.lowerBound]).trimmingCharacters(in: .whitespaces), m.2 == "ms" ? n / 1000 : n)
    }
    private static func state(_ mark: Character) -> TestCaseRun.State? {
        switch mark {
        case "✓", "✔", "√", "!": .passed // "!" is a warning or a risky test: it ran and didn't fail
        case "⨯", "✕", "×", "✗", "✘": .failed
        case "-", "↓", "…", "○", "✎", "↩": .skipped
        default: nil
        }
    }

    private mutating func collision(_ line: String) {
        if let m = line.wholeMatch(of: #/\s+(PASS|FAIL|WARN|TODO|DEPR|RISKY|NOTI)\s+(\S.*)/#) { _ = open(String(m.2).trimmingCharacters(in: .whitespaces)); return }
        // What went wrong is told after the tests, and may quote anything.
        if line.hasPrefix("  ───") || line.hasPrefix("  Tests: ") || line.hasPrefix("  FAILED ") || line.hasPrefix("   FAILED ") { over = true; return }
        if current != nil, line.hasPrefix("  "), line.count > 4 {
            let t = line.dropFirst(2)
            if let mark = t.first, t.dropFirst().first == " ", let st = Self.state(mark) {
                let (rest, s) = Self.timed(String(t.dropFirst(2)))
                add(rest.replacing(#/\s*\.{3,}$/#, with: ""), st, s)
            }
            return
        }
        dotted(line)
    }

    private mutating func vitest(_ line: String) {
        if line.hasPrefix("⎯") || line.contains("Failed Tests") { over = true; return }
        // " ✓ |web| src/cart.test.ts (3 tests | 1 failed | 1 skipped) 12ms"
        if let m = line.wholeMatch(of: #/\s?[✓❯×↓]\s+(?:\|[^|]+\|\s+)?(\S.*?)\s+\((\d+) tests?((?:\s*\|\s*\d+ \w+)*)\)(.*)/#) {
            let n = Int(m.2) ?? 0
            func c(_ w: String) -> Int { (try? Regex("(\\d+) \(w)")).flatMap { String(m.3).firstMatch(of: $0) }.flatMap { $0.output[1].substring }.flatMap { Int($0) } ?? 0 }
            let f = c("failed"), s = c("skipped") + c("todo"), i = open(String(m.1))
            suites[i].counted = [max(0, n - f - s), f, s]
            suites[i].time = Self.timed(String(m.4)).1
            return
        }
        let t = line.drop { $0 == " " }
        guard line.hasPrefix("   "), current != nil, let mark = t.first, t.dropFirst().first == " ", let st = Self.state(mark) else { return }
        let (name, s) = Self.timed(String(t.dropFirst(2)))
        add(name, st, s)
    }

    private mutating func jest(_ line: String) {
        if let m = line.wholeMatch(of: #/(PASS|FAIL)\s+(\S.*)/#) {
            let (name, s) = Self.timed(String(m.2))
            let i = open(name)
            suites[i].time = s
            return
        }
        if line.hasPrefix("Test Suites:") || line.hasPrefix("Summary of all failing") { over = true; return }
        let t = line.drop { $0 == " " }
        if t.hasPrefix("●") { current = nil; return } // a failure's details, until the next file
        guard line.hasPrefix("  "), current != nil, let mark = t.first, t.dropFirst().first == " ", mark != "-", let st = Self.state(mark) else { return }
        let (name, s) = Self.timed(String(t.dropFirst(2)))
        add(name.replacing(#/^(skipped|todo) /#, with: ""), st, s)
    }

    private mutating func pytest(_ line: String) {
        if line.hasPrefix("="), line.contains(" FAILURES ") || line.contains(" ERRORS ") || line.contains(" short test summary") || line.contains(" passed") || line.contains(" failed") { over = true; return }
        if let m = line.firstMatch(of: #/^collected (\d+) items?/#) { total = Int(m.1); return }
        if let m = line.wholeMatch(of: #/(\S+?)::(\S.*?) (PASSED|FAILED|ERROR|SKIPPED|XFAIL|XPASS)\b.*/#) {
            add(String(m.2), m.3 == "PASSED" || m.3 == "XPASS" ? .passed : m.3 == "FAILED" || m.3 == "ERROR" ? .failed : .skipped, nil, in: String(m.1)); return
        }
        guard let m = line.wholeMatch(of: #/(\S+\.py )?([.FEsxX]+)\s*(?:\[\s*\d+%\])?\s*/#) else { return }
        if let f = m.1 { _ = open(f.trimmingCharacters(in: .whitespaces)) }
        guard let c = current else { return }
        let i = open(c), old = suites[i].counted ?? [0, 0, 0]
        let p = m.2.filter { $0 == "." || $0 == "X" }.count, f = m.2.filter { $0 == "F" || $0 == "E" }.count
        suites[i].counted = [old[0] + p, old[1] + f, old[2] + m.2.count - p - f]
    }

    private mutating func go(_ line: String) {
        if let m = line.wholeMatch(of: #/--- (PASS|FAIL|SKIP): (\S+) \((\d+(?:\.\d+)?)s\)/#) {
            unplaced.append(.init(name: String(m.2), state: m.1 == "PASS" ? .passed : m.1 == "FAIL" ? .failed : .skipped, seconds: Double(m.3)))
        } else if let m = line.wholeMatch(of: #/(ok  |FAIL)\s+(\S+)\s+(?:(\d+(?:\.\d+)?)s|\(cached\)).*/#), !unplaced.isEmpty {
            let i = open(String(m.2))
            suites[i].tests += unplaced; suites[i].time = m.3.flatMap { Double($0) }
            unplaced = []
        }
    }

    private mutating func cargo(_ line: String) {
        if let m = line.wholeMatch(of: #/running (\d+) tests?/#) { total = (total ?? 0) + (Int(m.1) ?? 0) }
        guard let m = line.wholeMatch(of: #/test (\S.*?) \.\.\. (ok|FAILED|ignored).*/#) else { return }
        let path = String(m.1).components(separatedBy: "::")
        add(path.last!, m.2 == "ok" ? .passed : m.2 == "FAILED" ? .failed : .skipped, nil, in: path.count > 1 ? path.dropLast().joined(separator: "::") : "tests")
    }

    private mutating func swift(_ line: String) {
        if let m = line.wholeMatch(of: #/Test Case '(?:-\[)?(\S+?)[ .](\w+)\]?' (passed|failed|skipped) \((\d+\.\d+) seconds\)\.?/#) {
            add(String(m.2), m.3 == "passed" ? .passed : m.3 == "failed" ? .failed : .skipped, Double(m.4), in: String(m.1))
        } else if let m = line.wholeMatch(of: #/\S+\s+Test (?!run )(\S.*?) (passed|failed|skipped)(?: after (\d+\.\d+) seconds)?.*/#) {
            add(m.1.trimmingCharacters(in: CharacterSet(charactersIn: "\"")), m.2 == "passed" ? .passed : m.2 == "failed" ? .failed : .skipped, m.3.flatMap { Double($0) }, in: "Swift Testing")
        }
    }

    /// A line of nothing but progress marks: "..F.S  61 / 120 ( 50%)".
    private mutating func dotted(_ line: String) {
        if line.hasPrefix("Failures:") || line.hasPrefix("There w") || line.hasPrefix("Finished in") { over = true; return }
        guard let m = line.wholeMatch(of: #/\s*([.FEWRISNDP*]+)\s*(?:(\d+) \/ (\d+) \(\s*\d+%\))?\s*/#), m.1.count > 1 || m.3 != nil || m.1 == "." else { return }
        if let t = m.3 { total = Int(t) }
        let f = m.1.filter { $0 == "F" || $0 == "E" }.count, s = m.1.filter { $0 == "S" || $0 == "I" || $0 == "*" }.count
        dots[0] += m.1.count - f - s; dots[1] += f; dots[2] += s
    }
}

extension TestReport {
    /// This full run's tests with a later run of some of them written over it.
    static func overlay(_ full: [TestSuiteRun]?, _ now: [TestSuiteRun]?) -> [TestSuiteRun]? {
        guard var out = full, let now else { return full }
        for s in now where s.counted == nil {
            guard let i = out.firstIndex(where: { $0.name == s.name }), out[i].counted == nil else { continue }
            for t in s.tests where t.state != .skipped {
                if let j = out[i].tests.firstIndex(where: { $0.name == t.name }) { out[i].tests[j] = t }
            }
        }
        return out
    }
}
