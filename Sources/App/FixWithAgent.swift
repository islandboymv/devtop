import AppKit
import Engine
import SwiftUI

/// A problem handed to a coding agent: what Devtop knows about it, for the sheet that asks how to go on.
struct FixRequest: Identifiable {
    let id = UUID()
    var context: AgentFix.Context
}

/// Runs coding agents on problems and keeps every run: its steps, what it changed, and a way to undo it.
@MainActor final class FixStore: ObservableObject {
    static let shared = FixStore()
    @Published private(set) var runs: [FixRun] = FixRuns.load().map { var r = $0; if r.status == .running { r.status = .stopped }; return r }
    private var processes: [String: Process] = [:]
    @AppStorage("fixAgent") var preferred = ""

    var running: [FixRun] { runs.filter { $0.status == .running } }
    func run(_ id: String) -> FixRun? { runs.first { $0.id == id } }

    /// Starts an agent on the problem and returns the run's id.
    func start(_ c: AgentFix.Context, agent: AgentCLI, binary: String) -> String {
        preferred = agent.rawValue
        var r = FixRun(root: c.root, project: c.project, part: c.part, agent: agent, problem: c.problem?.isEmpty == false ? c.problem! : c.finding ?? "It stopped")
        r.steps = [.init(.check, "Saving your work first")]
        runs.insert(r, at: 0)
        let id = r.id
        if Demo.on { demo(id); return id }
        let prompt = AgentFix.prompt(c), devtop = Bundle.main.bundlePath + "/Contents/Helpers/devtop"
        Task.detached {
            let before = AgentFix.snapshot(c.root, id: id + "-before")
            await MainActor.run { self.update(id) { $0.before = before; $0.steps = [.init(.check, before.commit == nil ? "Kept a copy of the .env files (not a git repository)" : "Saved your work")] } }
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: binary)
            p.arguments = agent.arguments(prompt: prompt, devtop: FileManager.default.isExecutableFile(atPath: devtop) ? devtop : nil)
            p.currentDirectoryURL = URL(fileURLWithPath: c.folder)
            var env = ProcessInfo.processInfo.environment
            if let path = AgentCLI.loginPath { env["PATH"] = path }
            p.environment = env
            p.standardOutput = out; p.standardError = out; p.standardInput = FileHandle.nullDevice
            let buffer = LineBuffer()
            let root = c.root
            out.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                guard !d.isEmpty else { return }
                for line in buffer.add(d) {
                    let (step, result) = AgentFix.read(line, agent: agent, root: root)
                    if step == nil && result == nil { continue }
                    Task { @MainActor in self.update(id) { r in
                        if let step, r.steps.last != step { r.steps.append(step) }
                        if let result { r.summary = result }
                    } }
                }
            }
            p.terminationHandler = { p in
                out.fileHandleForReading.readabilityHandler = nil
                let after = AgentFix.snapshot(root, id: id + "-after")
                let ok = p.terminationStatus == 0
                Task { @MainActor in
                    self.processes[id] = nil
                    self.update(id) { r in
                        r.after = after
                        if let b = r.before { r.changes = AgentFix.changes(root, from: b, to: after) }
                        r.ended = Date()
                        if r.status == .running { r.status = ok ? .done : .failed }
                        if r.summary == nil { r.summary = r.steps.last(where: { $0.kind == .say })?.text }
                    }
                    self.persist()
                    self.notify(id)
                }
            }
            do { try p.run() } catch {
                await MainActor.run { self.update(id) { $0.status = .failed; $0.ended = Date(); $0.summary = "Couldn't start \(agent.name): \(error.localizedDescription)" }; self.persist() }
                return
            }
            await MainActor.run { self.processes[id] = p }
        }
        return id
    }

    func stop(_ id: String) {
        update(id) { $0.status = .stopped }
        processes[id]?.interrupt()
        let p = processes[id]
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if p?.isRunning == true { p?.terminate() } }
    }

    func undo(_ id: String) throws {
        guard let r = run(id), let before = r.before, let after = r.after else { return }
        if !Demo.on { try AgentFix.undo(r.root, before: before, after: after) }
        update(id) { $0.status = .undone }
        persist()
    }

    func forget(_ id: String) { runs.removeAll { $0.id == id }; persist() }

    private func update(_ id: String, _ change: (inout FixRun) -> Void) {
        guard let i = runs.firstIndex(where: { $0.id == id }) else { return }
        change(&runs[i])
    }
    private func persist() { let r = runs; Task.detached { FixRuns.save(r) } }

    /// A notice when a run ends while its sheet is closed.
    private func notify(_ id: String) {
        guard let r = run(id), !NSApp.isActive else { return }
        let n = r.status == .done ? "\(r.project): \(r.changes.count) \(r.changes.count == 1 ? "file" : "files") changed" : "\(r.project): the fix didn't finish"
        Notifier.post(title: r.status == .done ? "Fix finished" : "Fix stopped", body: n, kind: "agent")
    }

    private func demo(_ id: String) {
        let steps: [AgentFix.Step] = [.init(.check, "Saved your work"), .init(.read, "Read .env"), .init(.read, "Read config/database.php"),
                                      .init(.run, "Ran php artisan migrate:status"), .init(.edit, "Edited .env"), .init(.check, "Devtop: start project · api"),
                                      .init(.check, "Devtop: read logs · api")]
        Task { @MainActor in
            for s in steps.dropFirst() { try? await Task.sleep(for: .milliseconds(700)); update(id) { $0.steps.append(s) } }
            update(id) { r in
                r.status = .done; r.ended = Date()
                r.summary = "DB_PORT in .env pointed at 3307, but MySQL listens on 3306. I set it to 3306 and the API now starts and answers on :8100."
                r.changes = [.init(path: ".env", kind: .modified, added: 1, removed: 1)]
            }
        }
    }
}

