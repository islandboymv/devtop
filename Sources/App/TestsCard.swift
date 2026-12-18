import AppKit
import Engine
import SwiftUI

/// Runs projects' tests and keeps each app's last result, so the Tests tab and "At a glance" show it after a restart.
@MainActor final class TestStore: ObservableObject {
    static let shared = TestStore()
    /// App key (TestFile.key) → its last finished run.
    @Published private(set) var results: [String: TestResult] = Demo.on ? TestStore.demoResults : TestFile.results()
    /// App key → the output of the run going on now, or of the last one run while Devtop was open.
    @Published private(set) var output: [String: [String]] = [:]
    @Published private(set) var running: [String: TestJob] = [:]
    /// App key → what the run going on now has shown so far, and when it began.
    @Published private(set) var live: [String: (run: TestLive, since: Date)] = [:]
    @Published private(set) var plans: [String: [TestPlan]] = [:]
    private var pending: [String: [String]] = [:]
    private var flushing = false

    /// The project's apps with tests, found again each time the tab opens (an override or a new app shows up).
    func load(_ root: String) async {
        if Demo.on { plans[root] = root == Demo.api ? [TestPlan(command: "php artisan test", tool: .artisan)] : []; return }
        let ports = Set(StackFile.load().first { $0.root == root }?.parts.flatMap(\.ports) ?? [])
        plans[root] = await Task.detached { TestDetect.plans(root, ports: ports) }.value
    }

    func result(_ root: String, _ plan: TestPlan) -> TestResult? { results[TestFile.key(root, plan.folder)] }
    /// The last results of all the project's apps.
    func results(_ root: String) -> [TestResult] { results.values.filter { $0.root == root } }

    func setCommand(_ command: String?, root: String, folder: String) {
        guard !Demo.on else { return }
        TestFile.setCommand(command, root: root, folder: folder)
        Task { await load(root) }
    }

    func run(_ plan: TestPlan, root: String, onlyFailed: Bool = false) {
        let key = TestFile.key(root, plan.folder)
        guard running[key] == nil else { return }
        let only = onlyFailed ? (results[key]?.report?.failures ?? []) : []
        let job = TestJob(plan: plan, root: root, only: only)
        running[key] = job
        output[key] = []
        live[key] = (TestLive(tool: plan.tool), Date())
        if Demo.on {
            Task {
                for l in ["$ php artisan test", "", "   PASS  Tests\\Unit\\PriceTest", "  ✓ rounds to two places      0.01s", "", "   FAIL  Tests\\Feature\\CheckoutTest", "  ✓ empty cart is refused      0.04s", "  ⨯ coupon applies once      0.09s", "", "   PASS  Tests\\Feature\\LoginTest", "  ✓ signs in      0.12s", "  ✓ wrong password is refused      0.06s"] {
                    try? await Task.sleep(for: .milliseconds(250)); output[key, default: []].append(l); live[key]?.run.read(l)
                }
                running[key] = nil; live[key] = nil
                var r = TestStore.demoResults[key] ?? TestStore.demoResults.values.first!
                r.started = Date()
                results[key] = r
            }
            return
        }
        Task.detached {
            let r = job.run(extraPath: AgentCLI.loginPath) { line in
                Task { @MainActor in TestStore.shared.receive(key, line) }
            }
            await TestStore.shared.finished(key, r)
        }
    }
    private func finished(_ key: String, _ r: TestResult) {
        flush()
        running[key] = nil; live[key] = nil
        guard !r.cancelled else { return }
        // Re-running only the failures keeps what the full run found for the rest.
        let keep = r.merged(after: results[key]?.report)
        results[key] = keep
        Task.detached { TestFile.save(keep) }
        // A quick run watched on screen needs no card; a longer one, or one while you're elsewhere, says how it went.
        if keep.seconds >= 5 || !Notifier.inView {
            let name = (keep.root as NSString).lastPathComponent + (keep.folder.isEmpty ? "" : " · " + (keep.folder as NSString).lastPathComponent)
            let failed = keep.report?.failed ?? (keep.ok ? 0 : 1)
            Notifier.tests(project: name, root: keep.root, passed: keep.report?.passed ?? 0, failed: failed, took: keep.seconds)
        }
    }
    func cancel(_ root: String, _ plan: TestPlan) { running[TestFile.key(root, plan.folder)]?.cancel() }

