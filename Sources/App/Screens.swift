import Charts
import Engine
import SwiftUI

struct FolderButtons: View {
    let folder: String
    var body: some View {
        HStack(spacing: 6) {
            if let e = Integrations.editor { SquareIconButton("chevron.left.forwardslash.chevron.right", "Open in \(e.name)") { Integrations.open(folder, in: e) } }
            if let t = Integrations.terminal { SquareIconButton("terminal", "Open in \(t.name)") { Integrations.open(folder, in: t) } }
            SquareIconButton("folder", "Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: folder)) }
        }
    }
}

// MARK: Agents

struct AgentsScreen: View {
    let model: Model
    @ObservedObject var store: DigestStore
    @ObservedObject var git: GitStore
    @ObservedObject var extras: ExtrasStore
    @ObservedObject var live: Live
    @AppStorage("agentsTimelineMinutes") private var minutes = 360
    var body: some View {
        let a = store.digest.agents.filter { Query(model.query).matches($0.proc) }
        let now = Date(), window = now.addingTimeInterval(-Double(minutes) * 60)
        let recent = extras.records.filter { ($0.ended ?? now) > window }.sorted { $0.start > $1.start }
        if a.isEmpty && extras.records.isEmpty && extras.leftovers.isEmpty {
            Screen {
                Empty(title: "No coding agents running", icon: "sparkles", text: "Terminal coding agents such as Claude Code, Codex, Gemini CLI and Aider appear here while they run, with what each one started and how long it worked.")
                    .frame(minHeight: 220)
                FixesList()
                ConnectAgents()
            }
        }
        else {
            Screen {
                AgentSummary(running: a, records: extras.records)
                if !a.isEmpty {
                    Block(title: "Running", count: a.count) {
                        FillGrid(count: a.count, minimum: 380) {
                            ForEach(a) { s in
                                AgentCard(session: s, model: model, git: s.projectRoot.flatMap { git.info[$0] },
                                          record: extras.records.first { $0.pid == s.proc.pid && $0.start == s.proc.key.start },
                                          cores: max(1, live.stats.cores.count), ram: live.stats.memoryTotal)
                            }
                        }
                    }
                }
                if !extras.leftovers.isEmpty { LeftoversView(model: model, leftovers: extras.leftovers) }
                AgentTimeline(records: Array(recent.prefix(24)), minutes: $minutes)
                FixesList()
                ConnectAgents()
            }
        }
    }
}

/// Today at a glance, like Overview's figures: who is running and working, how long they worked, what they started.
struct AgentSummary: View {
    let running: [AgentSession], records: [AgentRecord]
    var body: some View {
        let now = Date(), today = Calendar.current.startOfDay(for: now)
        let todays = records.filter { ($0.ended ?? now) > today }
        // Working time inside today only, so a session from yesterday counts just its share.
        let worked = todays.reduce(0.0) { t, r in t + r.spans.filter(\.working).reduce(0) { $0 + max(0, $1.to.timeIntervalSince(max($1.from, today))) } }
        let started = todays.reduce(0) { $0 + $1.children.filter { Double($0.start) / 1e6 >= today.timeIntervalSince1970 }.count }
        HStack(spacing: 0) {
            SummaryFigure(icon: "sparkles", title: "Running", value: "\(running.count)", "\(running.filter(\.working).count) working now", Theme.disk)
            SummaryFigure(icon: "timer", title: "Worked today", value: AgentAnalysis.span(worked), "across \(todays.count) \(todays.count == 1 ? "session" : "sessions")", Theme.cpu)
            SummaryFigure(icon: "square.stack.3d.up", title: "Started today", value: "\(started)", (started == 1 ? "process" : "processes") + (Set(todays.flatMap(\.ports).filter(AgentSession.served)).isEmpty ? "" : " · \(Set(todays.flatMap(\.ports).filter(AgentSession.served)).count) ports"), Theme.cpu2)
            SummaryFigure(icon: "memorychip", title: "Memory", value: Format.memory(running.reduce(0) { $0 + $1.memory }), "used by agents now", Theme.memory)
        }
        .card()
    }
}

struct LeftoversView: View {
    let model: Model, leftovers: [Leftover]
    var body: some View {
        SectionCard("Left running", detail: "\(leftovers.count)") {
            VStack(spacing: 0) {
                ForEach(leftovers) { l in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            ProcessLine(proc: l.proc, detail: l.proc.listeners.isEmpty ? nil : Set(l.proc.listeners.map(\.port)).sorted().map { ":\($0)" }.joined(separator: " "),
                                        value: "PID \(String(l.proc.pid)) · up \(Format.uptime(l.proc.key)) · \(Format.memory(l.proc.memory))")
                            Text([l.reason, l.idleFor().map { "idle for \($0)" }].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).padding(.leading, Metrics.icon + 8)
                                .help("\(l.proc.cwd)" + (l.idleFor() != nil ? "\nNo CPU or disk work lately: probably safe to stop if you don't need it." : ""))
                        }
                        HStack {
                            SquareIconButton("stop.fill", "Stop it and its children…", tone: .critical) { model.stopTree(l.proc) }
                            SquareIconButton("info.circle", "Show details") { model.inspect(l.proc.key) }
                        }.controlSize(.small)
                    }
                    .padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding)
                    if l.id != leftovers.last?.id { RowDivider() }
                }
            }
        }
    }
}

