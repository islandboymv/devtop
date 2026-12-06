import Charts
import Engine
import SwiftUI

// MARK: Stacks

struct StackEditor: View {
    @State var stack: Stack
    let store: StackStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SheetFrame(title: "\(stack.name) stack", symbol: "play.rectangle.on.rectangle",
                   subtitle: "Each part runs in its folder through your login shell, so it has the same PATH as Terminal. Output goes to ~/Library/Logs/Devtop.") {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow { Text("Name"); Text("Folder"); Text("Command"); Text("Port"); Text("") }.font(.caption).foregroundStyle(.secondary)
                ForEach($stack.parts.indices, id: \.self) { i in
                    GridRow {
                        TextInput("web", text: $stack.parts[i].name).frame(width: 110)
                        TextInput("root", text: $stack.parts[i].folder).frame(width: 110)
                        TextInput("npm run dev", text: $stack.parts[i].command, monospaced: true).frame(minWidth: 320)
                        TextField("none", value: $stack.parts[i].port, format: .number.grouping(.never)).inputField().frame(width: 80)
                        IconButton("minus.circle", "Remove part") { stack.parts.remove(at: i) }
                    }
                }
            }
            Button { stack.parts.append(StackPart(name: "part\(stack.parts.count + 1)", command: "")) } label: { Label("Add Part", systemImage: "plus") }.secondaryAction()
        } footer: {
            if store.stacks.contains(where: { $0.root == stack.root }) { Button("Remove Stack", role: .destructive) { store.remove(stack); dismiss() }.destructiveAction() }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
            Button("Save") { stack.parts.removeAll { $0.command.trimmingCharacters(in: .whitespaces).isEmpty }; store.save(stack); dismiss() }
                .keyboardShortcut(.defaultAction).primaryAction().disabled(Set(stack.parts.map(\.name)).count != stack.parts.count)
        }
        .frame(minWidth: 720)
    }
}

// MARK: Projects

/// The projects at a glance, like the other screens' strips: what runs, what it uses, and the git work not yet saved.
struct ProjectSummary: View {
    let running: [ProjectUsage], ready: Int, servers: [Server], git: [String: GitInfo]
    var body: some View {
        let roots = Set(running.map(\.root))
        let busiest = running.max { $0.cpu < $1.cpu }, largest = running.max { $0.memory < $1.memory }
        let ports = servers.filter { $0.proc.projectRoot.map(roots.contains) ?? false }
        let infos = running.compactMap { git[$0.root] }
        let changed = infos.reduce(0) { $0 + $1.changed + $1.untracked }, dirty = infos.filter(\.dirty).count
        let ahead = infos.reduce(0) { $0 + $1.ahead }
        HStack(spacing: 0) {
            SummaryFigure(icon: "folder", title: "Running", value: "\(running.count)", ready > 0 ? "\(ready) ready to start" : "projects", Theme.disk)
            SummaryFigure(icon: "cpu", title: "CPU", value: Format.cpu(running.reduce(0) { $0 + $1.cpu }), busiest.map { "most: \($0.name)" } ?? "none", Theme.cpu)
            SummaryFigure(icon: "memorychip", title: "Memory", value: Format.memory(running.reduce(0) { $0 + $1.memory }), largest.map { "most: \($0.name)" } ?? "none", Theme.memory)
            SummaryFigure(icon: "network", title: "Ports", value: "\(Set(ports.map(\.port)).count)", "listening", Theme.network)
            if Module.git.isOn {
                SummaryFigure(icon: "pencil.line", title: "Uncommitted", value: "\(changed)", dirty == 0 ? "all saved" : "files in \(dirty) \(dirty == 1 ? "project" : "projects")", Theme.cpu2)
                SummaryFigure(icon: "arrow.up.circle", title: "Not pushed", value: "\(ahead)", ahead == 1 ? "commit" : "commits", Theme.network2)
            }
        }
        .card()
    }
}