    /// Lines arrive in bursts; they're shown a few times a second rather than one redraw each.
    private func receive(_ key: String, _ line: String) {
        pending[key, default: []].append(line)
        guard !flushing else { return }
        flushing = true
        Task { try? await Task.sleep(for: .milliseconds(150)); flush() }
    }
    private func flush() {
        flushing = false
        for (k, lines) in pending {
            var all = output[k, default: []] + lines
            if all.count > 3000 { all.removeFirst(all.count - 3000) }
            output[k] = all
            if var l = live[k] { for line in lines { l.run.read(line) }; live[k] = l }
        }
        pending = [:]
    }

    static var demoResults: [String: TestResult] {
        let f = [
            TestFailure(name: "test_coupon_applies_once", suite: "Tests\\Feature\\CheckoutTest", message: "Failed asserting that 90 matches expected 80.",
                        file: Demo.api + "/tests/Feature/CheckoutTest.php", line: 42, key: "test_coupon_applies_once"),
            TestFailure(name: "test_refund_emails_customer", suite: "Tests\\Feature\\RefundTest", message: "The expected [App\\Mail\\RefundIssued] mailable was not sent.",
                        file: Demo.api + "/tests/Feature/RefundTest.php", line: 27, key: "test_refund_emails_customer"),
        ]
        var report = TestReport(passed: 46, failed: 2, skipped: 1, failures: f)
        func suite(_ name: String, _ tests: [(String, TestCaseRun.State, Double)]) -> TestSuiteRun { .init(name: name, tests: tests.map { .init(name: $0.0, state: $0.1, seconds: $0.2) }) }
        report.suites = [
            suite("Tests\\Feature\\CheckoutTest", [("empty cart is refused", .passed, 0.04), ("coupon applies once", .failed, 0.09), ("tax is added per line", .passed, 0.21)]),
            suite("Tests\\Feature\\RefundTest", [("refund emails customer", .failed, 0.11), ("partial refund keeps the order open", .passed, 0.08)]),
            suite("Tests\\Feature\\LoginTest", [("signs in", .passed, 0.12), ("wrong password is refused", .passed, 0.06), ("signs in with a passkey", .skipped, 0)]),
            suite("Tests\\Unit\\PriceTest", [("rounds to two places", .passed, 0.01)]),
        ]
        let r = TestResult(root: Demo.api, folder: "", command: "php artisan test", started: Date().addingTimeInterval(-1800), seconds: 8.4, status: 1, report: report)
        return [Demo.api: r]
    }
}

/// The project's tests on its Tests tab: one card for each app that has them, with the last result, its failures
/// (opening in the editor) and the output while it runs.
struct TestsCard: View {
    let root: String
    let model: Model
    @ObservedObject var store = TestStore.shared
    @State private var editing: TestPlan?
    /// Output shown or hidden by hand, per app.
    @State private var showOutput: [String: Bool] = [:]
    /// The project's app folders, for a command set by hand.
    @State private var folders: [String] = [""]

    var body: some View {
        let plans = store.plans[root]
        Group {
            if let plans {
                if plans.isEmpty {
                    ProjectTabEmpty(symbol: "checkmark.seal", title: "No tests found",
                                    text: "Devtop looks for PHPUnit, Pest, Vitest, Jest, pytest, Go, Cargo, Swift, RSpec and Rails tests.") {
                        Button("Set Command…") { editing = TestPlan(command: "", custom: true) }.secondaryAction()
                    }
                } else {
                    VStack(alignment: .leading, spacing: Metrics.section) {
                        ForEach(plans) { p in card(p, many: plans.count > 1) }
                    }
                }
            } else {
                Loading(text: "Looking for tests…").frame(height: 120)
            }
        }
        .task(id: root) {
            await store.load(root)
            let r = root
            let parts = Demo.on ? [""] : await Task.detached { ProjectPart.read(r).map(\.folder) }.value
            folders = parts.isEmpty ? [""] : parts
        }
        .sheet(item: $editing) { p in
            TestCommandEditor(plan: p, root: root, folders: folders) { folder, command in store.setCommand(command, root: root, folder: folder) }
        }
    }

