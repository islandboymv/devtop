import Charts
import Engine
import SwiftUI

struct FolderButtons: View {
    let folder: String
    var body: some View {
        HStack(spacing: 10) {
            if let e = Integrations.editor { IconButton("chevron.left.forwardslash.chevron.right", "Open in \(e.name)") { Integrations.open(folder, in: e) } }
            if let t = Integrations.terminal { IconButton("terminal", "Open in \(t.name)") { Integrations.open(folder, in: t) } }
            IconButton("folder", "Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: folder)) }
        }.buttonStyle(.borderless)
    }
}

// MARK: Agents

struct AgentsScreen: View {
    let model: Model
    @ObservedObject var store: DigestStore
    @ObservedObject var git: GitStore
    @ObservedObject var extras: ExtrasStore
    var body: some View {
        let a = store.digest.agents.filter { Query(model.query).matches($0.proc) }
        let recent = extras.records.filter { ($0.ended ?? Date()) > Date().addingTimeInterval(-86400) }.sorted { $0.start > $1.start }
        if a.isEmpty && recent.isEmpty && extras.leftovers.isEmpty { Empty(title: "No coding agents running", icon: "sparkles", text: "Terminal coding agents such as Codex, Gemini CLI and Aider appear here while they run.") }
        else {
            Screen {
                if !a.isEmpty {
                    ScreenNote("\(a.count) running · \(a.filter(\.working).count) working · \(Format.memory(a.reduce(0) { $0 + $1.memory })) in total")
                    CardGrid(count: a.count, minimum: 340) {
                        ForEach(a) { AgentCard(session: $0, model: model, git: $0.projectRoot.flatMap { git.info[$0] }) }
                    }
                }
                if !extras.leftovers.isEmpty { LeftoversView(model: model, leftovers: extras.leftovers) }
                if !recent.isEmpty { AgentTimeline(records: Array(recent.prefix(24))) }
            }
        }
    }
}

struct LeftoversView: View {
    let model: Model, leftovers: [Leftover]
    var body: some View {
        Block(title: "Left running", count: leftovers.count) {
            VStack(spacing: Metrics.inner) {
                ForEach(leftovers) { l in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            ProcessLine(proc: l.proc, detail: l.proc.listeners.isEmpty ? nil : Set(l.proc.listeners.map(\.port)).sorted().map { ":\($0)" }.joined(separator: " "),
                                        value: "PID \(String(l.proc.pid)) · up \(Format.uptime(l.proc.key)) · \(Format.memory(l.proc.memory))")
                            Text(l.reason).font(.caption).foregroundStyle(.secondary).padding(.leading, Metrics.icon + 8)
                            if let q = l.idleFor() {
                                Label("Idle for \(q): no CPU or disk work", systemImage: "moon.zzz").font(.caption).foregroundStyle(.secondary)
                                    .padding(.leading, Metrics.icon + 8).help("Probably safe to stop if you don't need it")
                            }
                            Text(l.proc.cwd).font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle).padding(.leading, Metrics.icon + 8)
                        }
                        HStack {
                            Button("Inspect") { model.inspect(l.proc.key) }.secondaryAction()
                            Button("Stop…") { model.stopTree(l.proc) }.secondaryAction()
                        }.controlSize(.small)
                    }
                }
            }.card(Theme.memory)
        }
    }
}

