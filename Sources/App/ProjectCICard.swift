import Engine
import SwiftUI

/// CI/CD on a project's Overview: what is running now and the step it's on, else how each workflow's latest run ended.
/// Shows nothing for a project without any.
struct ProjectCICard: View {
    let root: String, model: Model
    /// Space below the card, there only while it shows.
    var gap: CGFloat = 0
    @ObservedObject private var ci = CIStore.shared
    @ObservedObject private var git = GitWorkStore.shared
    @AppStorage("ciOnPages") private var on = true
    @State private var all = false
    /// Logs shown and put away by hand. One that runs shows by itself, and stays when it ends.
    @State private var opened: Set<Int> = []
    @State private var shut: Set<Int> = []
    private struct Row: Identifiable {
        let s: GitState, report: CIReport; var run: CIRun?; var check: CICheck?
        var id: String { s.id + (run.map { "#\($0.id)" } ?? check?.name ?? "") }
        /// Running first, then failed, then the rest, whichever repository they are in.
        var rank: Int { let c = run?.state ?? check?.state ?? .passed; return c.active ? 0 : c == .waiting ? 1 : c == .failed && (run == nil || run?.branch == report.branch) ? 2 : 3 }
    }
    private var rows: [Row] {
        let l = (git.states[root] ?? []).flatMap { s -> [Row] in
            guard let r = ci.reports[s.id], r.branch == CIStore.branch(s) else { return [] }
            return r.latest.map { Row(s: s, report: r, run: $0) } + r.checks.map { Row(s: s, report: r, check: $0) }
        }
        return l.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element)
    }
    var body: some View {
        let rows = rows, shown = all ? rows : Array(rows.prefix(4)), several = (git.states[root] ?? []).count > 1
        let busy = rows.filter { $0.rank == 0 }.count, bad = rows.filter { ($0.run?.state ?? $0.check?.state) == .failed }.count
        VStack(spacing: 0) { // keeps the task below going while there is nothing to show
            if on, !rows.isEmpty {
                SectionCard("CI/CD", detail: busy > 0 ? "\(busy) running" : bad > 0 ? "\(bad) failed" : "latest runs", link: "All runs", go: { model.showBuilds(root, repo: rows[0].s.id) }) {
                    VStack(spacing: 0) {
                        ForEach(shown) { r in row(r, several: several, live: r.id == shown.first { $0.run?.state == .running }?.id, last: r.id == shown.last?.id && rows.count <= 4) }
                        if rows.count > 4 { ShowAllButton(count: rows.count, expanded: all) { all.toggle() } }
                    }
                }.padding(.bottom, gap)
            }
        }
        .task(id: "\(root)|\(on)") { await follow() }
    }

    /// Asks while the page is open: often while something runs, now and then otherwise, not in the background.
    private func follow() async {
        guard on else { return }
        while !Task.isCancelled {
            await git.refresh(root)
            let every = (git.states[root] ?? []).filter { CIStore.repo($0) != nil }
            guard !every.isEmpty, Demo.on || CI.binary != nil else { return }
            // GitHub allows 5,000 questions an hour: what runs is followed closely, and the rest less often the more there are.
            let list = every.filter { s in
                guard let known = ci.reports[s.id], known.branch == CIStore.branch(s) else { return true }
                return -known.at.timeIntervalSinceNow > Self.wait(busy: active(s), repos: active(s) ? every.filter(active).count : every.count) - 1
            }
            await withTaskGroup(of: Void.self) { g in
                var rest = list[...]
                // Going back and forth between tabs doesn't ask again each time.
                func next() { if let s = rest.popFirst() { g.addTask { await look(s) } } }
                for _ in 0..<4 { next() }
                while await g.next() != nil { next() }
            }
            let busy = every.filter(active).count
            repeat { try? await Task.sleep(for: .seconds(busy > 0 ? Self.wait(busy: true, repos: busy) : Self.wait(busy: false, repos: every.count))) } while !NSApp.isActive && !Task.isCancelled
        }
    }
    private func active(_ s: GitState) -> Bool { ci.reports[s.id]?.runs.contains { $0.state.active } == true }
    /// Seconds between looks at one repository.
    nonisolated static func wait(busy: Bool, repos: Int) -> Double { busy ? Double(max(10, repos * 10)) : Double(max(90, repos * 30)) }
    private func look(_ s: GitState) async {
        let before = ci.reports[s.id]
        await ci.load(s)
        // The steps of what runs, and of what just ended or failed.
        for c in (ci.reports[s.id]?.latest ?? []).prefix(4) {
            let was = before?.runs.first { $0.id == c.id }?.state
            if c.state == .running || c.state == .failed && (ci.jobs[c.id] == nil || was?.active == true) { await ci.loadJobs(s, c) }
        }
    }

    @ViewBuilder private func row(_ r: Row, several: Bool, live: Bool, last: Bool) -> some View {
        if let c = r.run {
            let jobs = ci.jobs[c.id] ?? [], now = c.state == .running ? jobs.now : nil, usual = r.report.usual(c.workflow)
            let log = opened.contains(c.id) || live && !shut.contains(c.id)
            HoverRow(last: last || log, action: { model.showBuilds(root, repo: r.s.id, run: c.id) }) {
                CIMark(state: c.state)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(c.workflow).fontWeight(.medium).lineLimit(1).layoutPriority(1)
                        Text(c.title).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if c.state == .failed, let at = jobs.stopped {
                        Text("Stopped at \(at)").font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)).lineLimit(1)
                    } else if let now {
                        Text(now.text + (now.of > 0 ? " · step \(min(now.done + 1, now.of)) of \(now.of)" : "")).font(.caption).foregroundStyle(Color(nsColor: Tone.info.color)).lineLimit(1).contentTransition(.opacity)
                    }
                    Text([several ? r.s.repo.name : nil, c.branch, CILook.cause(c), c.started.formatted(.relative(presentation: .named))].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if c.state == .running, let usual { // against how long it usually takes; held short of full until it ends
                        TimelineView(.periodic(from: .now, by: 1)) { _ in FillBar(fraction: min(0.96, c.took / max(1, usual)), color: Tone.info.color).frame(height: 4) }.padding(.top, 3)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 4) {
                    StatusTag(CILook.word(c.state), CILook.tone(c.state))
                    TimelineView(.periodic(from: .now, by: c.state.active ? 1 : 3600)) { _ in
                        Text(c.state == .queued ? "not started" : CILook.span(c.took) + (c.state == .running ? usual.map { " of about \(CILook.span($0))" } ?? "" : "")).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                }.fixedSize()
                if c.state != .queued, c.state != .waiting {
                    SquareIconButton("text.alignleft", log ? "Hide the log" : "Show the log") {
                        if log { opened.remove(c.id); shut.insert(c.id) } else { opened.insert(c.id); shut.remove(c.id) }
                    }
                }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }.help("Opens its jobs and steps")
            if log {
                CIRunLog(s: r.s, run: c).padding(.leading, Metrics.cardPadding + 28).padding(.trailing, Metrics.cardPadding).padding(.bottom, Metrics.cardPadding)
                    .onAppear { opened.insert(c.id) }
                if !last { RowDivider() }
            }
        } else if let c = r.check {
            HoverRow(last: last, action: { if let u = c.url { NSWorkspace.shared.open(u) } }) {
                CIMark(state: c.state)
                VStack(alignment: .leading, spacing: 3) {
                    Text(c.name).fontWeight(.medium).lineLimit(1)
                    Text([several ? r.s.repo.name : nil, r.report.branch, c.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                StatusTag(CILook.word(c.state), CILook.tone(c.state))
                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
            }.help("Opens it in the browser")
        }
    }
}

/// CI/CD's line in "At a glance", once something is known.
struct CIGlance: View {
    let root: String, model: Model
    @ObservedObject private var ci = CIStore.shared
    @ObservedObject private var git = GitWorkStore.shared
    var body: some View {
        let l = (git.states[root] ?? []).compactMap { s in ci.state(s).map { (s, $0) } }
        if let worst = l.first(where: { $0.1 == .failed }) ?? l.first(where: { $0.1 == .running }) ?? l.first(where: { $0.1 == .waiting }) ?? l.first {
            let names = ci.report(worst.0)?.failing ?? []
            RowDivider()
            GlanceRow(symbol: "gearshape.2", title: "CI/CD", value: worst.1 == .failed && names.count == 1 ? "\(names[0]) failed" : worst.1 == .failed ? "\(names.count) failed" : CILook.word(worst.1),
                      tone: CILook.tone(worst.1), action: { model.showBuilds(root, repo: worst.0.id) })
        }
    }
}

/// Where the project goes live, read from its workflows, platform files and web server config. Shown under CI/CD.
struct DeployTargetsCard: View {
    let root: String
    @State private var targets: [DeployTargets.Target] = []
    var body: some View {
        Group {
            if !targets.isEmpty {
                SectionCard("Goes live on", detail: "\(targets.count)") {
                    VStack(spacing: 0) {
                        ForEach(targets) { t in
                            HoverRow(last: t.id == targets.last?.id) {
                                Image(systemName: t.name.hasPrefix("A server") ? "server.rack" : t.name.contains("Expo") ? "iphone" : "cloud")
                                    .foregroundStyle(.secondary).frame(width: Metrics.icon)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.name).lineLimit(1)
                                    Text(t.via).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    if !t.addresses.isEmpty {
                                        HStack(spacing: 8) {
                                            ForEach(t.addresses.prefix(4), id: \.self) { a in
                                                if let u = URL(string: "https://" + a) { Link(a, destination: u).font(.caption) }
                                            }
                                            if t.addresses.count > 4 { Text("+\(t.addresses.count - 4)").font(.caption).foregroundStyle(.secondary) }
                                        }.lineLimit(1)
                                    }
                                }
                                Spacer()
                            }
                        }
                    }
                }
            } else { Color.clear.frame(height: 0) }
        }
        .task(id: root) { targets = Demo.on ? [] : await Task.detached { [root] in DeployTargets.find(root) }.value }
    }
}