    @ViewBuilder private func card(_ p: TestPlan, many: Bool) -> some View {
        let key = TestFile.key(root, p.folder)
        let job = store.running[key], last = store.result(root, p)
        let lines = store.output[key] ?? []
        // Shown while it runs; afterwards on request, or by itself when a failed run left nothing else to go on.
        // A runner whose output says nothing about single tests still shows it while it runs.
        let quiet = job != nil && (store.live[key]?.run.done ?? 0) == 0 && lines.count > 3
        let outputShown = quiet || (showOutput[key] ?? (job == nil && (last.map { !$0.ok && $0.report == nil } ?? false)))
        SectionCard(title: many ? "Tests · \(p.folder.isEmpty ? "project" : p.folder)" : "Tests", detail: p.tool.name) {
            HStack(spacing: 6) {
                if job != nil {
                    ActionButton("Stop", symbol: "stop.fill", role: .destructive) { store.cancel(root, p) }
                } else {
                    if let failures = last?.report?.failures, !failures.isEmpty, p.filters(failures) {
                        ActionButton("Run Failed Again", symbol: "arrow.clockwise") { store.run(p, root: root, onlyFailed: true) }
                            .help("Runs only the \(failures.count == 1 ? "test" : "\(failures.count) tests") that failed last time")
                    }
                    ActionButton("Run Tests", symbol: "play.fill", role: .start) { store.run(p, root: root) }
                }
                MoreMenu {
                    Button(outputShown ? "Hide Output" : "Show Output") { showOutput[key] = !outputShown }.disabled(quiet || lines.isEmpty)
                    Button("Change Command…") { editing = p }
                    if p.custom { Button("Use Detected Command") { store.setCommand(nil, root: root, folder: p.folder) } }
                    Button("Copy Command") { Format.copy(p.command) }
                }
            }
            
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                summary(p, job: job, last: last)
                if let n = p.note, job == nil {
                    Notice(symbol: "exclamationmark.triangle", tone: .warning, title: "Uses the project's ports", text: n)
                        .padding(.horizontal, Metrics.cardPadding).padding(.bottom, 10)
                }
                if job != nil, let l = store.live[key]?.run { TestProgress(run: l, expected: expected(l, job: job, last: last)) }
                if let note = last?.note, job == nil {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, Metrics.cardPadding).padding(.bottom, 10)
                }
                if let failures = last?.report?.failures, !failures.isEmpty, job == nil {
                    RowDivider()
                    ColumnHeader(columns: [.init(title: "Failed test"), .init(title: "Where", width: 230)])
                    ForEach(Array(failures.prefix(100).enumerated()), id: \.offset) { i, f in
                        failureRow(f, last: i == min(failures.count, 100) - 1)
                    }
                    if failures.count > 100 {
                        Text("and \(failures.count - 100) more").font(.caption).foregroundStyle(.secondary).padding(Metrics.cardPadding)
                    }
                }
                // By file: while it runs, the ones that just finished; afterwards all, failed and slow ones first.
                if job != nil, let l = store.live[key]?.run, !l.suites.isEmpty {
                    TestSuiteList(suites: l.suites, running: true, root: root)
                } else if job == nil, let s = last?.report?.suites, !s.isEmpty {
                    TestSuiteList(suites: s, running: false, root: root)
                }
                if outputShown && !lines.isEmpty {
                    RowDivider()
                    TestOutput(lines: lines, following: job != nil)
                }
            }
        }
    }

    /// The state, counts and time of the run going on now or the last one.
    @ViewBuilder private func summary(_ p: TestPlan, job: TestJob?, last: TestResult?) -> some View {
        HStack(alignment: .center, spacing: 18) {
            if job != nil {
                HStack(spacing: 6) { Spinner(); StatusTag("Running", .info) }
                if let l = store.live[TestFile.key(root, p.folder)] {
                    if l.run.done > 0 {
                        KeyValue("Passed", "\(l.run.passed)", tint: l.run.passed > 0 ? Tone.good.color : nil)
                        KeyValue("Failed", "\(l.run.failed)", tint: l.run.failed > 0 ? Tone.critical.color : nil)
                        if l.run.skipped > 0 { KeyValue("Skipped", "\(l.run.skipped)") }
                    }
                    TimelineView(.periodic(from: l.since, by: 1)) { t in KeyValue("Time", "\(max(0, Int(t.date.timeIntervalSince(l.since))))s") }
                }
            } else if let last {
                StatusTag(status(last), last.ok ? .good : .critical)
                    .help(last.onlyFailed ? "Only the tests that failed before were run" : "")
                if let r = last.report {
                    KeyValue("Passed", "\(r.passed)", tint: r.passed > 0 ? Tone.good.color : nil)
                    KeyValue("Failed", "\(r.failed)", tint: r.failed > 0 ? Tone.critical.color : nil)
                    KeyValue("Skipped", "\(r.skipped)")
                }
                KeyValue("Took", last.took)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ran").font(.caption2).foregroundStyle(.secondary)
                    Text(last.started, format: .relative(presentation: .named)).font(.callout.weight(.medium))
                }
                .help(last.started.formatted(date: .abbreviated, time: .standard))
            } else {
                StatusTag("Not run yet", .neutral)
            }
            Spacer(minLength: 8)
            Text(p.command).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                .help(p.custom ? "Your command. Change it from the … menu." : "Found in \(p.folder.isEmpty ? "the project" : p.folder). Change it from the … menu.")
        }
        .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 12)
    }

    /// How many tests to expect: what the runner says, else as many as last time (a run of failures only: those).
    private func expected(_ l: TestLive, job: TestJob?, last: TestResult?) -> Int? {
        if let t = l.total { return t }
        if let only = job?.only, !only.isEmpty { return only.count }
        return last?.report.map(\.total)
    }

    private func status(_ r: TestResult) -> String {
        if let rep = r.report, rep.failed > 0 { return rep.failed == 1 ? "1 failed" : "\(rep.failed) failed" }
        if r.status == 0 { return r.onlyFailed ? "Fixed" : "Passed" }
        if r.status == nil { return "Didn't start" }
        return "Failed, exit \(r.status!)"
    }

    private func failureRow(_ f: TestFailure, last: Bool) -> some View {
        let open: (() -> Void)? = f.file.map { file in { Integrations.openFile(file, line: f.line ?? 1) } }
        return HoverRow(last: last, action: open) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: "xmark.octagon.fill").foregroundStyle(Color(nsColor: Tone.critical.color)).font(.caption)
                    Text(f.name).lineLimit(1).truncationMode(.middle)
                }
                .help(f.suite.isEmpty ? f.name : "\(f.shownSuite(in: root))\n\(f.name)")
                if !f.message.isEmpty {
                    Text(f.message).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if let loc = f.location(in: root) {
                    Text(loc).font(.caption.monospaced()).foregroundStyle(Color.accentColor).lineLimit(1).truncationMode(.head)
                        .help("Open in \(Integrations.editor?.name ?? "the editor")")
                } else {
                    Text("—").foregroundStyle(.tertiary)
                }
            }
            .frame(width: 230, alignment: .leading)
        }
    }
}