struct AgentTimeline: View {
    let records: [AgentRecord]
    var body: some View {
        // The axis covers what the title says, so a session running for days starts at the left edge instead of stretching it.
        let now = Date(), from = max(now.addingTimeInterval(-86400), min(records.map(\.began).min() ?? now, now.addingTimeInterval(-3600)))
        Block(title: "Sessions, last 24 hours", count: records.count) {
            VStack(spacing: 0) {
                row { Text("Session") } lane: { TimeAxis(from: from, to: now) } values: { ("Working", "Length", "Processes", "Ports") }
                    .font(.caption).foregroundStyle(.secondary).padding(.bottom, 8)
                ForEach(records) { r in
                    Divider()
                    row {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Circle().fill(r.ended == nil ? Color(nsColor: Theme.disk) : Color.secondary.opacity(0.35)).frame(width: 7, height: 7)
                                    .help(r.ended == nil ? "Running" : "Ended")
                                Text(r.name ?? "No project").fontWeight(.medium).lineLimit(1)
                            }
                            Text("\(r.tool) · \(times(r, now))").font(.caption).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 13)
                        }
                    } lane: { SessionLane(record: r, from: from, to: now).frame(height: 18) } values: {
                        (span(r.workingSeconds), span((r.ended ?? now).timeIntervalSince(r.began)), r.children.count >= 200 ? "200+" : "\(r.children.count)", r.ports.map { ":\($0)" }.joined(separator: " "))
                    }
                    .font(.callout).monospacedDigit().padding(.vertical, 9)
                    .opacity(r.ended == nil ? 1 : 0.7)
                }
            }.card()
        }
    }
    /// One line of the chart: the session, its lane (the only part that stretches), then fixed columns so every row lines up.
    private func row<L: View, M: View>(@ViewBuilder _ label: () -> L, @ViewBuilder lane: () -> M, values: () -> (String, String, String, String)) -> some View {
        let v = values()
        return HStack(spacing: 16) {
            label().frame(width: 220, alignment: .leading)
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

/// Whole hours to mark on a session axis: every 1, 2, 3 or 6 hours depending on how much it covers.
enum TimeTicks {
    static func make(_ from: Date, _ to: Date) -> [Date] {
        let hours = to.timeIntervalSince(from) / 3600
        let step = hours <= 3 ? 1 : hours <= 8 ? 2 : hours <= 14 ? 3 : 6
        let cal = Calendar.current
        guard var t = cal.dateInterval(of: .hour, for: from)?.end else { return [] }
        while cal.component(.hour, from: t) % step != 0 { t = t.addingTimeInterval(3600) }
        var out: [Date] = []
        while t < to { out.append(t); t = t.addingTimeInterval(Double(step) * 3600) }
        return out
    }
}

/// Clock times above the session lanes, ending in "now".
struct TimeAxis: View {
    let from: Date, to: Date
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, total = to.timeIntervalSince(from)
            ZStack(alignment: .topLeading) {
                ForEach(TimeTicks.make(from, to), id: \.self) { t in
                    let x = w * t.timeIntervalSince(from) / total
                    if x > 18, x < w - 44 { Text(t.formatted(date: .omitted, time: .shortened)).fixedSize().position(x: x, y: 7) }
                }
                Text("now").fixedSize().position(x: w - 12, y: 7)
            }
        }.frame(height: 14)
    }
}

/// One session across the axis: a quiet track while it ran, green where it was working.
struct SessionLane: View {
    let record: AgentRecord, from: Date, to: Date
    var body: some View {
        let green = Color(nsColor: Theme.disk), ticks = TimeTicks.make(from, to)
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
    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inner) {
            CardHeader(title: session.project ?? "No project", icon: Icons.icon(session.proc)) {
                Pill(session.working ? "Working" : "Idle", session.working ? .good : .neutral)
            }
            Text("\(session.tool) · PID \(String(session.proc.pid)) · up \(Format.uptime(session.proc.key))").font(.caption).foregroundStyle(.secondary)
            if let git { Label(git.summary, systemImage: "arrow.triangle.branch").font(.caption).foregroundStyle(git.dirty ? Color(nsColor: Theme.memory) : .secondary).lineLimit(1) }
            HStack(spacing: 18) {
                KeyValue("CPU", Format.cpu(session.cpu)); KeyValue("Memory", Format.memory(session.memory)); KeyValue("Started", session.children.count == 1 ? "1 process" : "\(session.children.count) processes")
            }
            if !session.children.isEmpty {
                Divider()
                ForEach(session.children.sorted { ($0.cpu ?? 0, $0.memory ?? 0) > ($1.cpu ?? 0, $1.memory ?? 0) }.prefix(6), id: \.key) { p in
                    Button { model.inspect(p.key) } label: {
                        ProcessLine(proc: p, detail: p.command, value: "\(Format.cpu(p.cpu))  \(Format.memory(p.memory))")
                    }.buttonStyle(.plain)
                }
                if session.children.count > 6 { Text("and \(session.children.count - 6) more").font(.caption).foregroundStyle(.secondary) }
            }
            CardActions {
                FolderButtons(folder: session.projectRoot ?? session.proc.cwd)
            } trailing: {
                Button("Inspect") { model.inspect(session.proc.key) }.secondaryAction()
                Button("Stop…") { model.stopTree(session.proc) }.secondaryAction()
            }
        }.card(session.working ? Theme.disk : nil, fill: true)
    }
}