/// Every project in one place: what is running now, the stacks ready to start, and stacks suggested from your
/// projects folder. One kind of card for all three, so a project looks the same whether it is running or not.
struct ProjectsScreen: View {
    let model: Model
    @ObservedObject var store: DigestStore
    @ObservedObject var git: GitStore
    @ObservedObject var stacks: StackStore
    @ObservedObject var live: Live // stack parts show whether each one is running
    @State private var editing: Stack?
    @State private var allIdeas = false
    var body: some View {
        let d = store.digest, q = model.query.lowercased(), procs = live.snapshot?.procs ?? []
        let match: (String) -> Bool = { root in q.isEmpty || root.lowercased().contains(q) }
        let useStacks = Module.stacks.isOn
        let saved = useStacks ? stacks.stacks : [], suggested = useStacks ? stacks.suggestions : []
        let runningRoots = Set(d.projects.map(\.root))
        let running = d.projects.filter { match($0.root) }
        let ready = saved.filter { !runningRoots.contains($0.root) && match($0.root) }
        let ideas = suggested.filter { !runningRoots.contains($0.root) && match($0.root) }
        Group {
            if d.projects.isEmpty && saved.isEmpty && suggested.isEmpty {
                Empty(title: "No projects yet", icon: "folder", text: "A project appears here while something runs from its folder, and projects with a dev script, a Laravel app, a Procfile or a compose file are suggested as stacks you can start with one click.")
            } else if running.isEmpty && ready.isEmpty && ideas.isEmpty {
                Empty(title: "No matches", icon: "folder", text: "No project matches this search.")
            } else {
                Screen {
                    ProjectSummary(running: running, ready: ready.count, servers: d.servers, git: git.info)
                    if !running.isEmpty {
                        // Running projects: two or three across, each with live gauges, its last day and what is worth knowing.
                        Block(title: "Running", count: running.count) {
                            CardGrid(count: running.count, minimum: 500, maximum: 820) {
                                ForEach(running) { u in
                                    let stack = saved.first { $0.root == u.root }
                                    card(root: u.root, usage: u, stack: stack ?? suggested.first { $0.root == u.root }, suggested: stack == nil, d: d, procs: procs)
                                }
                            }
                        }
                    }
                    if !ready.isEmpty {
                        Block(title: "Ready to start", count: ready.count) {
                            grid(ready.count) { ForEach(ready) { card(root: $0.root, usage: nil, stack: $0, suggested: false, d: d, procs: procs) } }
                        }
                    }
                    if !ideas.isEmpty {
                        // Suggestions are a compact list, not cards: many projects can have one, and each needs only
                        // a glance and one click.
                        Block(title: "Suggested stacks", count: ideas.count) {
                            let shown = allIdeas || !q.isEmpty ? ideas : Array(ideas.prefix(6))
                            VStack(spacing: 0) {
                                ForEach(shown) { st in
                                    SuggestionRow(stack: st, store: stacks) { editing = $0 }
                                    if st.id != shown.last?.id { Divider() }
                                }
                                if shown.count < ideas.count {
                                    Divider()
                                    Button("Show All \(ideas.count)") { withAnimation(Motion.content) { allIdeas = true } }
                                        .buttonStyle(.link).padding(.top, 10).frame(maxWidth: .infinity)
                                }
                            }.card()
                        }
                    }
                }
            }
        }
        .onAppear { if useStacks { stacks.suggest(scope: model.registry?.scope ?? NSHomeDirectory() + "/dev", registry: model.registry) } }
        .sheet(item: $editing) { StackEditor(stack: $0, store: stacks) }
        .onReceive(NotificationCenter.default.publisher(for: Tour.open)) { n in if n.object as? String == "stack" { editing = stacks.stacks.first } else if n.object as? String == "close" { editing = nil } }
    }
    private func grid<C: View>(_ n: Int, @ViewBuilder _ c: () -> C) -> some View { CardGrid(count: n, minimum: 360, maximum: 640) { c() } }
    private func card(root: String, usage: ProjectUsage?, stack: Stack?, suggested: Bool, d: Digest, procs: [Proc]) -> some View {
        ProjectCard(root: root, usage: usage, model: model, git: git.info[root], stacks: stacks, stack: stack, suggested: suggested, procs: procs,
                    servers: d.servers.filter { $0.proc.projectRoot == root }, agents: d.agents.filter { $0.projectRoot == root },
                    insights: d.insights, cores: max(1, live.stats.cores.count), ram: live.stats.memoryTotal) { editing = $0 }
    }
}

