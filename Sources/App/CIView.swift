import AppKit
import Engine
import SwiftUI

/// A repository's CI/CD: how the branch you're on stands, then every run with its jobs, steps and what went wrong.
struct CIView: View {
    let s: GitState, project: String, model: Model
    @ObservedObject private var store = CIStore.shared
    @State private var open: Int?
    @State private var everywhere = false
    @State private var automatic = false
    @State private var limit = 15

    var body: some View {
        let r = store.report(s) ?? store.reports[s.id].flatMap { CIStore.branch(s) == nil ? $0 : nil }
        VStack(alignment: .leading, spacing: Metrics.section) {
            if let p = store.problems[s.id] { trouble(p, known: r != nil) }
            if let r {
                if r.runs.isEmpty, r.checks.isEmpty { none } else { branch(r); if !r.runs.isEmpty { runs(r) } }
            } else if store.problems[s.id] == nil { Loading(text: "Asking GitHub…") }
        }
        .task(id: "\(s.id)|\(CIStore.branch(s) ?? "")|\(s.ahead)") {
            while !Task.isCancelled {
                await store.load(s)
                if let want = model.runRequest, let r = store.reports[s.id], let c = r.runs.first(where: { $0.id == want }) {
                    model.runRequest = nil
                    if c.branch != r.branch { everywhere = true }
                    open = nil; show(c, r)
                }
                if let o = open, let run = store.report(s)?.runs.first(where: { $0.id == o }) { await store.loadJobs(s, run) }
                // Often while something runs, now and then otherwise, and not at all while Devtop is in the background.
                let busy = store.reports[s.id]?.runs.contains { $0.state.active } == true
                repeat { try? await Task.sleep(for: .seconds(busy ? 10 : 90)) } while !NSApp.isActive && !Task.isCancelled
            }
        }
    }

    @ViewBuilder private func trouble(_ p: CIProblem, known: Bool) -> some View {
        let commands = p.kind == .noTool ? "brew install gh && gh auth login" : p.kind == .signIn ? "gh auth login" : p.kind == .notFound ? "gh auth switch" : nil
        Notice(symbol: "exclamationmark.triangle.fill", tone: p.kind == .unsupported ? .info : .warning, title: p.title, text: p.detail + (commands.map { "\n\($0)" } ?? "")) {
            HStack(spacing: 8) {
                if let commands { Button("Copy Command") { Format.copy(commands) } }
                if commands != nil, let t = Integrations.terminal { Button("Open \(t.name)") { Integrations.open(s.repo.root, in: t) } }
                if p.kind != .unsupported { Button("Try Again") { Task { await store.load(s) } }.disabled(store.loading.contains(s.id)) }
                if let w = s.web { Button("Open in Browser") { NSWorkspace.shared.open(CIRepo.page(w)) } }
            }
        }.padding(Metrics.cardPadding).contentPanel(cornerRadius: Metrics.radius)
    }
    private var none: some View {
        ProjectTabEmpty(symbol: "gearshape.2", title: "No CI/CD yet", text: "Workflows test, build or deploy your project on GitHub each time you push. They're files in .github/workflows.") {
            if let w = s.web { Button("Choose a Workflow on GitHub") { NSWorkspace.shared.open(w.appendingPathComponent("actions/new")) }.secondaryAction() }
        }
    }

    // MARK: The branch

    private func branch(_ r: CIReport) -> some View {
        let current = r.current
        return SectionCard(title: r.branch.map { "On \($0)" } ?? "On \(s.place)", detail: r.state.map { $0 == .failed ? "\(r.failing.count) failing" : CILook.word($0).lowercased() } ?? "") {
            HStack(spacing: 8) {
                if store.isWatching(s.id) { Text("Watching your push").font(.caption).foregroundStyle(.secondary).help("A notification says how it ends") }
                if let p = r.pull, let u = p.url { Button("Pull Request #\(p.number)") { NSWorkspace.shared.open(u) }.secondaryAction().help(p.title + (p.draft ? " (draft)" : "")) }
                if store.loading.contains(s.id) { ProgressView().controlSize(.small) } else { IconButton("arrow.clockwise", "Check again (read \(r.at.formatted(date: .omitted, time: .shortened)))") { Task { await store.load(s) } } }
            }.controlSize(.small)
        } content: {
            VStack(spacing: 0) {
                if r.branch == nil { line("Not published yet, so nothing has run for it. Runs on other branches are below.") }
                else if current.isEmpty, r.checks.isEmpty { line("Nothing has run for this branch. Its workflows may only run on other branches or on pull requests.") }
                ForEach(current) { c in
                    HoverRow(selected: false, last: c.id == current.last?.id && r.checks.isEmpty, action: { show(c, r) }) {
                        CIMark(state: c.state)
                        Text(c.workflow).fontWeight(.medium).lineLimit(1)
                        Text(c.title).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 8)
                        if s.ahead > 0 || !(s.head ?? "").hasPrefix(c.sha) && !c.sha.hasPrefix(s.head ?? "-") { Text(String(c.sha.prefix(7))).font(.caption.monospaced()).foregroundStyle(.tertiary).help("It ran for this commit, not for the one you're on") }
                        TimelineView(.periodic(from: .now, by: c.state.active ? 1 : 3600)) { _ in Text(c.state == .queued ? "queued" : CILook.span(c.took)).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                        StatusTag(CILook.word(c.state), CILook.tone(c.state))
                    }
                }
                ForEach(r.checks) { c in
                    HoverRow(last: c.id == r.checks.last?.id, action: { if let u = c.url { NSWorkspace.shared.open(u) } }) {
                        CIMark(state: c.state)
                        Text(c.name).fontWeight(.medium).lineLimit(1)
                        Text(c.detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 8)
                        StatusTag(CILook.word(c.state), CILook.tone(c.state))
                        Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
                    }.help("Opens it in the browser")
                }
            }
        }
    }
    private func line(_ t: String) -> some View { Text(t).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(Metrics.cardPadding) }
    private func show(_ c: CIRun, _ r: CIReport) {
        if let i = listed(r).firstIndex(where: { $0.id == c.id }), i >= limit { limit = i + 1 }
        toggle(c)
    }
    private func toggle(_ c: CIRun) {
        open = open == c.id ? nil : c.id
        if open != nil { Task { await store.loadJobs(s, c) } }
    }