struct AgentTimeline: View {
    let records: [AgentRecord]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var minutes: Int
    /// The ranges on offer, in minutes: the last minute up to the last week.
    static let ranges = [1, 15, 60, 360, 1440, 10080]
    static func label(_ m: Int) -> String { m < 60 ? "\(m)m" : m <= 1440 ? "\(m / 60)h" : "\(m / 1440)d" }
    static func phrase(_ m: Int) -> String { m == 1 ? "minute" : m < 60 ? "\(m) minutes" : m == 60 ? "hour" : m < 1440 ? "\(m / 60) hours" : m == 1440 ? "24 hours" : "week" }
    var body: some View {
        // The axis covers what the range says, so a session running for days starts at the left edge instead of stretching it.
        let now = Date(), from = now.addingTimeInterval(-Double(minutes) * 60)
        SectionCard("Sessions", detail: "\(records.count)") {
            Segments(Self.ranges, selection: Binding(get: { minutes }, set: { m in withAnimation(reduceMotion ? nil : Motion.zoom) { minutes = m } }), width: 44) { Self.label($0) }
        } content: {
            // A new range zooms: the axis and every lane glide to the new start time (they're Animatable), rows fade in and out.
            Group {
            if records.isEmpty { Text("No sessions in the last \(Self.phrase(minutes)).").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(Metrics.cardPadding) }
            else {
            VStack(spacing: 0) {
                row { Text("Session") } lane: { TimeAxis(from: from, to: now) } values: { ("Working", "Length", "Processes", "Ports") }
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding - 1)
                ForEach(records) { r in
                    RowDivider()
                    row {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Circle().fill(r.ended == nil ? Color(nsColor: Tone.good.color) : Color.secondary.opacity(0.35)).frame(width: 7, height: 7)
                                    .help(r.ended == nil ? "Running" : "Ended")
                                Text(r.name ?? "No project").fontWeight(.medium).lineLimit(1)
                            }
                            Text("\(r.tool) · \(times(r, now))").font(.caption).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 13)
                        }
                    } lane: { SessionLane(record: r, from: from, to: now).frame(height: 18) } values: {
                        (span(r.workingSeconds), span((r.ended ?? now).timeIntervalSince(r.began)), r.children.count >= 200 ? "200+" : "\(r.children.count)", r.ports.filter(AgentSession.served).map { ":\($0)" }.joined(separator: " "))
                    }
                    .font(.callout).monospacedDigit().padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding)
                    .opacity(r.ended == nil ? 1 : 0.7)
                }
            }
            }
            }
        }
    }
    /// One line of the chart: the session, its lane (the only part that stretches), then fixed columns so every row lines up.
    private func row<L: View, M: View>(@ViewBuilder _ label: () -> L, @ViewBuilder lane: () -> M, values: () -> (String, String, String, String)) -> some View {
        let v = values()
        return HStack(spacing: 16) {
            label().frame(minWidth: 140, idealWidth: 220, maxWidth: 220, alignment: .leading).layoutPriority(1)
            lane().frame(maxWidth: .infinity)
            Text(v.0).frame(width: 62, alignment: .trailing)
            Text(v.1).frame(width: 72, alignment: .trailing)
            Text(v.2).frame(width: 70, alignment: .trailing)
            Text(v.3).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail).frame(width: 120, alignment: .leading).help(v.3)
        }
    }
    /// "since 18:31" while it runs, "18:31 – 21:10" once ended; earlier days carry the date.
    private func times(_ r: AgentRecord, _ now: Date) -> String {
        guard let e = r.ended else { return "since \(started(r.began))" }
        let sameDay = Calendar.current.isDate(r.began, inSameDayAs: e)
        return "\(started(r.began)) – \(sameDay ? e.formatted(date: .omitted, time: .shortened) : started(e))"
    }
    /// "21:07" today, "2 Dec 20:27" before.
    private func started(_ d: Date) -> String { Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened) : d.formatted(.dateTime.day().month().hour().minute()) }
    private func span(_ s: Double) -> String { s < 60 ? "\(Int(s))s" : s < 3600 ? "\(Int(s / 60))m" : "\(Int(s / 3600))h \(Int(s) % 3600 / 60)m" }
}

/// Times to mark on a session axis: round seconds, minutes, hours or days, about four to eight across whatever it covers.
enum TimeTicks {
    static let steps: [TimeInterval] = [15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 10800, 21600, 43200, 86400]
    static func step(_ from: Date, _ to: Date) -> TimeInterval {
        let span = to.timeIntervalSince(from)
        return steps.first { span / $0 <= 8 } ?? 86400
    }
    static func make(_ from: Date, _ to: Date) -> [Date] {
        let step = step(from, to)
        // Lined up with the local clock, so marks fall on 18:00, 18:15 or midnight rather than at odd times.
        let offset = TimeInterval(TimeZone.current.secondsFromGMT(for: from))
        var t = ((from.timeIntervalSince1970 + offset) / step).rounded(.up) * step - offset
        var out: [Date] = []
        while t < to.timeIntervalSince1970 { out.append(Date(timeIntervalSince1970: t)); t += step }
        return out
    }
    /// "18:00", "18:04:30" for steps under a minute, "Wed 3" for days.
    static func label(_ d: Date, step: TimeInterval) -> String {
        step < 60 ? d.formatted(.dateTime.hour().minute().second()) : step >= 86400 ? d.formatted(.dateTime.weekday(.abbreviated).day()) : d.formatted(date: .omitted, time: .shortened)
    }
}

/// Clock times above the session lanes, ending in "now".
struct TimeAxis: View, Animatable {
    var from: Date
    let to: Date
    var animatableData: Double { get { from.timeIntervalSinceReferenceDate } set { from = Date(timeIntervalSinceReferenceDate: newValue) } }
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, total = to.timeIntervalSince(from)
            ZStack(alignment: .topLeading) {
                let step = TimeTicks.step(from, to)
                ForEach(TimeTicks.make(from, to), id: \.self) { t in
                    let x = w * t.timeIntervalSince(from) / total
                    if x > 30, x < w - 50 { Text(TimeTicks.label(t, step: step)).fixedSize().position(x: x, y: 7) }
                }
                Text("now").fixedSize().position(x: w - 12, y: 7)
            }
        }.frame(height: 14)
    }
}