/// A suggested stack in one line: the project, what it is, what it would run, and the one click to keep it.
struct SuggestionRow: View {
    let stack: Stack
    let store: StackStore
    let edit: (Stack) -> Void
    var body: some View {
        let f = Frameworks.project(stack.root)
        HStack(spacing: 10) {
            Group {
                if let logo = f?.logo.flatMap({ Icons.logoTile($0, side: 22) }) { Image(nsImage: logo).resizable().interpolation(.high) }
                else { Image(systemName: "folder.fill").foregroundStyle(.secondary) }
            }.frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(stack.name).fontWeight(.medium).lineLimit(1)
                Text(f?.name ?? (stack.root as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.frame(width: 180, alignment: .leading)
            Text(stack.parts.map { p in [p.name, p.port.map { ":\($0)" }].compactMap { $0 }.joined(separator: " ") }.joined(separator: " · "))
                .font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                .help(stack.parts.map(\.command).joined(separator: "\n"))
            Spacer(minLength: 8)
            FolderButtons(folder: stack.root)
            Button("Edit…") { edit(stack) }.secondaryAction()
            Button("Use Stack") { store.save(stack) }.secondaryAction()
        }
        .controlSize(.small) // the same button size as the cards' actions
        .padding(.vertical, 8)
        .help(stack.root)
    }
}

struct ProjectCard: View {
    let root: String
    let usage: ProjectUsage? // nil when nothing runs from it
    let model: Model
    let git: GitInfo?
    @ObservedObject var stacks: StackStore
    let stack: Stack?
    let suggested: Bool // the stack is only a suggestion, not saved yet
    let procs: [Proc]
    let servers: [Server]
    let agents: [AgentSession]
    var insights: [Insight] = []
    var cores = 1
    var ram: UInt64 = 0
    let edit: (Stack) -> Void
    @State private var day: [HistoryPoint] = []
    @State private var week: [HistoryPoint] = []
    @State private var width: CGFloat = 0
    private var name: String { (root as NSString).lastPathComponent }

    /// What the project is ("Next.js · Laravel"): its own files first, then what its servers run. Other processes
    /// (a helper script, say) count only when nothing else says, and a runtime is named only without a framework.
    private var frameworks: [Framework] {
        var seen = Set<String>(), out: [Framework] = []
        let found = [Frameworks.project(root)] + servers.map { Frameworks.of($0.proc) }
        for f in found.compactMap({ $0 }) where seen.insert(f.name).inserted { out.append(f) }
        if out.isEmpty, let f = usage?.procs.lazy.compactMap({ Frameworks.of($0) }).first { out.append(f) }
        let specific = out.filter { !Frameworks.runtimes.contains($0.name) }
        return specific.isEmpty ? out : specific
    }
    var body: some View {
        let fw = frameworks
        let states = stack.map { s in s.parts.map { stacks.state($0, s.root, procs: procs) } } ?? []
        let up = states.filter { if case .ours = $0 { true } else if case .elsewhere = $0 { true } else { false } }.count
        Group {
            if let usage { panel(usage, fw, states, up) } else { compact(fw, states, up) }
        }
        .help(root)
        .task(id: usage == nil ? "" : root) {
            // The last day and week of this project, refreshed each minute while the card is on screen.
            guard usage != nil, let h = model.history else { return }
            let r = root
            while !Task.isCancelled {
                let (d, w) = await Task.detached {
                    (h.points(r, since: Date().addingTimeInterval(-86400), buckets: 144), h.points(r, since: Date().addingTimeInterval(-7 * 86400), buckets: 168))
                }.value
                day = d; week = w
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    // MARK: Running: the full-width panel

    private func panel(_ u: ProjectUsage, _ fw: [Framework], _ states: [StackStore.State], _ up: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                header(fw, git: false)
                Spacer(minLength: 8)
                if let git { branch(git) }
            }
            running.frame(height: 20, alignment: .leading) // the same height with or without pills, so cards line up
            stats(u)
            charts
            details(u)
            if let stack, !stack.parts.isEmpty {
                Divider()
                if suggested {
                    // Only a suggestion: one line to glance at; Use Stack keeps it.
                    Label { Text("Suggested stack: " + stack.parts.map { p in [p.name, p.port.map { ":\($0)" }].compactMap { $0 }.joined(separator: " ") }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1) } icon: { Image(systemName: "play.rectangle").foregroundStyle(.secondary) }
                        .help(stack.parts.map(\.command).joined(separator: "\n"))
                } else {
                    Text("Stack").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(stack.parts.enumerated()), id: \.element.id) { i, part in row(stack, part, states[i]) }
                    }
                }
            }
            Spacer(minLength: 0)
            actions(up)
        }
        .card(fill: true)
    }

    /// Ports and coding agents, beside the name.
    private var running: some View {
        HStack(spacing: 6) {
            ForEach(servers.prefix(5)) { s in
                Button { s.url.map { _ = NSWorkspace.shared.open($0) } } label: { Pill(text: ":\(s.port)", color: Tone.info.color) }
                    .buttonStyle(.plain).help("Open \(Frameworks.of(s.proc)?.name ?? s.proc.label) on port \(s.port)")
            }
            ForEach(agents.prefix(3)) { a in Pill(a.working ? "\(a.tool) working" : a.tool, a.working ? .good : .neutral) }
        }
    }

    /// The gauges and figures, like Overview's cards: share of the Mac's CPU and memory, then the counts.
    private func stats(_ u: ProjectUsage) -> some View {
        let share = ram > 0 ? Double(u.memory) / Double(ram) : 0
        let oldest = u.procs.map(\.key).min { $0.start < $1.start }
        let ports = Set(u.procs.flatMap(\.listeners).map(\.port)).count
        let read = u.procs.reduce(0) { $0 + ($1.diskRead ?? 0) }, write = u.procs.reduce(0) { $0 + ($1.diskWrite ?? 0) }
        return HStack(alignment: .center, spacing: 14) {
            GaugeBlock(value: min(1, u.cpu / Double(100 * cores)), text: Format.cpu(u.cpu), caption: "CPU", from: Theme.cpu, to: Theme.cpu2, size: 80)
                .help("\(Format.cpu(u.cpu)) of one core; the ring is its share of all \(cores) cores")
            GaugeBlock(value: min(1, share), text: Format.memory(u.memory), caption: "\(Int((share * 100).rounded()))% of RAM", from: Theme.memory, to: Theme.memory2, size: 80)
            VStack(spacing: 6) {
                Stat(name: "Processes", value: "\(u.procs.count)")
                Stat(name: "Ports", value: "\(ports)")
                Stat(name: "Running for", value: oldest.map(Format.uptime) ?? "–")
                Stat(name: "Disk", value: "↓ \(Format.rate(read))  ↑ \(Format.rate(write))")
            }
        }
    }

    /// The last 24 hours of memory and CPU, with peak and average.
    private var charts: some View {
        // Side by side: half the height, and the two days line up for comparing.
        HStack(alignment: .top, spacing: 16) {
            chart("Memory", day.map(\.memory), Theme.memory) { Format.memory(UInt64($0)) }
            chart("CPU", day.map(\.cpu), Theme.cpu) { Format.cpu($0) }
        }
    }
    private func chart(_ title: String, _ v: [Double], _ c: NSColor, _ f: @escaping (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(title) · 24 hours").font(.caption.weight(.semibold)).foregroundStyle(Color(nsColor: c))
                Spacer()
                if v.count > 2 {
                    Text("peak \(f(v.max() ?? 0)) · avg \(f(v.reduce(0, +) / Double(v.count)))").font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Group {
                if v.count > 2 { Sparkline(values: v.map(Float.init), bottom: Float(v.min() ?? 0) * 0.8, color: Color(nsColor: c)) }
                else { Text("History builds up while Devtop runs: one point a minute.").font(.caption).foregroundStyle(.tertiary).frame(maxHeight: .infinity) }
            }.frame(height: 40)
        }
    }

    /// What is using the most, and what is worth knowing about it.
    private func details(_ u: ProjectUsage) -> some View {
        let top = u.procs.sorted { ($0.memory ?? 0) > ($1.memory ?? 0) }.prefix(3)
        let total = Double(max(1, u.memory))
        let notes = ProjectAnalysis.notes(procs: u.procs, day: day, week: week, insights: insights, git: git)
        // Side by side, like the charts above, so the card isn't a tall column with empty space on the right.
        return HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Heaviest processes").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(Array(top), id: \.key) { p in
                    Button { model.show(.processes, query: "pid:\(p.pid)") } label: {
                        HStack(spacing: 8) {
                            Text(p.label).font(.caption).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                            Capsule().fill(Color(nsColor: Theme.memory)).frame(width: 60 * Double(p.memory ?? 0) / total, height: 4)
                                .frame(width: 60, alignment: .leading).background(Capsule().fill(Color.primary.opacity(0.06)).frame(height: 4))
                            Text(Format.memory(p.memory)).font(.caption).monospacedDigit().frame(width: 62, alignment: .trailing)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("\(p.command.isEmpty ? p.label : p.command)\nPID \(p.pid) · \(Format.cpu(p.cpu)) CPU")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text("Worth knowing").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(notes.prefix(3)) { n in
                    Label { Text(n.text).font(.caption).lineLimit(2).fixedSize(horizontal: false, vertical: true) } icon: {
                        Image(systemName: n.icon).foregroundStyle(Color(nsColor: n.tone.color))
                    }
                }
                if notes.isEmpty { Label("Nothing unusual", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func actions(_ up: Int) -> some View {
        CardActions {
            FolderButtons(folder: root)
            more
        } trailing: {
            if usage != nil { Button("Processes") { model.show(.processes, query: "project:\(name.replacingOccurrences(of: " ", with: ""))") }.secondaryAction() }
            if let stack, !stack.parts.isEmpty {
                if suggested {
                    Button("Use Stack") { stacks.save(stack) }.secondaryAction()
                } else {
                    if up > 0 { Button("Stop All") { stacks.stop(stack, model: model) }.destructiveAction() }
                    if up < stack.parts.count { Button(up == 0 ? "Start" : "Start the Rest") { stacks.start(stack, procs: procs); refresh() }.startAction() }
                }
            }
            if let usage, stack == nil || suggested { IconButton("stop.circle", "Stop \(name)'s processes") { model.stopProject(usage) } }
        }
    }

    // MARK: Not running: a card in the grid

    private func compact(_ fw: [Framework], _ states: [StackStore.State], _ up: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header(fw)
            if let stack, !stack.parts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(stack.parts.enumerated()), id: \.element.id) { i, part in row(stack, part, states[i]) }
                }
            }
            Spacer(minLength: 0)
            actions(up)
        }
        .card(fill: true)
    }

    private func branch(_ git: GitInfo) -> some View {
        Label(git.summary, systemImage: "arrow.triangle.branch").font(.caption).lineLimit(1)
            .foregroundStyle(git.dirty ? Color(nsColor: Tone.warning.color) : .secondary)
            .help(git.dirty ? "Uncommitted changes on \(git.branch)" : "On \(git.branch), nothing to commit")
    }
    private func header(_ fw: [Framework], git showGit: Bool = true) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Group {
                if let logo = fw.lazy.compactMap({ $0.logo.flatMap { Icons.logoTile($0, side: 32) } }).first {
                    Image(nsImage: logo).resizable().interpolation(.high)
                } else { Image(systemName: "folder.fill").font(.system(size: 20)).foregroundStyle(.secondary) }
            }.frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).fontWeight(.semibold).lineLimit(1)
                Text(fw.isEmpty ? (root as NSString).abbreviatingWithTildeInPath : fw.prefix(3).map(\.name).joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            if showGit {
                Spacer(minLength: 8)
                if let git { branch(git) }
            }
        }
        .frame(height: 34, alignment: .top)
    }

    /// Everything else, kept out of the way.
    private var more: some View {
        Menu {
            if Module.stacks.isOn {
                if let stack, !suggested {
                    Button("Edit Stack…") { edit(stack) }
                    Button("Stack Logs") { model.showLogs(name, root: root) }
                } else {
                    Button("Set Up a Stack…") { edit(stack ?? Stack(root: root, parts: [StackPart(name: "web", command: "")])) }
                }
                Divider()
            }
            ForEach(Integrations.gitClients) { c in Button("Open in \(c.name)") { Integrations.open(root, in: c) } }
            if let r = git?.remote {
                Button("Open Repository") { NSWorkspace.shared.open(r) }
                Button("Open Pull Requests") { NSWorkspace.shared.open(r.appendingPathComponent(r.host == "gitlab.com" ? "-/merge_requests" : "pulls")) }
            }
            if let h = Integrations.herdSite(root) { Button("Open \(h.host ?? "Site")") { NSWorkspace.shared.open(h) } }
            Divider()
            if let usage { Button("Copy Report") { Format.copy(Integrations.report(name, usage.procs, git: git)) } }
            Button("Copy Path") { Format.copy(root) }
        } label: {
            Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("More actions").accessibilityLabel("More actions")
    }

    private func refresh() { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { model.tick(full: true) } }

    /// One part of the stack: its state, port and command, with start, open, logs and stop.
    @ViewBuilder private func row(_ stack: Stack, _ part: StackPart, _ state: StackStore.State) -> some View {
        let (tone, note): (Tone, String) = switch state {
        case .stopped: (.neutral, "")
        case .ours(let s): (.good, "started here · PID \(s.pid)")
        case .elsewhere(let p): (.good, "running · \(p.label) \(p.pid)")
        case .blocked(let p): (.critical, "port taken by \(p.label)\(p.project.map { " in \($0)" } ?? "")")
        }
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Dot(tone: tone)
                Text(part.name).fontWeight(.medium)
                if let p = part.port { Text(verbatim: ":\(p)").monospacedDigit().foregroundStyle(.secondary) }
                if !part.folder.isEmpty { Text(part.folder + "/").font(.caption).foregroundStyle(.tertiary) }
                Spacer()
                Text(note).font(.caption).foregroundStyle(Color(nsColor: tone == .critical ? Tone.critical.color : .secondaryLabelColor)).lineLimit(1)
                if !suggested {
                    switch state {
                    case .stopped: IconButton("play.circle", "Start \(part.name)") { stacks.start(stack, parts: [part], procs: procs); refresh() }
                    case .ours, .elsewhere:
                        if let port = part.port { IconButton("safari", "Open in browser") { NSWorkspace.shared.open(URL(string: "http://localhost:\(port)")!) } }
                        IconButton("text.alignleft", "Logs") { logs(stack, part, state) }
                        IconButton("stop.circle", "Stop \(part.name)") { stacks.stop(stack, parts: [part], model: model) }
                    case .blocked(let p): IconButton("info.circle", "Inspect what holds the port") { model.inspect(p.key) }
                    }
                }
            }.buttonStyle(.borderless)
            Text(part.command).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            if let why = stacks.problems[stack.root + "|" + part.name] { Label(why, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)) }
        }
    }
    private func logs(_ stack: Stack, _ part: StackPart, _ state: StackStore.State) {
        switch state {
        case .ours(let s): model.showLogs("\(name) · \(part.name)", extra: [LogSource(name: "Output of \(part.name)", path: s.log)])
        case .elsewhere(let p): model.showLogs("\(name) · \(part.name)", proc: p, root: stack.root)
        default: model.showLogs(name, root: stack.root)
        }
    }
}

