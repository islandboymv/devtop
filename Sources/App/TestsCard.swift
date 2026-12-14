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
    @Published private(set) var plans: [String: [TestPlan]] = [:]
    private var pending: [String: [String]] = [:]
    private var flushing = false

    /// The project's apps with tests, found again each time the tab opens (an override or a new app shows up).
    func load(_ root: String) async {
        if Demo.on { plans[root] = root == Demo.api ? [TestPlan(command: "php artisan test", tool: .artisan)] : []; return }
        plans[root] = await Task.detached { TestDetect.plans(root) }.value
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
        if Demo.on {
            Task {
                for l in ["$ php artisan test", "", "   PASS  Tests\\Unit\\PriceTest", "  ✓ rounds to two places", "   FAIL  Tests\\Feature\\CheckoutTest"] {
                    try? await Task.sleep(for: .milliseconds(250)); output[key, default: []].append(l)
                }
                running[key] = nil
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
        running[key] = nil
        guard !r.cancelled else { return }
        // Re-running only the failures keeps what the full run found for the rest.
        let keep = r.merged(after: results[key]?.report)
        results[key] = keep
        Task.detached { TestFile.save(keep) }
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
        let r = TestResult(root: Demo.api, folder: "", command: "php artisan test", started: Date().addingTimeInterval(-1800), seconds: 8.4, status: 1,
                           report: TestReport(passed: 46, failed: 2, skipped: 1, failures: f))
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
        let outputShown = job != nil || (showOutput[key] ?? (last.map { !$0.ok && $0.report == nil } ?? false))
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
                    Button(outputShown && job == nil ? "Hide Output" : "Show Output") { showOutput[key] = !outputShown }.disabled(job != nil || lines.isEmpty)
                    Button("Change Command…") { editing = p }
                    if p.custom { Button("Use Detected Command") { store.setCommand(nil, root: root, folder: p.folder) } }
                    Button("Copy Command") { Format.copy(p.command) }
                }
            }
            .controlSize(.small)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                summary(p, job: job, last: last)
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
                HStack(spacing: 6) { ProgressView().controlSize(.small); StatusTag("Running", .info) }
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

/// The run's output, following the end while it runs.
struct TestOutput: View {
    let lines: [String]
    let following: Bool
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                        Text(l.isEmpty ? " " : l).font(.caption.monospaced()).textSelection(.enabled).id(i)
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