// MARK: Docker

struct DockerScreen: View {
    let model: Model
    @ObservedObject var store: DockerStore
    @State private var logs: Container?
    var body: some View {
        let q = model.query.lowercased()
        let list = store.containers.filter { q.isEmpty || $0.name.lowercased().contains(q) || $0.image.lowercased().contains(q) || ($0.compose ?? "").lowercased().contains(q) || $0.ports.contains { String($0) == q } }
        Group {
            if store.available == nil { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if store.available == false {
                VStack(spacing: Metrics.gap) {
                    Empty(title: "Docker isn't running", icon: "shippingbox", text: "Start Docker Desktop, OrbStack or Colima to see your containers.").frame(maxHeight: 220)
                    ForEach(Integrations.others.filter { ["Docker", "OrbStack"].contains($0.name) }) { a in Button("Open \(a.name)") { Integrations.launch(a) }.primaryAction() }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if list.isEmpty { Empty(title: q.isEmpty ? "No containers" : "No matches", icon: "shippingbox", text: q.isEmpty ? "Containers appear here once you create them." : "No container matches this search.") }
            else {
                Screen {
                    if let e = store.error { Notice(symbol: "exclamationmark.triangle", tone: .critical, title: "Docker reported a problem", text: e).card(Theme.critical) }
                    ScreenNote("\(list.filter(\.running).count) running · \(Format.memory(list.reduce(0) { $0 + ($1.memory ?? 0) })) in total")
                    // One grid for every container so single-container projects share rows; each card names its project.
                    CardGrid(count: list.count, minimum: 330, maximum: 620) {
                        ForEach(ordered(list)) { c in ContainerCard(container: c, busy: store.busy.contains(c.id), model: model) { logs = c } }
                    }
                }
            }
        }
        .onAppear { store.refresh(every: 0, force: true) }
        .sheet(item: $logs) { LogSheet(container: $0, store: store) }
        .onReceive(NotificationCenter.default.publisher(for: Tour.open)) { n in if n.object as? String == "dockerLogs" { logs = store.containers.first } else if n.object as? String == "close" { logs = nil } }
    }
    /// Running first, then by compose project (standalone last), then name, so a project's containers sit together.
    private func ordered(_ l: [Container]) -> [Container] {
        l.sorted { a, b in
            if a.running != b.running { return a.running }
            let pa = a.compose ?? "~", pb = b.compose ?? "~"
            return pa != pb ? pa < pb : a.name < b.name
        }
    }
}

struct ContainerCard: View {
    let container: Container, busy: Bool, model: Model
    let showLogs: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inner) {
            CardHeader(title: container.name) { Pill(container.state.capitalized, container.running ? .good : .neutral) }
            HStack(spacing: 6) {
                Label(container.compose ?? "Standalone", systemImage: container.compose == nil ? "shippingbox" : "square.stack.3d.up")
                    .foregroundStyle(Color(nsColor: Theme.cpu)).lineLimit(1).layoutPriority(1)
                Text("·").foregroundStyle(.tertiary)
                Text(container.image).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }.font(.caption)
            HStack(spacing: 14) {
                Text(container.status).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if container.running { Text(Format.cpu(container.cpu)); Text(Format.memory(container.memory)) }
            }.font(.caption).monospacedDigit()
            CardActions {
                ForEach(container.ports, id: \.self) { p in Link(destination: URL(string: "http://localhost:\(p)")!) { Text(verbatim: ":\(p)").monospacedDigit() } }
            } trailing: {
                if busy { ProgressView().controlSize(.small) }
                else {
                    if let f = container.folder { IconButton("chevron.left.forwardslash.chevron.right", "Open compose folder") { Integrations.open(f, in: Integrations.editor) } }
                    IconButton("text.alignleft", "Logs") { showLogs() }
                    if container.running {
                        IconButton("arrow.clockwise", "Restart") { model.confirm(.restart, container) }
                        IconButton("stop.circle", "Stop") { model.confirm(.stop, container) }
                    } else { IconButton("play.circle", "Start") { model.docker.perform(.start, container) } }
                }
            }
        }.card(container.running ? Theme.disk : nil, fill: true)
    }
}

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
    enum Range: String, CaseIterable, Identifiable { case hour = "1h", day = "24h", week = "7d", month = "30d"; var id: String { rawValue }; var seconds: Double { [3600, 86400, 604800, 2592000][Self.allCases.firstIndex(of: self)!] } }
    @State private var range = Range.day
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
                ScreenBar {
                    MenuPicker(options: [History.system] + totals.map(\.project), selection: $selected) {
                        $0 == History.system ? "This Mac" : ($0 as NSString).lastPathComponent
                    }.frame(maxWidth: 300, alignment: .leading)
                } trailing: {
                    Picker("Range", selection: $range) { ForEach(Range.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().fixedSize() // the system control, glass on macOS 26
                    Button { export() } label: { Label("Export CSV", systemImage: "square.and.arrow.up") }.secondaryAction().disabled(points.isEmpty)
                }
                if model.history == nil { Empty(title: "History is unavailable", icon: "chart.xyaxis.line", text: "The history file could not be opened.") }
                else if points.count < 2 { Empty(title: "Collecting history", icon: "chart.xyaxis.line", text: "One point is saved each minute while the app runs. Come back in a few minutes.").frame(height: 220) }
                else {
                    CardGrid(count: 2, minimum: 460) {
                        chart("CPU", "%", Theme.cpu) { $0.cpu }
                        chart("Memory", " GB", Theme.memory) { $0.memory / 1_073_741_824 }
                    }
                }
                if !builds.isEmpty { BuildTimes(runs: builds) }
                if !model.checks.watched.isEmpty { responses }
                if !totals.isEmpty {
                    Block(title: "Projects", count: totals.count) { Card {
                        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 9) {
                            GridRow { Text("Project"); Text("Active").gridColumnAlignment(.trailing); Text("CPU time").gridColumnAlignment(.trailing); Text("Average CPU").gridColumnAlignment(.trailing); Text("Peak memory").gridColumnAlignment(.trailing) }
                                .font(.caption).foregroundStyle(.secondary)
                            ForEach(totals) { t in
                                GridRow {
                                    Button { selected = t.project } label: { Text((t.project as NSString).lastPathComponent).fontWeight(selected == t.project ? .semibold : .regular).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
                                    Text(span(Double(t.minutes))); Text(span(t.averageCPU / 100 * Double(t.minutes))); Text(Format.cpu(t.averageCPU)); Text(Format.memory(UInt64(t.peakMemory)))
                                }.monospacedDigit()
                            }
                        }
                    } }
                }
        }
        .onReceive(NotificationCenter.default.publisher(for: Tour.historyRange)) { n in
            if let r = (n.object as? String).flatMap(Range.init(rawValue:)) { withAnimation(.snappy(duration: 0.3)) { range = r } }
        }
        .task(id: "\(range.rawValue)|\(selected)|\(target)|\(model.extras.builds)") { while !Task.isCancelled { await load(); try? await Task.sleep(for: .seconds(60)) } }
    }