/// How far a run is, in one bar: passed, then failed, against the number expected.
struct TestProgress: View {
    let run: TestLive
    let expected: Int?
    var body: some View {
        // Tests may have been added since last time: the bar never claims to be done while it still runs.
        let total = Double(max(expected ?? 0, run.done + 1))
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                HStack(spacing: 0) {
                    Rectangle().fill(Color(nsColor: Tone.good.color)).frame(width: g.size.width * Double(run.passed + run.skipped) / total)
                    Rectangle().fill(Color(nsColor: Tone.critical.color)).frame(width: run.failed == 0 ? 0 : max(3, g.size.width * Double(run.failed) / total))
                }.clipShape(Capsule())
            }
        }
        .frame(height: 6).padding(.horizontal, Metrics.cardPadding).padding(.bottom, 12)
        .opacity(expected == nil ? 0 : 1)
        .animation(Motion.content, value: run.done)
        .help(expected.map { "\(run.done) of about \($0) tests, going by the last run" } ?? "")
        .accessibilityLabel(expected.map { "\(run.done) of about \($0) tests" } ?? "\(run.done) tests")
    }
}

/// A run's test files, each with its counts and time; a click shows its tests.
struct TestSuiteList: View {
    let suites: [TestSuiteRun]
    let running: Bool
    let root: String
    @State private var all = false
    @State private var open: Set<String> = []
    private static let few = 10