/// Bytes from a pipe, handed back a whole line at a time.
final class LineBuffer: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    func add(_ d: Data) -> [String] {
        lock.lock(); defer { lock.unlock() }
        data.append(d)
        var lines: [String] = []
        while let nl = data.firstIndex(of: 0x0A) {
            lines.append(String(decoding: data[data.startIndex..<nl], as: UTF8.self))
            data.removeSubrange(data.startIndex...nl)
        }
        return lines
    }
}

// MARK: - The sheet

struct FixSheet: View {
    let request: FixRequest
    @ObservedObject var store = FixStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var problem = ""
    @State private var agent: AgentCLI = .claude
    @State private var agents: [(AgentCLI, String)]? = nil
    @State private var runID: String?
    @State private var shown: String?   // the file whose change is open
    @State private var undoError: String?

    private var c: AgentFix.Context { request.context }
    private var title: String { c.part.map { "Fix \($0)" } ?? "Fix \(c.project)" }

    var body: some View {
        Group {
            if let id = runID, let r = store.run(id) { progress(r) } else { setup }
        }
        .frame(width: 620)
        .task {
            let found = Demo.on ? [(AgentCLI.claude, "/usr/local/bin/claude"), (.codex, "/usr/local/bin/codex")] : await Task.detached { AgentCLI.installed }.value
            agents = found
            agent = found.first { $0.0.rawValue == store.preferred }?.0 ?? found.first?.0 ?? .claude
        }
    }