    @ViewBuilder private var responses: some View {
        let ok = checks.filter { $0.status > 0 && $0.status < 500 }, ms = ok.compactMap(\.ms).sorted()
        let failed = checks.count - ok.count
        Block(title: "Response time") {
          VStack(alignment: .leading, spacing: Metrics.inner) {
            CardHeader(title: "Server") {
                MenuPicker(options: model.checks.watched, selection: $target) { ":" + $0.dropFirst(5) }
                if !ms.isEmpty { Text("median \(Int(ms[ms.count / 2])) ms · slowest \(Int(ms.last!)) ms").font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                if failed > 0 { Pill("\(failed) failed", .critical) }
            }
            if checks.count < 2 { Text("Checked every 30 seconds. Points appear here as they are collected.").foregroundStyle(.secondary).frame(height: 80) }
            else {
                ZStack { Chart(checks, id: \.time) { c in
                    if let m = c.ms, c.status > 0, c.status < 500 { LineMark(x: .value("Time", c.time), y: .value("ms", m)).foregroundStyle(Color(nsColor: Theme.network)) }
                    else { PointMark(x: .value("Time", c.time), y: .value("ms", 0)).foregroundStyle(Color(nsColor: Theme.critical)).symbolSize(20) }
                }
                .chartXScale(domain: Date().addingTimeInterval(-shown.seconds)...Date())
                .chartYAxisLabel("ms").id(loaded).transition(.opacity) }.frame(height: 200)
            }
          }.card(Theme.network)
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
    struct Row: Identifiable { let project: String, command: String; let runs: [BuildRun]; var id: String { project + command } }
    var body: some View {
        let rows = Self.rows(runs)
        Block(title: "Builds, installs and tests", count: rows.count) {
            Card {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 9) {
                    GridRow { Text("Project"); Text("Command"); Text("Runs").gridColumnAlignment(.trailing); Text("Last").gridColumnAlignment(.trailing); Text("Typical").gridColumnAlignment(.trailing); Text("Change").gridColumnAlignment(.trailing); Text("Recent runs") }
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(rows.prefix(30)) { r in
                        let secs = r.runs.map(\.seconds), median = secs.sorted()[secs.count / 2], last = secs.last ?? 0
                        let earlier = secs.dropLast().sorted(), base = earlier.isEmpty ? nil : earlier[earlier.count / 2]
                        GridRow {
                            Text((r.project as NSString).lastPathComponent).lineLimit(1)
                            Text(r.command).font(.system(.callout, design: .monospaced)).lineLimit(1)
                            Text("\(r.runs.count)")
                            Text(Self.time(last))
                            Text(Self.time(median)).foregroundStyle(.secondary)
                            if let base, base > 0 {
                                let change = (last - base) / base
                                Text(abs(change) < 0.1 ? "–" : String(format: "%+.0f%%", change * 100))
                                    .foregroundStyle(change > 0.25 ? Color(nsColor: Theme.critical) : change < -0.1 ? Color(nsColor: Theme.disk) : .secondary)
                            } else { Text("–").foregroundStyle(.secondary) }
                            Sparkline(values: secs.suffix(20).map(Float.init), color: Color(nsColor: Theme.cpu)).frame(width: 110, height: 18)
                        }.monospacedDigit().font(.callout)
                    }
                }
            }
            ScreenNote("Timed from when the command started until it ended. While the window is hidden, short runs may be missed.").font(.caption)
        }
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

struct StorageScreen: View {
    let model: Model
    @ObservedObject var store: StorageStore
    var body: some View {
        let q = model.query.lowercased(), items = store.items.filter { q.isEmpty || $0.name.lowercased().contains(q) }
        Group {
            if items.isEmpty && !store.scanning {
                VStack(spacing: Metrics.section) {
                    Empty(title: store.scanned ? "Nothing large found" : "See what developer tools are storing", icon: "externaldrive",
                          text: "Scans caches and rebuildable project folders such as node_modules. Nothing is deleted.").frame(maxHeight: 220)
                    Button("Scan") { scan() }.primaryAction()
                    cleanup.frame(maxWidth: 820)
                }.padding(Metrics.page).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Screen {
                    ScreenBar {
                        ScreenNote("\(Format.bytes(items.reduce(0) { $0 + $1.bytes })) in \(items.count) places")
                        if store.scanning { ProgressView().controlSize(.small) }
                    } trailing: {
                        if store.scanning { Button("Cancel") { store.cancel() }.secondaryAction() } else { Button("Scan Again") { scan() }.secondaryAction() }
                    }
                    CardGrid(count: Set(items.map(\.kind)).count, minimum: 480) {
                        list("Caches", items.filter { $0.kind == "Cache" }, Theme.network)
                        list("Project folders", items.filter { $0.kind == "Project" }, Theme.disk)
                    }
                    cleanup
                }
            }
        }
    }
    @ViewBuilder private var cleanup: some View {
        VStack(alignment: .leading, spacing: Metrics.inner) {
            CardHeader(title: "Safe to clean", detail: store.cleanup.map { "\($0.count) · \(Format.bytes($0.compactMap(\.bytes).reduce(0, +)))" }) {
                if store.finding { ProgressView().controlSize(.small) }
                Button(store.cleanup == nil ? "Find" : "Look Again") { store.findCleanup(projects: projects, docker: model.docker.available == true ? model.docker.client : nil) }
                    .controlSize(.small).secondaryAction().disabled(store.finding)
            }
            Text("Build folders in projects untouched for 90 days, old device support files, unavailable simulators, stopped containers and untagged images. Folders go to the Bin.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let note = store.cleanupNote { Text(note).font(.caption).foregroundStyle(.secondary) }
            if let c = store.cleanup {
                if c.isEmpty { InfoRow(tone: .good, symbol: "checkmark.circle", title: "Nothing to clean up.") }
                VStack(spacing: Metrics.inner) {
                    ForEach(c) { i in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) { Text(i.title).lineLimit(1).truncationMode(.middle); Text(i.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                            Spacer()
                            if let b = i.bytes { Text(Format.bytes(b)).monospacedDigit() }
                            if store.removing.contains(i.id) { ProgressView().controlSize(.small) }
                            else { Button("Remove…") { store.remove(i, docker: model.docker.client, ask: model.ask) }.controlSize(.small).secondaryAction() }
                        }
                    }
                }
            }
        }.card(Theme.memory)
    }
    private var projects: String? { model.registry?.scope ?? [NSHomeDirectory() + "/dev", NSHomeDirectory() + "/Developer", NSHomeDirectory() + "/Projects"].first { FileManager.default.fileExists(atPath: $0) } }
    private func scan() { model.storage.scan(model.registry?.scope ?? [NSHomeDirectory() + "/dev", NSHomeDirectory() + "/Developer", NSHomeDirectory() + "/Projects"].first { FileManager.default.fileExists(atPath: $0) }) }
    @ViewBuilder private func list(_ t: String, _ items: [StorageItem], _ c: NSColor) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Metrics.inner) {
                CardHeader(title: t) { Text(Format.bytes(items.reduce(0) { $0 + $1.bytes })).foregroundStyle(.secondary).monospacedDigit() }
                ForEach(items.prefix(40)) { i in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(i.name).lineLimit(1).truncationMode(.middle).help(i.path)
                            GeometryReader { g in
                                Capsule().fill(Color(nsColor: c).opacity(0.14))
                                Capsule().fill(Color(nsColor: c)).frame(width: max(3, g.size.width * CGFloat(Double(i.bytes) / Double(max(1, items.first?.bytes ?? 1)))))
                            }.frame(height: 5)
                        }
                        Text(Format.bytes(i.bytes)).monospacedDigit().frame(width: 72, alignment: .trailing)
                        IconButton("doc.on.doc", i.hint.isEmpty ? "" : "Copy: \(i.hint)") { Format.copy(i.hint) }.opacity(i.hint.isEmpty ? 0 : 1).disabled(i.hint.isEmpty)
                        IconButton("magnifyingglass", "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: i.path)]) }
                    }.buttonStyle(.borderless)
                }
            }.card(c)
        }
    }
}

// MARK: Project inspector

struct ProjectInspector: View {
    let root: String, model: Model
    @ObservedObject var live: Live
    @ObservedObject var git: GitStore
    @State private var points: [HistoryPoint] = []
    var body: some View {
        let procs = model.procs(in: root), u = ProjectUsage(root: root, procs: procs), g = git.info[root]
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                InspectorHeader(symbol: "folder.fill", title: u.name, subtitle: root)
                if let g { Label(g.summary, systemImage: "arrow.triangle.branch").font(.callout).foregroundStyle(g.dirty ? Color(nsColor: Theme.memory) : .secondary) }
                FolderButtons(folder: root)
                InspectorSection(title: "Open") {
                    if let e = Integrations.editor { Button("Open in \(e.name)") { Integrations.open(root, in: e) } }
                    if let t = Integrations.terminal { Button("Open in \(t.name)") { Integrations.open(root, in: t) } }
                    ForEach(Integrations.gitClients) { c in Button("Open in \(c.name)") { Integrations.open(root, in: c) } }
                    if let r = g?.remote { Button("Open Repository") { NSWorkspace.shared.open(r) }; Button("Open Pull Requests") { NSWorkspace.shared.open(r.appendingPathComponent(r.host == "gitlab.com" ? "-/merge_requests" : "pulls")) } }
                    if let h = Integrations.herdSite(root) { Button("Open \(h.host ?? "site")") { NSWorkspace.shared.open(h) } }
                    Button("Copy Report") { Format.copy(Integrations.report(u.name, procs, git: g)) }
                }.buttonStyle(.link)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack { Stat(name: "CPU", value: Format.cpu(u.cpu), color: Theme.cpu); Stat(name: "Memory", value: Format.memory(u.memory), color: Theme.memory) }
                if points.count > 2 {
                    InspectorSection(title: "Memory, last 24 hours") {
                        Sparkline(values: points.map { Float($0.memory) }, color: Color(nsColor: Theme.memory)).frame(height: 48)
                    }
                }
                InspectorSection(title: "Processes") {
                    ForEach(procs.sorted { ($0.memory ?? 0) > ($1.memory ?? 0) }.prefix(20), id: \.key) { p in
                        Button { model.inspect(p.key) } label: { ProcessLine(proc: p, value: Format.memory(p.memory)) }.buttonStyle(.plain)
                    }
                }
                Button("Stop Project Processes…") { model.stopProject(u) }.controlSize(.small).secondaryAction()
            }.padding(Metrics.page).frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: root) { if let h = model.history { let r = root; points = await Task.detached { h.points(r, since: Date().addingTimeInterval(-86400), buckets: 96) }.value } }
    }
}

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
                                    Image(systemName: i.icon).frame(width: 20).foregroundStyle(on ? .white : .secondary)
                                    Text(i.title).lineLimit(1)
                                    Spacer()
                                    Text(i.detail).foregroundStyle(on ? .white.opacity(0.8) : .secondary).lineLimit(1)
                                }
                                .foregroundStyle(on ? .white : .primary).padding(.horizontal, 10).padding(.vertical, 7)
                                .background(on ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
                            }.buttonStyle(.plain).id(i.id)
                        }
                    }.padding(8)
                }.frame(maxHeight: 360).fixedSize(horizontal: false, vertical: true)
                    .onChange(of: index) { if items.indices.contains(index) { proxy.scrollTo(items[index].id) } }
            }
        }
        .frame(width: 620).glassSurface(cornerRadius: 20).shadow(color: .black.opacity(0.18), radius: 24, y: 10)
        .onAppear {
            focused = true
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
        for s in Section.allCases where s.shown { out.append(.init(id: "s" + s.rawValue, title: s.rawValue, detail: "Go to", icon: s.icon) { m.show(s) }) }
        for s in Server.all(procs) where DevServer.matches(s.proc) {
            let n = m.docker.container(s)?.name ?? s.proc.project ?? s.proc.label
            if !DevServer.isService(s.proc), let u = s.url { out.append(.init(id: "o" + s.id, title: "Open \(n) :\(s.port)", detail: s.proc.label, icon: "safari") { NSWorkspace.shared.open(u) }) }
            if !DevServer.isContainerHost(s.proc) || m.docker.container(s) != nil { out.append(.init(id: "x" + s.id, title: "Stop \(n) :\(s.port)", detail: s.proc.label, icon: "stop.circle") { m.stopServer(s) }) }
        }
        for u in ProjectUsage.all(procs).sorted(by: { $0.name < $1.name }) {
            if let e = Integrations.editor { out.append(.init(id: "e" + u.root, title: "Open \(u.name) in \(e.name)", detail: "Project", icon: "chevron.left.forwardslash.chevron.right") { Integrations.open(u.root, in: e) }) }
            if let t = Integrations.terminal { out.append(.init(id: "t" + u.root, title: "Open \(u.name) in \(t.name)", detail: "Project", icon: "terminal") { Integrations.open(u.root, in: t) }) }
            if let r = m.git.info[u.root]?.remote { out.append(.init(id: "r" + u.root, title: "Open \(u.name) repository", detail: r.host ?? "", icon: "arrow.triangle.branch") { NSWorkspace.shared.open(r) }) }
        }
        for a in Integrations.others + Integrations.database { out.append(.init(id: "a" + a.bundle, title: "Open \(a.name)", detail: "App", icon: "app") { Integrations.launch(a) }) }
        out.append(.init(id: "pause", title: m.paused ? "Resume updates" : "Pause updates", detail: "", icon: m.paused ? "play" : "pause") { m.paused.toggle() })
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
            else if let o = m.registry?.owner(port) { hits.append(.init(id: "own\(port)", title: "Registered to \(o)", detail: "PORTS.md", icon: "tag") {}) }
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