    /// While it runs: failed files first, then the latest. Afterwards: failed first, then the slowest.
    private var ordered: [TestSuiteRun] {
        let failed = suites.filter { $0.failed > 0 }, rest = suites.filter { $0.failed == 0 }
        return failed + (running ? rest.reversed() : rest.enumerated().sorted { ($1.element.seconds ?? 0, $0.offset) < ($0.element.seconds ?? 0, $1.offset) }.map(\.element))
    }
    var body: some View {
        let list = ordered, shown = Array(list.prefix(all && !running ? list.count : Self.few))
        VStack(spacing: 0) {
            RowDivider()
            ColumnHeader(columns: [.init(title: running ? "Just finished" : "Test files · \(suites.count)"), .init(title: "Tests", width: 120), .init(title: "Time", width: 70)])
            ForEach(shown) { s in
                let isOpen = open.contains(s.id) || (running && s.failed > 0)
                HoverRow(last: s.id == shown.last?.id && !isOpen && (running || list.count <= Self.few), action: s.tests.isEmpty ? nil : { if open.remove(s.id) == nil { open.insert(s.id) } }) {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(isOpen ? 90 : 0)).opacity(s.tests.isEmpty ? 0 : 1)
                        mark(s.failed > 0 ? .failed : s.total > 0 && s.passed == 0 ? .skipped : .passed)
                        name(s.name)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    counts(s).frame(width: 120, alignment: .leading)
                    Text(time(s.seconds)).font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
                }
                if isOpen { tests(s) }
            }
            if !running, list.count > Self.few { ShowAllButton(count: list.count, expanded: all) { all.toggle() } }
        }
    }

    private func tests(_ s: TestSuiteRun) -> some View {
        // While it runs only what failed; a file opened by hand shows everything.
        let list = running && !open.contains(s.id) ? s.tests.filter { $0.state == .failed } : s.tests
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(list.enumerated()), id: \.offset) { _, t in
                HStack(spacing: 8) {
                    mark(t.state)
                    Text(t.name).foregroundStyle(t.state == .passed ? .secondary : .primary).lineLimit(1).truncationMode(.middle).help(t.name)
                    Spacer(minLength: 8)
                    Text(time(t.seconds)).monospacedDigit().foregroundStyle(.tertiary).frame(width: 70, alignment: .leading)
                }.font(.callout)
            }
        }
        .padding(.leading, Metrics.cardPadding + 38).padding(.trailing, Metrics.cardPadding).padding(.vertical, 8)
        .overlay(alignment: .bottom) { RowDivider() }
    }
    private func mark(_ s: TestCaseRun.State) -> some View {
        let (symbol, tone): (String, Tone) = switch s { case .passed: ("checkmark.circle.fill", .good); case .failed: ("xmark.octagon.fill", .critical); case .skipped: ("minus.circle", .neutral) }
        return Image(systemName: symbol).font(.caption).foregroundStyle(Color(nsColor: tone.color)).frame(width: 14)
            .accessibilityLabel(s == .passed ? "Passed" : s == .failed ? "Failed" : "Skipped")
    }
    /// "SlipTest" with "Tests\Feature" after it: the part that tells them apart comes first.
    private func name(_ full: String) -> some View {
        let path = full.hasPrefix(root + "/") ? String(full.dropFirst(root.count + 1)) : full
        let cut = path.lastIndex { $0 == "\\" || $0 == "/" }
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(cut.map { String(path[path.index(after: $0)...]) } ?? path).lineLimit(1)
            if let cut { Text(String(path[..<cut])).font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head) }
        }.help(path)
    }
    private func counts(_ s: TestSuiteRun) -> some View {
        HStack(spacing: 8) {
            if s.failed > 0 { Text("\(s.failed) failed").foregroundStyle(Color(nsColor: Tone.critical.color)) }
            if s.passed > 0 { Text(s.failed > 0 ? "\(s.passed) ok" : "\(s.passed) passed").foregroundStyle(.secondary) }
            if s.skipped > 0, s.failed == 0 { Text("\(s.skipped) skipped").foregroundStyle(.tertiary) }
        }.font(.callout).monospacedDigit().lineLimit(1)
    }
    private func time(_ s: Double?) -> String {
        guard let s, s > 0 else { return "" }
        return s < 1 ? "\(max(1, Int((s * 1000).rounded()))) ms" : String(format: "%.1f s", s)
    }
}