/// The agents a session started (Claude Code's subagents): what each was asked to do, whether it is still working,
/// and the copy of the repo it works in.
struct SubAgentList: View {
    let agents: [SubAgent]
    @State private var all = false
    var body: some View {
        let working = agents.filter { $0.working() }.count
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("Agents").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(working > 0 ? "\(working) of \(agents.count) working" : "\(agents.count) finished").font(.caption).foregroundStyle(.tertiary)
            }
            .help("Agents this session started. They run inside its process, so they have no processes of their own; Devtop reads Claude Code's short note about each, never the conversation.")
            ForEach(Array(agents.prefix(all ? agents.count : 4))) { a in row(a) }
            if agents.count > 4 { ShowAllButton(count: agents.count, expanded: all) { all.toggle() } }
        }
    }
    private func row(_ a: SubAgent) -> some View {
        let on = a.working(), end = on ? Date() : a.lastActive
        return HStack(spacing: 8) {
            Dot(tone: on ? .good : .neutral)
            Text(a.task).lineLimit(1).truncationMode(.tail)
            if let b = a.branch {
                Text([b.replacingOccurrences(of: "worktree-", with: ""), a.changed.flatMap { $0 > 0 ? "\($0) changed" : nil }, a.commits.flatMap { $0 > 0 ? "\($0) \($0 == 1 ? "commit" : "commits")" : nil }]
                        .compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(Color(nsColor: (a.changed ?? 0) > 0 ? Tone.warning.color : Tone.info.color)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(on ? AgentAnalysis.span(end.timeIntervalSince(a.started)) : "done · " + AgentAnalysis.span(end.timeIntervalSince(a.started)))
                .monospacedDigit().foregroundStyle(.secondary).fixedSize()
        }
        .font(.caption)
        .contentShape(Rectangle())
        .help([a.task, [a.kind, a.model].compactMap { $0 }.joined(separator: " · "), on ? "Working" : "Last active \(a.lastActive.formatted(date: .omitted, time: .shortened))", a.worktree.map { "Works in \($0)" }].compactMap { $0 }.joined(separator: "\n"))
        .contextMenu {
            if let w = a.worktree, FileManager.default.fileExists(atPath: w) {
                if let e = Integrations.editor { Button("Open Its Worktree in \(e.name)") { Integrations.open(w, in: e) } }
                Button("Show Its Worktree in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: w)]) }
                if let b = a.branch { Button("Copy Branch Name") { Format.copy(b) } }
            }
            Button("Copy Task") { Format.copy(a.task) }
        }
    }
}

/// One session across the axis: a quiet track while it ran, green where it was working.
struct SessionLane: View, Animatable {
    let record: AgentRecord
    var from: Date
    let to: Date
    var animatableData: Double { get { from.timeIntervalSinceReferenceDate } set { from = Date(timeIntervalSinceReferenceDate: newValue) } }
    var body: some View {
        let green = Color(nsColor: Tone.good.color), ticks = TimeTicks.make(from, to)
        Canvas { ctx, size in
            let total = to.timeIntervalSince(from), h: CGFloat = 6, y = (size.height - h) / 2
            func x(_ d: Date) -> CGFloat { min(size.width, max(0, size.width * d.timeIntervalSince(from) / total)) }
            for t in ticks { ctx.fill(Path(CGRect(x: x(t), y: 0, width: 1, height: size.height)), with: .color(.primary.opacity(0.06))) }
            let a = x(max(record.began, from)), b = x(record.ended ?? to)
            ctx.fill(Path(roundedRect: CGRect(x: a, y: y, width: max(h, b - a), height: h), cornerRadius: h / 2), with: .color(.primary.opacity(0.12)))
            for s in record.spans where s.working && s.to > from {
                let l = x(max(s.from, from)), r = max(l + 2, x(s.to))
                ctx.fill(Path(roundedRect: CGRect(x: l, y: y, width: r - l, height: h), cornerRadius: 1.5), with: .color(green))
            }
            if record.ended == nil { ctx.fill(Path(ellipseIn: CGRect(x: b - 4, y: size.height / 2 - 4, width: 8, height: 8)), with: .color(green.opacity(0.9))) }
        }
        .accessibilityLabel("\(record.name ?? "Session"): working \(Int(record.workingSeconds / 60)) minutes")
    }
}

struct AgentCard: View {
    let session: AgentSession, model: Model, git: GitInfo?
    var record: AgentRecord? = nil
    var cores = 1
    var ram: UInt64 = 0
    private var folder: String { session.projectRoot ?? session.proc.cwd }
    @State private var agents: [SubAgent] = []
    private var agentsWorking: Bool { agents.contains { $0.working() } }
    var body: some View {
        let notes = AgentAnalysis.notes(session: session, record: record, git: git)
        let top = session.children.sorted { ($0.cpu ?? 0, $0.memory ?? 0) > ($1.cpu ?? 0, $1.memory ?? 0) }
        VStack(alignment: .leading, spacing: 12) {
            // Who and where, and whether it is working right now.
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: Icons.icon(session.proc, side: 40, framework: false)).resizable().interpolation(.high).frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.project ?? "No project").font(.headline).lineLimit(1)
                    Text("\(session.tool) · since \(since)").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                StatusTag(session.working || agentsWorking ? "Working" : "Idle", session.working || agentsWorking ? .good : .neutral)
            }
            // One line of load, branch and what it started.
            HStack(spacing: 8) {
                Chip("bolt", "\(Format.memory(session.memory)) · \(Format.cpu(session.cpu))", .neutral,
                     help: "Memory and CPU, with everything it started · open for \(Format.uptime(session.proc.key))").fixedSize()
                if let git { Chip("arrow.triangle.branch", git.summary, git.dirty ? .warning : .neutral) }
            }.lineLimit(1)
            FactLine([("Open", Format.uptime(session.proc.key)), ("Worked", record.map { AgentAnalysis.span($0.workingSeconds) } ?? ""),
                      ("Processes", session.children.isEmpty ? "" : "\(session.children.count)"),
                      ("Ports", session.ports.map { ":\($0)" }.joined(separator: " ")), ("PID", String(session.proc.pid))])
            activity
            // The busiest things it started, quietly, so the card says what the agent is actually running.
            if !top.isEmpty {
                VStack(spacing: 4) {
                    ForEach(Array(top.prefix(3)), id: \.key) { p in
                        Button { model.inspect(p.key) } label: {
                            HStack(spacing: 8) {
                                Image(nsImage: Icons.icon(p)).resizable().frame(width: 14, height: 14)
                                Text(p.label).lineLimit(1)
                                if !p.listeners.isEmpty { Text(Set(p.listeners.map(\.port)).sorted().map { ":\($0)" }.joined(separator: " ")).foregroundStyle(Color(nsColor: Tone.info.color)) }
                                Spacer(minLength: 8)
                                Text("\(Format.cpu(p.cpu)) · \(Format.memory(p.memory))").monospacedDigit().foregroundStyle(.secondary)
                            }
                            .font(.caption).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(p.command.isEmpty ? p.label : p.command)
                    }
                }
            }
            if !agents.isEmpty { SubAgentList(agents: agents) }
            let worth = notes.filter { $0.tone != .good }.prefix(2)
            ForEach(Array(worth)) { n in
                Label { Text(n.text).lineLimit(1) } icon: { Image(systemName: n.icon).foregroundStyle(Color(nsColor: n.tone.color)) }
                    .font(.callout).help(n.text)
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                SquareIconButton("stop.fill", "Stop this agent and what it started…", tone: .critical) { model.stopTree(session.proc) }
                SquareIconButton("info.circle", "Show details") { model.inspect(session.proc.key) }
                if let e = Integrations.editor { SquareIconButton("chevron.left.forwardslash.chevron.right", "Open in \(e.name)") { Integrations.open(folder, in: e) } }
                Spacer()
                MoreMenu(help: "More actions") {
                    if let root = session.projectRoot, git?.dirty == true {
                        Button("Save Checkpoint…") { CheckpointStore.shared.save(root, model: model) }
                            .help("Keep a copy of the uncommitted work in git, without committing, staging or switching anything")
                        Divider()
                    }
                    if let e = Integrations.editor { Button("Open in \(e.name)") { Integrations.open(folder, in: e) } }
                    if let t = Integrations.terminal { Button("Open in \(t.name)") { Integrations.open(folder, in: t) } }
                    Button("Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: folder)) }
                    Divider()
                    if session.projectRoot != nil { Button("Show Project") { model.show(.projects, query: session.project ?? "") } }
                    Button("Show Its Processes") { model.show(.processes, query: "pid:\(session.proc.pid)") }
                    Divider()
                    Button("Copy PID") { Format.copy(String(session.proc.pid)) }
                    Button("Copy Folder Path") { Format.copy(folder) }
                }
            }.controlSize(.small)
        }
        .padding(Metrics.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentPanel(cornerRadius: Metrics.radius)
        .help(folder)
        .task(id: session.proc.key) { // the agents it started: read from Claude Code's notes about them, every few seconds
            guard session.tool == "Claude Code" else { return }
            let cwd = session.proc.cwd, since = Date(timeIntervalSince1970: Double(session.proc.key.start) / 1e6)
            while !Task.isCancelled {
                let found = await Task.detached(priority: .utility) { SubAgents.of(cwd: cwd, since: since) }.value
                if found != agents { withAnimation(Motion.content) { agents = found } }
                try? await Task.sleep(for: .seconds(found.contains { $0.working() } ? 5 : 30)) // quiet once they're done
            }
        }
    }

    /// "19:17" today, "3 Dec 19:17" before.
    private var since: String {
        let d = Date(timeIntervalSince1970: Double(session.proc.key.start) / 1e6)
        return Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened) : d.formatted(.dateTime.day().month().hour().minute())
    }

    /// When it worked during this session (green), over at most the last 24 hours.
    private var activity: some View {
        let now = Date()
        let from = max(now.addingTimeInterval(-86400), Date(timeIntervalSince1970: Double(session.proc.key.start) / 1e6))
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(now.timeIntervalSince(from) >= 86000 ? "Activity · last 24 hours" : "Activity · this session").font(.caption.weight(.semibold)).foregroundStyle(Color(nsColor: Tone.good.color))
                Spacer()
                if let r = record {
                    let length = now.timeIntervalSince(r.began)
                    Text("worked \(AgentAnalysis.span(r.workingSeconds)) of \(AgentAnalysis.span(length))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Group {
                if let r = record { SessionLane(record: r, from: from, to: now) }
                else { Text("Activity shows once Devtop has watched it for a minute.").font(.caption).foregroundStyle(.tertiary) }
            }.frame(height: 18)
        }
    }

    /// The busiest things it started (the agent's own helpers included), at most three.
    private var started: some View {
        let top = session.children.sorted { ($0.cpu ?? 0, $0.memory ?? 0) > ($1.cpu ?? 0, $1.memory ?? 0) }.prefix(3)
        return VStack(alignment: .leading, spacing: 6) {
            Text("What it started").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if top.isEmpty { Text("Nothing running").font(.caption).foregroundStyle(.tertiary) }
            ForEach(Array(top), id: \.key) { p in
                Button { model.inspect(p.key) } label: {
                    HStack(spacing: 8) {
                        Image(nsImage: Icons.icon(p)).frame(width: 18, height: 18)
                        Text(p.label).font(.caption).lineLimit(1)
                        if !p.listeners.isEmpty { Text(Set(p.listeners.map(\.port)).sorted().map { ":\($0)" }.joined(separator: " ")).font(.caption).foregroundStyle(Color(nsColor: Tone.info.color)) }
                        Spacer(minLength: 8)
                        Text("\(Format.cpu(p.cpu))  \(Format.memory(p.memory))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(p.command.isEmpty ? p.label : p.command)
            }
        }
    }
}

// MARK: Docker

struct LogSheet: View {
    let container: Container, store: DockerStore
    @State private var text: String?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SheetFrame(title: container.name, symbol: "text.alignleft", subtitle: "Last 200 lines from Docker") {
            ScrollView {
                Text((text ?? "Loading…").isEmpty ? "No log output." : text ?? "Loading…").font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }.defaultScrollAnchor(.bottom).well()
        } footer: {
            Button("Refresh") { Task { text = await store.logs(container) } }.secondaryAction()
            Button("Copy") { Format.copy(text ?? "") }.secondaryAction().disabled(text == nil)
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
        }
        .frame(width: 900, height: 600).task { text = await store.logs(container) }
    }
}

// MARK: History

struct HistoryScreen: View {
    let model: Model
    enum Range: String, CaseIterable, Identifiable { case hour = "1h", day = "24h", week = "7d", month = "30d"; var id: String { rawValue }; var seconds: Double { [3600, 86400, 604800, 2592000][Self.allCases.firstIndex(of: self)!] }
        var phrase: String { ["the last hour", "the last 24 hours", "the last 7 days", "the last 30 days"][Self.allCases.firstIndex(of: self)!] } }
    @AppStorage("historyRange") private var range = Range.day // the range you left it on
    /// The range the loaded points belong to. The charts' time axis follows it, not `range`, so the axis and the data change together.
    @State private var shown = Range.day
    @State private var loaded = ""
    @State private var selected = History.system
    @State private var points: [HistoryPoint] = []
    @State private var totals: [History.Total] = []
    @State private var builds: [BuildRun] = []
    @State private var target = ""
    @State private var checks: [History.Check] = []
    var body: some View {
        Screen {
                // The figures first, then what they and the charts are about, as on every other page.
                if model.history != nil, points.count >= 2 { summary }
                ScreenBar {
                    MenuPicker(options: [History.system] + totals.map(\.project), selection: $selected) {
                        $0 == History.system ? "This Mac" : ProjectName.short($0)
                    }.frame(maxWidth: 300, alignment: .leading)
                } trailing: {
                    Segments(Range.allCases, selection: $range, width: 52) { $0.rawValue }
                    Button { export() } label: { Label("Export CSV", systemImage: "square.and.arrow.up") }.secondaryAction().controlSize(.large).disabled(points.isEmpty) // as tall as the range control beside it
                }
                if model.history == nil { Empty(title: "History is unavailable", icon: "chart.xyaxis.line", text: "The history file could not be opened.") }
                else if points.count < 2 { Empty(title: "Collecting history", icon: "chart.xyaxis.line", text: "One point is saved each minute while the app runs. Come back in a few minutes.").frame(height: 220) }
                else {
                    NotesCard(notes: HistoryAnalysis.notes(points: points, totals: totals, builds: builds, scope: selected, since: Date().addingTimeInterval(-shown.seconds)), model: model) { selected = $0 }
                    CardGrid(count: 2, minimum: 460) {
                        chart("CPU", "%", Theme.cpu) { $0.cpu }
                        chart("Memory", " GB", Theme.memory) { $0.memory / 1_073_741_824 }
                    }
                }
                if model.history != nil || Demo.on { WeekTime(history: model.history) }
                if !builds.isEmpty { BuildTimes(runs: builds) }
                if !model.checks.watched.isEmpty { responses }
                if !totals.isEmpty {
                    SectionCard("Projects", detail: "\(totals.count)") {
                        VStack(spacing: 0) {
                            ColumnHeader(columns: [ColumnSpec(title: "Project"), ColumnSpec(title: "Active", width: 80, alignment: .trailing), ColumnSpec(title: "CPU time", width: 80, alignment: .trailing),
                                                   ColumnSpec(title: "Average CPU", width: 90, alignment: .trailing), ColumnSpec(title: "Peak memory", width: 90, alignment: .trailing)])
                            ForEach(totals) { t in
                                HoverRow(selected: selected == t.project, last: t.id == totals.last?.id, action: { selected = t.project }) {
                                    Text(ProjectName.short(t.project)).fontWeight(selected == t.project ? .semibold : .regular).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).help(t.project)
                                    Text(span(Double(t.minutes))).frame(width: 80, alignment: .trailing)
                                    Text(span(t.averageCPU / 100 * Double(t.minutes))).frame(width: 80, alignment: .trailing)
                                    Text(Format.cpu(t.averageCPU)).frame(width: 90, alignment: .trailing)
                                    Text(Format.memory(UInt64(t.peakMemory))).frame(width: 90, alignment: .trailing)
                                }.font(.callout).monospacedDigit()
                            }
                        }
                    }
                }
        }
        .onReceive(NotificationCenter.default.publisher(for: Tour.historyRange)) { n in
            if let r = (n.object as? String).flatMap(Range.init(rawValue:)) { withAnimation(Motion.content) { range = r } }
        }
        .task(id: "\(range.rawValue)|\(selected)|\(target)|\(model.extras.builds)") { while !Task.isCancelled { await load(); try? await Task.sleep(for: .seconds(60)) } }
    }

    /// The chosen period at a glance, like Overview's figures.
    private var summary: some View {
        let cpu = points.map(\.cpu), mem = points.map(\.memory)
        let peakCPU = points.max { $0.cpu < $1.cpu }, peakMem = points.max { $0.memory < $1.memory }
        let ran = builds.filter { $0.started >= Date().addingTimeInterval(-shown.seconds) }
        let busiest = totals.max { $0.averageCPU * Double($0.minutes) < $1.averageCPU * Double($1.minutes) }
        return HStack(spacing: 0) {
            SummaryFigure(icon: "cpu", title: "Average CPU", value: Format.cpu(cpu.reduce(0, +) / Double(max(1, cpu.count))), "peak \(Format.cpu(peakCPU?.cpu ?? 0))" + (peakCPU.map { " " + HistoryAnalysis.when($0.time) } ?? ""), Theme.cpu)
            SummaryFigure(icon: "memorychip", title: "Average memory", value: Format.memory(UInt64(mem.reduce(0, +) / Double(max(1, mem.count)))), "peak \(Format.memory(UInt64(peakMem?.memory ?? 0)))" + (peakMem.map { " " + HistoryAnalysis.when($0.time) } ?? ""), Theme.memory)
            // Says its period, so it agrees with the 30-day table below it.
            SummaryFigure(icon: "hammer", title: "Builds and tests", value: "\(ran.count)",
                          ran.isEmpty ? "none in \(shown.phrase)" + (shown != .month && !builds.isEmpty ? " · \(builds.count) in 30 days" : "")
                                      : "in \(shown.phrase) · \(AgentAnalysis.span(ran.reduce(0) { $0 + $1.seconds }))", Theme.disk)
            if selected == History.system {
                SummaryFigure(icon: "folder", title: "Busiest project", value: busiest.map { ProjectName.short($0.project) } ?? "–", busiest.map { "\(Format.cpu($0.averageCPU)) on average" } ?? "", Theme.network)
            }
        }.card()
    }

    @ViewBuilder private var responses: some View {
        let ok = checks.filter { $0.status > 0 && $0.status < 500 }, ms = ok.compactMap(\.ms).sorted()
        let failed = checks.count - ok.count
        SectionCard("Response time", detail: ms.isEmpty ? nil : "median \(Int(ms[ms.count / 2])) ms · slowest \(Int(ms.last!)) ms") {
            HStack(spacing: 8) {
                if failed > 0 { StatusTag("\(failed) failed", .critical) }
                MenuPicker(options: model.checks.watched, selection: $target) { ":" + $0.dropFirst(5) }.controlSize(.small)
            }
        } content: {
          VStack(alignment: .leading, spacing: Metrics.inner) {
            if checks.count < 2 { Text("Checked every 30 seconds. Points appear here as they are collected.").foregroundStyle(.secondary).frame(height: 80) }
            else {
                ZStack { Chart(checks, id: \.time) { c in
                    if let m = c.ms, c.status > 0, c.status < 500 { LineMark(x: .value("Time", c.time), y: .value("ms", m)).foregroundStyle(Color(nsColor: Theme.network)) }
                    else { PointMark(x: .value("Time", c.time), y: .value("ms", 0)).foregroundStyle(Color(nsColor: Theme.critical)).symbolSize(20) }
                }
                .chartXScale(domain: Date().addingTimeInterval(-shown.seconds)...Date())
                .chartYAxisLabel("ms").id(loaded).transition(.opacity) }.frame(height: 200)
            }
          }.padding(Metrics.cardPadding)
        }
        .onAppear { if target.isEmpty || !model.checks.watched.contains(target) { target = model.checks.watched.first ?? "" } }
    }
    private func span(_ m: Double) -> String { m < 1 ? "\(Int(m * 60))s" : m < 60 ? "\(Int(m))m" : "\(Int(m) / 60)h \(Int(m) % 60)m" }
    private func load() async {
        guard let h = model.history else { return }
        let rg = range, since = Date().addingTimeInterval(-rg.seconds), s = selected
        let t = target, buildSince = Date().addingTimeInterval(-max(range.seconds, 30 * 86400))
        let r = await Task.detached { (h.points(s, since: since), h.totals(since: since), h.builds(since: buildSince), t.isEmpty ? [] : h.checks(t, since: since)) }.value
        // A new range or project eases into place; the minute-by-minute refresh doesn't animate.
        let key = "\(rg.rawValue)|\(s)|\(t)"
        withAnimation(key == loaded ? nil : .easeInOut(duration: 0.35)) {
            points = r.0; totals = r.1; builds = r.2; checks = r.3; shown = rg; loaded = key
        }
    }
    private func chart(_ t: String, _ unit: String, _ c: NSColor, _ v: @escaping (HistoryPoint) -> Double) -> some View {
        VStack(alignment: .leading, spacing: Metrics.inner) {
            CardHeader(title: t) { Text(String(format: "peak %.1f%@", points.map(v).max() ?? 0, unit)).font(.caption).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText()) }
            // A new range fades in over the old one; morphing unrelated lines into each other looks broken.
            ZStack { Chart(points, id: \.time) { p in
                AreaMark(x: .value("Time", p.time), y: .value(t, v(p))).foregroundStyle(LinearGradient(colors: [Color(nsColor: c).opacity(0.3), Color(nsColor: c).opacity(0.02)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Time", p.time), y: .value(t, v(p))).foregroundStyle(Color(nsColor: c)).lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            .chartXScale(domain: Date().addingTimeInterval(-shown.seconds)...Date()).chartYScale(domain: .automatic(includesZero: true))
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { AxisGridLine(); AxisValueLabel(anchor: .top, collisionResolution: .greedy) } }
            .id(loaded).transition(.opacity) }
            .frame(height: 300)
        }.card(c)
    }
    private func export() {
        let p = NSSavePanel(); p.nameFieldStringValue = "history.csv"
        guard p.runModal() == .OK, let u = p.url else { return }
        let f = ISO8601DateFormatter()
        try? ("time,cpu_percent,memory_bytes\n" + points.map { "\(f.string(from: $0.time)),\($0.cpu),\(Int($0.memory))" }.joined(separator: "\n")).write(to: u, atomically: true, encoding: .utf8)
    }
}

struct BuildTimes: View {
    let runs: [BuildRun]
    @State private var all = false
    struct Row: Identifiable { let project: String, command: String; let runs: [BuildRun]; var id: String { project + command } }
    private static let columns = [ColumnSpec(title: "Project", width: 170), ColumnSpec(title: "Command", width: 180), ColumnSpec(title: "Runs", width: 44, alignment: .trailing),
                                  ColumnSpec(title: "Last", width: 64, alignment: .trailing), ColumnSpec(title: "Typical", width: 64, alignment: .trailing),
                                  ColumnSpec(title: "Change", width: 64, alignment: .trailing), ColumnSpec(title: "Recent runs")]
    var body: some View {
        let rows = Self.rows(runs), shown = all ? rows : Array(rows.prefix(15))
        SectionCard("Builds, installs and tests", detail: "\(runs.count) runs in the last 30 days") {
            VStack(spacing: 0) {
                ColumnHeader(columns: Self.columns)
                ForEach(shown) { r in row(r, last: r.id == shown.last?.id && shown.count == rows.count) }
                if shown.count < rows.count {
                    ShowAllButton(count: rows.count) { all = true }
                }
            }
        }
        .help("Timed from when the command started until it ended. Typical is the middle time of the earlier runs; Change compares the last run with it. While the window is hidden, short runs may be missed.")
    }
    private func row(_ r: Row, last: Bool) -> some View {
        let secs = r.runs.map(\.seconds), latest = secs.last ?? 0
        // Typical is the earlier runs' median, so Last, Typical and Change always agree.
        let earlier = secs.dropLast().sorted(), typical = earlier.isEmpty ? nil : earlier[earlier.count / 2]
        let change = typical.flatMap { $0 > 0 ? (latest - $0) / $0 : nil }
        return HoverRow(last: last) {
            Text(ProjectName.short(r.project)).lineLimit(1).truncationMode(.middle).frame(width: 170, alignment: .leading).help(r.project)
            Text(r.command).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.middle).frame(width: 180, alignment: .leading).help(r.command)
            Text("\(r.runs.count)").frame(width: 44, alignment: .trailing)
            Text(Self.time(latest)).frame(width: 64, alignment: .trailing)
            Text(typical.map(Self.time) ?? "–").foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
            Group {
                // Within a fifth either way is ordinary variation; beyond it, slower is red and faster green.
                if let change, abs(change) >= 0.2 {
                    Text(String(format: "%+.0f%%", change * 100)).foregroundStyle(Color(nsColor: change > 0 ? Tone.critical.color : Tone.good.color))
                } else { Text("–").foregroundStyle(.tertiary) }
            }.frame(width: 64, alignment: .trailing)
            Group {
                if secs.count > 1 { Sparkline(values: secs.suffix(20).map(Float.init), color: Color(nsColor: Theme.cpu)) }
                else { Text("One run").font(.caption).foregroundStyle(.tertiary) }
            }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 18)
        }
        .font(.callout).monospacedDigit()
    }
    static func time(_ s: Double) -> String { s < 60 ? String(format: "%.0fs", s) : "\(Int(s) / 60)m \(Int(s) % 60)s" }
    /// One row per project and command, most recently run first. Typed step by step to keep compile times short.
    static func rows(_ runs: [BuildRun]) -> [Row] {
        let groups: [String: [BuildRun]] = Dictionary(grouping: runs) { (r: BuildRun) -> String in r.project + "|" + r.command }
        var out: [Row] = []
        for list in groups.values {
            let sorted: [BuildRun] = list.sorted { (a: BuildRun, b: BuildRun) -> Bool in a.started < b.started }
            out.append(Row(project: sorted[0].project, command: sorted[0].command, runs: sorted))
        }
        return out.sorted { (a: Row, b: Row) -> Bool in (a.runs.last?.started ?? .distantPast) > (b.runs.last?.started ?? .distantPast) }
    }
}

// MARK: Storage

/// What developer tools keep on disk and what can go: it scans by itself once per launch, puts what is safe to clean
/// first, then caches and project folders, each listed once.
struct StorageScreen: View {
    let model: Model
    @ObservedObject var store: StorageStore
    @ObservedObject var live: Live
    @State private var allCaches = false
    @State private var allFolders = false
    @AppStorage("cleanupDays") private var days = 90
    var body: some View {
        let q = model.query.lowercased(), items = store.items.filter { q.isEmpty || $0.name.lowercased().contains(q) || $0.path.lowercased().contains(q) }
        let inCleanup = StorageAnalysis.cleanupPaths(store.cleanup)
        let caches = items.filter { $0.kind == "Cache" }, folders = items.filter { $0.kind == "Project" && !inCleanup.contains($0.path) }
        Screen {
            summary(items)
            NotesCard(notes: StorageAnalysis.notes(items: store.items, cleanup: store.cleanup, diskTotal: live.stats.diskTotal, diskFree: live.stats.diskFree), model: model,
                      working: store.scanning || store.finding ? "Scanning developer caches and project folders…" : nil)
            cleanup
            if !caches.isEmpty || !folders.isEmpty {
                HStack(alignment: .top, spacing: Metrics.gap) {
                    if !caches.isEmpty { list("Caches", caches, Theme.network, all: $allCaches) }
                    if !folders.isEmpty { list("Project folders", folders, Theme.disk, all: $allFolders) }
                }
            }
        }
        .onAppear { if !store.scanned && !store.scanning { scan() } } // once per launch, on first visit
    }

    /// The disk at a glance, like Overview's figures.
    private func summary(_ items: [StorageItem]) -> some View {
        let s = live.stats
        let caches = items.filter { $0.kind == "Cache" }.reduce(0) { $0 + $1.bytes }, folders = items.filter { $0.kind == "Project" }.reduce(0) { $0 + $1.bytes }
        let safe = store.cleanup?.compactMap(\.bytes).reduce(0, +)
        let biggest = items.max { $0.bytes < $1.bytes }
        return HStack(spacing: 0) {
            SummaryFigure(icon: "internaldrive", title: "Free", value: s.diskTotal > 0 ? Format.bytes(s.diskFree) : "–", s.diskTotal > 0 ? "of \(Format.bytes(s.diskTotal))" : "", Theme.disk)
            SummaryFigure(icon: "archivebox", title: "Caches", value: store.scanned || caches > 0 ? Format.bytes(caches) : "…", "developer tools", Theme.network)
            SummaryFigure(icon: "folder", title: "Project folders", value: store.scanned || folders > 0 ? Format.bytes(folders) : "…", "rebuildable", Theme.cpu)
            SummaryFigure(icon: "sparkles", title: "Safe to clean", value: safe.map { Format.bytes($0) } ?? "…", store.cleanup.map { "\($0.count) \($0.count == 1 ? "item" : "items")" } ?? "looking", Theme.memory)
        }.card()
    }

    @ViewBuilder private var cleanup: some View {
        if let c = store.cleanup {
            let folders = c.filter { if case .trash = $0.action { true } else { false } }
            let total = c.compactMap(\.bytes).reduce(0, +)
            SectionCard(title: "Safe to clean", detail: c.isEmpty ? nil : "\(c.count) · \(Format.bytes(total))") {
                HStack(spacing: 8) {
                    MenuPicker(options: [30, 60, 90], selection: Binding(get: { days }, set: { days = $0; model.storage.cleanup = nil; model.storage.findCleanup(projects: projects, docker: model.docker.available == true ? model.docker.client : nil) })) {
                        "Untouched for \($0) days"
                    }
                    .help("Dependency and build folders in projects untouched this long, plus old device files, simulators and Docker leftovers. Nothing goes without asking; folders go to the Bin.")
                    if folders.count > 1 {
                        Button("Move All to Bin") { store.trashAllFolders(ask: model.ask) }
                            .destructiveAction().controlSize(.small).disabled(!store.removing.isEmpty)
                            .help("Moves all \(folders.count) folders (\(Format.bytes(folders.compactMap(\.bytes).reduce(0, +)))) to the Bin")
                    }
                }
            } content: {
                VStack(spacing: 0) {
                    if c.isEmpty {
                        Text(store.cleanupNote ?? "Nothing to clean in projects untouched for \(days) days.").foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(Metrics.cardPadding)
                    }
                    ForEach(c) { i in
                        HoverRow(last: i.id == c.last?.id) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(i.title).lineLimit(1).truncationMode(.middle)
                                Text(i.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Text(i.bytes.map { Format.bytes($0) } ?? "–").monospacedDigit().foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                                .help(i.bytes == nil ? "Docker doesn't report this container's size." : "")
                            Group {
                                if store.removing.contains(i.id) { ProgressView().controlSize(.small) }
                                else { Button("Remove…") { store.remove(i, docker: model.docker.client, ask: model.ask) }.controlSize(.small).destructiveAction().fixedSize() }
                            }.frame(minWidth: Metrics.rowActions, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private var projects: String? { model.registry?.scope ?? [NSHomeDirectory() + "/dev", NSHomeDirectory() + "/Developer", NSHomeDirectory() + "/Projects"].first { FileManager.default.fileExists(atPath: $0) } }
    /// One action for everything: the size scan and the cleanup search together.
    private func scan() {
        model.storage.scan(projects)
        model.storage.findCleanup(projects: projects, docker: model.docker.available == true ? model.docker.client : nil)
    }

    private func list(_ t: String, _ items: [StorageItem], _ c: NSColor, all: Binding<Bool>) -> some View {
        let shown = all.wrappedValue ? items : Array(items.prefix(10))
        let top = Double(max(1, items.first?.bytes ?? 1))
        return SectionCard(title: t, detail: "\(items.count) · \(Format.bytes(items.reduce(0) { $0 + $1.bytes }))") {
            if t == "Caches" {
                if store.scanning || store.finding { ProgressView().controlSize(.small) }
                else { SquareIconButton("arrow.clockwise", "Scan again") { scan() }.controlSize(.small) }
            }
        } content: {
            VStack(spacing: 0) {
                ForEach(shown) { i in
                    HoverRow(last: i.id == shown.last?.id && shown.count == items.count) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(i.name).lineLimit(1).truncationMode(.middle).help(i.path)
                            FillBar(fraction: Double(i.bytes) / top, color: c) // across the row, so sizes compare at a glance
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 16)
                        Text(Format.bytes(i.bytes)).monospacedDigit().frame(width: 72, alignment: .trailing)
                        HStack(spacing: 6) {
                            if !i.hint.isEmpty { SquareIconButton("doc.on.doc", "Copy: \(i.hint)") { Format.copy(i.hint) } }
                            SquareIconButton("magnifyingglass", "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: i.path)]) }
                        }.frame(width: Metrics.rowActions, alignment: .trailing)
                    }
                }
                if items.count > 10 { ShowAllButton(count: items.count, expanded: all.wrappedValue) { all.wrappedValue.toggle() } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

// MARK: Project inspector

// MARK: Command palette

struct PaletteItem: Identifiable { let id: String, title: String, detail: String, icon: String; let run: () -> Void }

struct Palette: View {
    @ObservedObject var model: Model
    /// Set when shown in the global quick panel instead of the main window.
    var onClose: (() -> Void)? = nil
    var openMain: (() -> Void)? = nil
    @State private var text = ""
    @State private var index = 0
    @FocusState private var focused: Bool
    var body: some View {
        let items = Self.items(model, text)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "command").foregroundStyle(.secondary)
                TextField("Go to a screen, server, project, process or port", text: $text).textFieldStyle(.plain).font(.title3).focused($focused)
                    .onSubmit { run(items) }
                    .onKeyPress(.downArrow) { index = min(index + 1, max(0, items.count - 1)); return .handled }
                    .onKeyPress(.upArrow) { index = max(0, index - 1); return .handled }
                    .onExitCommand { close() }
            }.padding(14)
            Divider()
            if items.isEmpty { Text("No matches").foregroundStyle(.secondary).padding(20) }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(items) { i in
                            let on = items.indices.contains(index) && items[index].id == i.id
                            Button { perform(i) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: i.icon).frame(width: 20).foregroundStyle(on ? Color.accentColor : .secondary)
                                    Text(i.title).fontWeight(on ? .semibold : .regular).lineLimit(1)
                                    Spacer()
                                    Text(i.detail).foregroundStyle(.secondary).lineLimit(1)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .background { if on { SelectionHighlight() } } // the same glass as the sidebar's current item
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).id(i.id)
                        }
                    }.padding(8)
                }.frame(maxHeight: 360).fixedSize(horizontal: false, vertical: true)
                    .onChange(of: index) { if items.indices.contains(index) { proxy.scrollTo(items[index].id) } }
            }
        }
        .frame(width: 620).floatingSurface(cornerRadius: 20).shadow(color: .black.opacity(0.18), radius: 24, y: 10)
        .onAppear {
            focused = true
            // In the quick panel the window becomes key just after this; ask again so typing lands in the field.
            DispatchQueue.main.async { focused = true }
            // The demo tour types into the palette, one key at a time.
            if let seed = model.paletteSeed {
                model.paletteSeed = nil
                Task { for c in seed { try? await Task.sleep(for: .milliseconds(160)); text.append(c) } }
            }
        }
        .onChange(of: text) { index = 0 }
    }
    private func run(_ items: [PaletteItem]) { guard items.indices.contains(index) else { return }; perform(items[index]) }
    private func close() { if let onClose { onClose() } else { model.palette = false } }
    private func perform(_ i: PaletteItem) {
        close()
        // From the quick panel, anything that changes screen needs the main window.
        if let openMain, i.id.hasPrefix("s") || i.id.hasPrefix("p") || i.id.hasPrefix("q") { openMain() }
        i.run()
    }

    static func items(_ m: Model, _ text: String) -> [PaletteItem] {
        var out: [PaletteItem] = [], procs = m.live.snapshot?.procs ?? []
        // Screens in the sidebar's order; the process tree, a view of Processes, after them.
        for s in Section.sidebar + [.tree] where s.shown { out.append(.init(id: "s" + s.rawValue, title: s.rawValue, detail: "Go to", icon: s.icon) { m.show(s) }) }
        for s in Server.all(procs) where DevServer.matches(s.proc) {
            let n = m.docker.container(s)?.name ?? s.proc.project ?? s.proc.label
            if !DevServer.isService(s.proc), let u = s.url { out.append(.init(id: "o" + s.id, title: "Open \(n) :\(s.port)", detail: s.proc.label, icon: "safari") { NSWorkspace.shared.open(u) }) }
            if !DevServer.isContainerHost(s.proc) || m.docker.container(s) != nil { out.append(.init(id: "x" + s.id, title: "Stop \(n) :\(s.port)", detail: s.proc.label, icon: "stop.circle") { m.stopServer(s) }) }
        }
        for u in ProjectUsage.all(procs).sorted(by: { $0.name < $1.name }) {
            if let e = Integrations.editor { out.append(.init(id: "e" + u.root, title: "Open \(u.name) in \(e.name)", detail: "Project", icon: "chevron.left.forwardslash.chevron.right") { Integrations.open(u.root, in: e) }) }
            if let t = Integrations.terminal { out.append(.init(id: "t" + u.root, title: "Open \(u.name) in \(t.name)", detail: "Project", icon: "terminal") { Integrations.open(u.root, in: t) }) }
            if Module.git.isOn, let g = m.git.info[u.root] { out.append(.init(id: "g" + u.root, title: "Commit, pull or push \(u.name)", detail: g.summary, icon: "arrow.triangle.branch") { m.openProject(u.root, tab: .git) }) }
            if let r = m.git.info[u.root]?.remote { out.append(.init(id: "r" + u.root, title: "Open \(u.name) repository", detail: r.host ?? "", icon: "arrow.triangle.branch") { NSWorkspace.shared.open(r) }) }
        }
        if Module.domains.isOn {
            let d = m.localDomains
            for r in d.routes where r.enabled {
                out.append(.init(id: "d" + r.id, title: "Open \(r.sampleHost)", detail: d.url(r), icon: "link") { if let u = URL(string: d.url(r)) { NSWorkspace.shared.open(u) } })
                out.append(.init(id: "sT" + r.id, title: "Test \(r.domain)", detail: "Domain", icon: "stethoscope") { m.show(.domains); d.runTest(r.domain) })
            }
            if !d.installed { out.append(.init(id: "sSetup", title: "Set up local domains with HTTPS", detail: "Domains", icon: "lock.shield") { m.show(.domains); d.setUp() }) }
            else if d.trust != .trusted { out.append(.init(id: "sTrust", title: "Trust Devtop's certificate authority", detail: "HTTPS", icon: "lock.shield") { d.trustAuthority() }) }
        }
        for a in Integrations.others + Integrations.database { out.append(.init(id: "a" + a.bundle, title: "Open \(a.name)", detail: "App", icon: "app") { Integrations.launch(a) }) }
        out.append(.init(id: "pause", title: m.paused ? "Resume updates" : "Pause updates", detail: "", icon: m.paused ? "play" : "pause") { m.paused.toggle() })
        out.append(.init(id: "sGuide", title: "Open the setup guide", detail: "Projects, features, addresses and agents, step by step", icon: "list.number") { m.showSetup() })
        out.append(.init(id: "qdiag", title: "Diagnose: why is my Mac slow?", detail: "10-second check", icon: "stethoscope") { m.diagnoseSheet = true })
        for st in Module.stacks.isOn ? m.stacks.stacks : [] {
            out.append(.init(id: "k" + st.root, title: "Start \(st.name) stack", detail: st.parts.map(\.name).joined(separator: ", "), icon: "play.rectangle") { m.stacks.start(st, procs: m.live.snapshot?.procs ?? []) })
            out.append(.init(id: "K" + st.root, title: "Stop \(st.name) stack", detail: "", icon: "stop.circle") { m.stacks.stop(st, model: m) })
        }
        // "3000", ":3000" or "who 3000": what is on that port.
        let digits = text.lowercased().replacingOccurrences(of: "who", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " :"))
        if let port = UInt16(digits) {
            let on = procs.filter { $0.listeners.contains { $0.port == port } }
            var hits = on.map { p in PaletteItem(id: "p\(p.pid)", title: ":\(port) is \(p.label)", detail: "PID \(p.pid)\(p.project.map { " · \($0)" } ?? "") · \(Format.memory(p.memory))", icon: "network") { m.inspect(p.key) } }
            if on.isEmpty { hits.append(.init(id: "free\(port)", title: ":\(port) is free", detail: m.registry?.owner(port).map { "Registered to \($0)" } ?? "Not registered", icon: "checkmark.circle") {}) }
            else if let o = m.registry?.owner(port) { hits.append(.init(id: "own\(port)", title: "Registered to \(o)", detail: m.registryFromStacks ? "Devtop's port list" : "PORTS.md", icon: "tag") {}) }
            return hits
        }
        let words = text.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return out }
        out = out.filter { i in let h = (i.title + " " + i.detail).lowercased(); return words.allSatisfy { h.contains($0) } }
        let q = Query(text)
        procs = procs.filter(q.matches).sorted { ($0.cpu ?? 0) > ($1.cpu ?? 0) }
        for p in procs.prefix(8) { out.append(.init(id: "p\(p.pid)", title: p.label, detail: "PID \(p.pid)\(p.project.map { " · \($0)" } ?? "")", icon: "gearshape") { m.inspect(p.key) }) }
        return out
    }
}