// MARK: Logs

struct LogViewer: View {
    let request: LogRequest
    @State private var source: LogSource?
    @State private var lines: [String] = []
    @State private var filter = ""
    @State private var errorsOnly = false
    @State private var follow = true
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SheetFrame(title: request.title, symbol: "text.alignleft") {
            if request.sources.isEmpty {
                Empty(title: "No logs found", icon: "text.alignleft", text: "macOS doesn't let other apps read a process's terminal output. Start it from its stack on Projects to capture its output, or look in the project's log folder.")
                    .frame(height: 220)
            } else {
                HStack {
                    if request.sources.count > 1 {
                        MenuPicker(options: request.sources.map { Optional($0) }, selection: $source) { $0?.name ?? "" }.frame(maxWidth: 260)
                    }
                    TextInput("Filter", text: $filter).frame(maxWidth: 220)
                    Toggle("Errors only", isOn: $errorsOnly).toggleStyle(.switch)
                    Toggle("Follow", isOn: $follow).toggleStyle(.switch)
                    Spacer()
                    let n = lines.filter { LogText.level($0[...]) == .error }.count
                    if n > 0 { Text("\(n) error line\(n == 1 ? "" : "s")").font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)) }
                    if let s = source { IconButton("folder", s.path) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: s.path)]) } }
                    IconButton("doc.on.doc", "Copy shown lines") { Format.copy(shown.joined(separator: "\n")) }
                }.controlSize(.small)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(shown.enumerated()), id: \.offset) { i, l in
                                Text(l.isEmpty ? " " : l).font(.system(.caption, design: .monospaced)).foregroundStyle(color(l)).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading).id(i)
                            }
                        }.padding(10)
                    }
                    .well()
                    .onChange(of: lines.count) { if follow, !shown.isEmpty { proxy.scrollTo(shown.count - 1, anchor: .bottom) } }
                }
            }
        } footer: {
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
        }
        // A full viewer when there is something to read; a small sheet for the message when there isn't.
        .frame(width: request.sources.isEmpty ? 520 : 980, height: request.sources.isEmpty ? nil : 640)
        .onAppear { source = request.sources.first }
        .task(id: source?.path) {
            guard let s = source else { return }
            let tail = LogTail(path: s.path)
            lines = []
            while !Task.isCancelled {
                let r = await Task.detached { tail.read() }.value
                if r.reset { lines = [] }
                if !r.text.isEmpty {
                    var add = r.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                    if add.last == "" { add.removeLast() }
                    lines.append(contentsOf: add)
                    if lines.count > 5000 { lines.removeFirst(lines.count - 5000) }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
    private var shown: [String] {
        let f = filter.lowercased()
        return lines.filter { (f.isEmpty || $0.lowercased().contains(f)) && (!errorsOnly || LogText.level($0[...]) == .error) }
    }
    private func color(_ l: String) -> Color {
        switch LogText.level(l[...]) {
        case .error: Color(nsColor: Tone.critical.color)
        case .warning: Color(nsColor: Tone.warning.color)
        case .normal: .primary
        }
    }
}

// MARK: Diagnose

struct DiagnoseSheet: View {
    let model: Model
    @State private var progress = 0.0
    @State private var findings: [Finding]?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SheetFrame(title: "Why is my Mac slow?", symbol: "stethoscope",
                   subtitle: findings == nil ? "Watching CPU, memory, disk and temperature for 10 seconds…" : nil) {
            if let findings {
                // As tall as what was found; a long list scrolls instead of growing past the window.
                let list = VStack(alignment: .leading, spacing: 14) {
                    ForEach(findings) { f in
                        Notice(symbol: f.severity.symbol, tone: f.severity.tone, title: f.title, text: f.text) {
                            if let k = f.key { Button("Inspect") { dismiss(); model.inspect(k) } }
                        }
                    }
                }.card()
                if findings.count <= 4 { list.fixedSize(horizontal: false, vertical: true) } else { ScrollView { list }.frame(height: 440) }
            } else {
                ProgressView(value: progress)
            }
        } footer: {
            if findings != nil { Button("Check Again") { run() }.secondaryAction() }
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
        }
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { run() }
    }
    private func run() {
        findings = nil; progress = 0
        Task { findings = await model.diagnose(seconds: Demo.on ? 3 : 10) { progress = $0 } }
    }
}