/// The run's output, following the end while it runs.
struct TestOutput: View {
    let lines: [String]
    let following: Bool
    /// The runner's colours are off (they'd be escape codes here), so its marks are coloured again.
    private static func color(_ l: String) -> Color {
        let t = l.drop { $0 == " " }
        if let m = t.first, "⨯✕×✗✘".contains(m) { return Color(nsColor: Tone.critical.color) }
        if ["FAIL", "--- FAIL", "ERROR", "Error:"].contains(where: t.hasPrefix) { return Color(nsColor: Tone.critical.color) }
        if t.hasPrefix("PASS") || t.hasPrefix("--- PASS") || t.hasPrefix("ok ") { return Color(nsColor: Tone.good.color) }
        if t.hasPrefix("✓") || t.hasPrefix("✔") || t.hasPrefix("$ ") { return .secondary }
        return .primary
    }
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                        Text(l.isEmpty ? " " : l).font(.caption.monospaced()).foregroundStyle(Self.color(l)).textSelection(.enabled).id(i)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(10)
            }
            .frame(height: 240)
            .onChange(of: lines.count) { _, n in if following, n > 0 { proxy.scrollTo(n - 1, anchor: .bottom) } }
            .onAppear { if !lines.isEmpty { proxy.scrollTo(lines.count - 1, anchor: .bottom) } }
        }
    }
}

/// Setting the command that runs an app's tests.
struct TestCommandEditor: View {
    @State var plan: TestPlan
    let root: String
    let folders: [String]
    let save: (String, String?) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SheetFrame(title: "Test Command", symbol: "checkmark.seal",
                   subtitle: "Runs in a login shell in \((root as NSString).lastPathComponent)\(plan.folder.isEmpty ? "" : "/" + plan.folder), like Terminal.") {
            Form {
                TextField("Command", text: $plan.command, prompt: Text("vendor/bin/pest --parallel")).font(.body.monospaced())
                    .help("Devtop adds the flags for its report and for re-running failures when it knows the runner: PHPUnit, Pest, Vitest, Jest, pytest, Go, Cargo, Swift, RSpec or Rails")
                if folders.count > 1 {
                    LabeledContent("Folder") { MenuPicker(options: folders, selection: $plan.folder) { $0.isEmpty ? "Project folder" : $0 }.fixedSize() }
                }
                LabeledContent("Runner") { Text(TestTool.guess(plan.command).name).foregroundStyle(.secondary) }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden).frame(height: folders.count > 1 ? 170 : 130)
        } footer: {
            Button("Cancel") { dismiss() }.secondaryAction().keyboardShortcut(.cancelAction)
            Button("Save") { save(plan.folder, plan.command); dismiss() }.primaryAction().keyboardShortcut(.defaultAction)
                .disabled(plan.command.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .frame(width: 520)
        .settingsPage()
    }
}