    private var setup: some View {
        SheetFrame(title: title, symbol: "wrench.and.screwdriver",
                   subtitle: "Your coding agent works out why and fixes it in \(c.project). Devtop saves your work first, .env files included, so every change can be undone in one click.") {
            VStack(alignment: .leading, spacing: 12) {
                if c.finding != nil || !c.output.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        if let f = c.finding {
                            Label(f, systemImage: "lightbulb").font(.callout).foregroundStyle(.primary)
                        }
                        if !c.output.isEmpty {
                            ScrollView {
                                Text(c.output.suffix(12).joined(separator: "\n")).font(.caption.monospaced()).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                            }.frame(maxHeight: 120)
                        }
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).contentPanel(cornerRadius: 10)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(c.part == nil ? "What's wrong?" : "Anything to add? (optional)").font(.callout.weight(.medium))
                    TextEditor(text: $problem).font(.body).frame(height: 64).scrollContentBackground(.hidden)
                        .padding(6).modifier(ControlBox(radius: Metrics.controlRadius))
                }
                agentRow
            }
        } footer: {
            Button("Cancel") { dismiss() }.secondaryAction().keyboardShortcut(.cancelAction)
            Button("Start Fix") { begin() }.primaryAction().keyboardShortcut(.defaultAction)
                .disabled(agents?.isEmpty != false || c.part == nil && problem.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    @ViewBuilder private var agentRow: some View {
        if let agents {
            if agents.isEmpty {
                Label("No coding agent found. Install Claude Code, Codex, Gemini CLI or OpenCode, then try again.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(Color(nsColor: Tone.warning.color))
            } else {
                HStack(spacing: 8) {
                    Text("Agent").foregroundStyle(.secondary)
                    MenuPicker(options: agents.map(\.0), selection: $agent) { $0.name }.fixedSize()
                    Spacer()
                    Image(systemName: "info.circle").foregroundStyle(.tertiary)
                        .help("It may read and edit files in the project and run its package managers and framework commands (composer, npm, php artisan…). It can't commit or push. Devtop's tools let it restart the project and read its logs.")
                }.font(.callout)
            }
        } else { ProgressView().controlSize(.small) }
    }

    private func begin() {
        guard let bin = agents?.first(where: { $0.0 == agent })?.1 else { return }
        var ctx = c; if !problem.isEmpty { ctx.problem = problem }
        runID = store.start(ctx, agent: agent, binary: bin)
    }

    private func progress(_ r: FixRun) -> some View {
        SheetFrame(title: title, symbol: "wrench.and.screwdriver", subtitle: subtitle(r)) {
            VStack(alignment: .leading, spacing: 12) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(r.steps.enumerated()), id: \.offset) { i, s in
                                StepLine(step: s, current: r.status == .running && i == r.steps.count - 1).id(i)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    }
                    .frame(height: r.status == .running ? 260 : 150)
                    .contentPanel(cornerRadius: 10)
                    .onChange(of: r.steps.count) { _, n in withAnimation { proxy.scrollTo(n - 1, anchor: .bottom) } }
                }
                if r.status != .running {
                    if let s = r.summary { Text(s).font(.callout).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                    ChangesList(run: r, shown: $shown)
                    if let e = undoError { Text(e).font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)) }
                }
            }
        } footer: {
            if r.status == .running {
                Text(r.started, style: .timer).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button("Stop") { store.stop(r.id) }.destructiveAction()
                Button("Hide") { dismiss() }.secondaryAction().help("It keeps working. Find it on Agents › Fixes.")
            } else {
                if !r.changes.isEmpty && r.status != .undone {
                    Button("Undo Changes") { do { try store.undo(r.id) } catch { undoError = error.localizedDescription } }.destructiveAction()
                }
                Spacer()
                Button(r.changes.isEmpty || r.status == .undone ? "Done" : "Keep Changes") { dismiss() }.primaryAction().keyboardShortcut(.defaultAction)
            }
        }
    }

    private func subtitle(_ r: FixRun) -> String {
        switch r.status {
        case .running: "\(r.agent.name) is working in \(r.project)."
        case .done: r.changes.isEmpty ? "\(r.agent.name) finished without changing any file." : "\(r.agent.name) finished. Check what it changed."
        case .failed: "\(r.agent.name) stopped with an error."
        case .stopped: "You stopped it." + (r.changes.isEmpty ? "" : " These changes were made before it stopped.")
        case .undone: "Every change was undone."
        }
    }
}

private struct StepLine: View {
    let step: AgentFix.Step, current: Bool
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Group {
                if current { ProgressView().controlSize(.mini) }
                else { Image(systemName: symbol).foregroundStyle(tint) }
            }.frame(width: 14)
            Text(step.text).font(step.kind == .say ? .callout : .callout.monospaced())
                .foregroundStyle(step.kind == .say ? .primary : .secondary).lineLimit(step.kind == .say ? 4 : 1).truncationMode(.middle)
        }
    }
    private var symbol: String {
        switch step.kind { case .read: "doc.text"; case .edit: "pencil"; case .run: "terminal"; case .check: "checkmark.circle"; case .say: "text.bubble"; case .error: "exclamationmark.octagon" }
    }
    private var tint: Color {
        switch step.kind { case .edit: Color(nsColor: Tone.warning.color); case .check: Color(nsColor: Tone.good.color); case .error: Color(nsColor: Tone.critical.color); default: .secondary }
    }
}