    // MARK: Every run

    private func listed(_ r: CIReport) -> [CIRun] { r.runs.filter { (automatic || !$0.automatic) && (everywhere || r.branch == nil || $0.branch == r.branch) } }
    private func runs(_ r: CIReport) -> some View {
        let all = listed(r), shown = Array(all.prefix(limit)), bots = r.runs.filter(\.automatic).count
        return SectionCard(title: "Runs", detail: "newest first") {
            HStack(spacing: 8) {
                if bots > 0 { Toggle("Dependabot", isOn: $automatic).toggleStyle(.checkbox).help("Also lists the runs GitHub starts by itself") }
                if let b = r.branch { MenuPicker(options: [false, true], selection: $everywhere) { $0 ? "Every branch" : b } }
            }.controlSize(.small)
        } content: {
            LazyVStack(spacing: 0) {
                if shown.isEmpty { line("No runs here.") }
                ForEach(shown) { c in
                    HoverRow(selected: open == c.id, last: c.id == all.last?.id && open != c.id, action: { toggle(c) }) {
                        CIMark(state: c.state)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.title.isEmpty ? c.workflow : c.title).lineLimit(1)
                            Text([c.workflow, everywhere || r.branch == nil ? c.branch : nil, CILook.cause(c), c.attempt > 1 ? "attempt \(c.attempt)" : nil, c.started.formatted(.relative(presentation: .named))].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        TimelineView(.periodic(from: .now, by: c.state.active ? 1 : 3600)) { _ in Text(c.state == .queued ? "queued" : CILook.span(c.took)).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                        if store.acting.contains(c.id) { ProgressView().controlSize(.mini) }
                        menu(c)
                        Image(systemName: open == c.id ? "chevron.down" : "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    if let p = store.actProblem[c.id] { Text(p).font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Metrics.cardPadding + 28).padding(.vertical, 6) }
                    if open == c.id { RunDetail(s: s, project: project, run: c, model: model); RowDivider() }
                }
                if all.count > limit { Button("Show Older") { limit += 25 }.buttonStyle(.link).padding(.vertical, 10) }
                else if let w = s.web { Button("All Runs on GitHub") { NSWorkspace.shared.open(CIRepo.page(w)) }.buttonStyle(.link).padding(.vertical, 10) }
            }
        }
        .onAppear { if Demo.on || UserDefaults.standard.bool(forKey: "demoOpenRun"), open == nil, let f = all.first(where: { $0.state == .failed }) { toggle(f) } }
    }
    private func menu(_ c: CIRun) -> some View {
        MoreMenu(help: "More") {
            if let u = c.url { Button("Open on GitHub") { NSWorkspace.shared.open(u) } }
            Button("Copy Link") { Format.copy(c.url?.absoluteString ?? "") }.disabled(c.url == nil)
            if !c.automatic {
                Divider()
                if c.state.active || c.state == .waiting { Button("Cancel Run…") { ask(c, .cancel) } }
                else {
                    if c.state == .failed { Button("Run Failed Jobs Again…") { ask(c, .rerunFailed) } }
                    Button("Run All Again…") { ask(c, .rerun) }
                }
            }
        }.controlSize(.small).disabled(store.acting.contains(c.id))
    }
    private func ask(_ c: CIRun, _ a: CI.Action) { CIAsk.act(s, project, c, a, model) }
}

@MainActor enum CIAsk {
    /// Always asked: it happens on GitHub for everyone, and a workflow may deploy.
    static func act(_ s: GitState, _ project: String, _ c: CIRun, _ a: CI.Action, _ model: Model) {
        let n = NSAlert()
        n.messageText = a == .cancel ? "Cancel \(c.workflow)?" : a == .rerun ? "Run all of \(c.workflow) again?" : "Run the failed jobs of \(c.workflow) again?"
        n.informativeText = a == .cancel ? "It stops on GitHub for everyone. If it is deploying, the deployment may be left half done." : "It runs on GitHub for the same commit, \(c.sha.prefix(7)) on \(c.branch), with everything it does, deploying included."
        n.addButton(withTitle: a == .cancel ? "Cancel the Run" : "Run Again"); n.addButton(withTitle: a == .cancel ? "Keep Running" : "Cancel")
        guard model.ask(n) else { return }
        Task { await CIStore.shared.act(s, project, c, a) }
    }
}

struct CIMark: View {
    let state: CIState
    var body: some View {
        Group { if state == .running { ProgressView().controlSize(.mini) } else { Image(systemName: CILook.icon(state)).foregroundStyle(Color(nsColor: CILook.tone(state).color)) } }
            .frame(width: 18).help(CILook.word(state))
    }
}

/// A run's jobs. Failed ones open on the step that failed, with the log around it.
private struct RunDetail: View {
    let s: GitState, project: String, run: CIRun, model: Model
    @ObservedObject private var store = CIStore.shared
    @State private var steps: Set<Int> = []
    @State private var log: Int?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let jobs = store.jobs[run.id] {
                if jobs.isEmpty { Text(run.state == .failed ? "It failed before any job began. The workflow file may have a mistake; GitHub's page says which." : "No jobs yet.").font(.callout).foregroundStyle(.secondary).padding(.vertical, 8) }
                ForEach(jobs) { j in job(j) }
            } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(10) }
        }
        .padding(.leading, Metrics.cardPadding + 28).padding(.trailing, Metrics.cardPadding).padding(.vertical, 6).background(Color.primary.opacity(0.02))
    }
    @ViewBuilder private func job(_ j: CIJob) -> some View {
        let open = steps.contains(j.id), failed = j.steps.first { $0.state == .failed }
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Button { if steps.remove(j.id) == nil { steps.insert(j.id) } } label: {
                    HStack(spacing: 10) {
                        CIMark(state: j.state)
                        Text(j.name).fontWeight(.medium).lineLimit(1)
                        if let failed { Text("at \(failed.name)").font(.callout).foregroundStyle(Color(nsColor: Tone.critical.color)).lineLimit(1) }
                        else if j.state == .running, let now = j.steps.first(where: { $0.state == .running }) { Text(now.name).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                        Spacer(minLength: 8)
                        if let t = j.took { Text(CILook.span(t)).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(open ? "Hide the steps" : "Show the steps")
                if j.state == .failed {
                    Button(log == j.id ? "Hide Log" : "Show Log") { if log == j.id { log = nil } else { log = j.id; Task { await store.loadLog(s, j) } } }.secondaryAction()
                    Button("Fix with Agent…") { fix(j, failed?.name) }.secondaryAction().help("Opens a sheet to hand this failure and its log to a coding agent, working on the files in this folder. Nothing starts until you press Fix there.")
                }
                if let u = j.url { IconButton("arrow.up.right", "Open on GitHub") { NSWorkspace.shared.open(u) } }
            }.controlSize(.small).padding(.vertical, 5)
            if open {
                ForEach(Array(j.steps.enumerated()), id: \.offset) { _, x in
                    HStack(spacing: 10) {
                        CIMark(state: x.state)
                        Text(x.name).font(.callout).foregroundStyle(x.state == .skipped ? .tertiary : .primary).lineLimit(1)
                        Spacer(minLength: 8)
                        if let t = x.took, t >= 1 { Text(CILook.span(t)).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                    }.padding(.leading, 28)
                }
            }
            if log == j.id {
                if let l = store.logs[j.id] {
                    ScrollView { Text(l.joined(separator: "\n")).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }
                        .defaultScrollAnchor(.bottom).frame(height: min(320, CGFloat(l.count) * 16 + 24)).modifier(ControlBox())
                        .overlay(alignment: .topTrailing) { IconButton("doc.on.doc", "Copy") { Format.copy(l.joined(separator: "\n")) }.padding(6) }
                } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(10) }
            }
        }
        .onAppear { if Demo.on || UserDefaults.standard.bool(forKey: "demoOpenRun"), j.state == .failed, log == nil { log = j.id; Task { await store.loadLog(s, j) } } }
    }
    private func fix(_ j: CIJob, _ step: String?) {
        Task {
            let l = await store.loadLog(s, j), here = s.head.map { $0.hasPrefix(run.sha) || run.sha.hasPrefix($0) } == true
            model.fixRequest = FixRequest(context: .init(project: (s.repo.root as NSString).lastPathComponent, root: s.repo.root, part: nil, folder: s.repo.root, command: nil, port: nil,
                finding: "The GitHub Actions workflow \"\(run.workflow)\" failed in the job \"\(j.name)\"\(step.map { " at the step \"\($0)\"" } ?? "") on the branch \(run.branch), commit \(run.sha.prefix(7))."
                    + (here ? "" : " The folder is at another commit now, so it may already be fixed.") + " The workflow files are in .github/workflows.", output: l, problem: nil))
        }
    }
}