/// The files a run changed, each opening to its diff.
struct ChangesList: View {
    let run: FixRun
    @Binding var shown: String?
    var body: some View {
        if !run.changes.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(run.changes.enumerated()), id: \.element.id) { i, c in
                    HoverRow(selected: shown == c.path, last: i == run.changes.count - 1 && shown != c.path, action: { shown = shown == c.path ? nil : c.path }) {
                        Image(systemName: c.kind == .added ? "plus.square" : c.kind == .deleted ? "minus.square" : "square.and.pencil")
                            .foregroundStyle(.secondary)
                        Text(c.path).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text("+\(c.added)").font(.caption.monospacedDigit()).foregroundStyle(Color(nsColor: Tone.good.color))
                        Text("−\(c.removed)").font(.caption.monospacedDigit()).foregroundStyle(Color(nsColor: Tone.critical.color))
                        Image(systemName: shown == c.path ? "chevron.down" : "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    if shown == c.path { DiffText(run: run, path: c.path); if i < run.changes.count - 1 { RowDivider() } }
                }
            }
            .contentPanel(cornerRadius: 10)
        }
    }
}

private struct DiffText: View {
    let run: FixRun, path: String
    @State private var text: String?
    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array((text ?? "").split(separator: "\n", omittingEmptySubsequences: false).enumerated()), id: \.offset) { _, l in
                    Text(String(l)).font(.caption.monospaced())
                        .foregroundStyle(l.hasPrefix("+") && !l.hasPrefix("+++") ? Color(nsColor: Tone.good.color) : l.hasPrefix("-") && !l.hasPrefix("---") ? Color(nsColor: Tone.critical.color) : l.hasPrefix("@@") ? Color.accentColor : .secondary)
                        .fixedSize()
                }
            }.padding(10)
        }
        .frame(height: 180)
        .background(Color.primary.opacity(0.03))
        .task {
            guard let b = run.before, let a = run.after else { text = Demo.on ? "-DB_PORT=…\n+DB_PORT=…" : ""; return }
            let root = run.root, path = path
            text = await Task.detached { AgentFix.diff(root, from: b, to: a, path: path) }.value
        }
    }
}

// MARK: - On Agents

/// Recent fixes on the Agents screen: running ones first, each opening its sheet again.
struct FixesList: View {
    @ObservedObject var store = FixStore.shared
    @State private var open: FixRun?
    var body: some View {
        if !store.runs.isEmpty {
            SectionCard("Fixes", detail: "\(store.runs.count)") {
                VStack(spacing: 0) {
                    ForEach(Array(store.runs.prefix(8).enumerated()), id: \.element.id) { i, r in
                        HoverRow(last: i == min(store.runs.count, 8) - 1, action: { open = r }) {
                            status(r).frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.part.map { "\(r.project) · \($0)" } ?? r.project)
                                Text(r.summary ?? r.problem).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if !r.changes.isEmpty { Text("\(r.changes.count) \(r.changes.count == 1 ? "file" : "files")").font(.caption).foregroundStyle(.secondary) }
                            Text(r.agent.name).font(.caption).foregroundStyle(.secondary)
                            Text(r.started, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.tertiary).frame(width: 90, alignment: .trailing)
                        }
                    }
                }
            }
            .sheet(item: $open) { r in FixSheetForRun(run: r) }
        }
    }
    @ViewBuilder private func status(_ r: FixRun) -> some View {
        switch r.status {
        case .running: ProgressView().controlSize(.mini)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: Tone.good.color))
        case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(Color(nsColor: Tone.critical.color))
        case .stopped: Image(systemName: "stop.circle").foregroundStyle(.secondary)
        case .undone: Image(systemName: "arrow.uturn.backward.circle").foregroundStyle(.secondary)
        }
    }
}

/// An earlier run, opened from the list.
private struct FixSheetForRun: View {
    let run: FixRun
    var body: some View {
        FixSheet(request: FixRequest(context: .init(project: run.project, root: run.root, part: run.part, folder: run.root, command: nil, port: nil, finding: nil, output: [], problem: run.problem)), existing: run.id)
    }
}

extension FixSheet {
    init(request: FixRequest, existing: String) {
        self.request = request
        _runID = State(initialValue: existing)
    }
}
