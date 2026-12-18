import Engine
import SwiftUI

/// The menu bar panel, a glance and not a second window: what needs you, the projects you are on, and one row for the
/// rest. Any other project is a few letters and Return away; everything else is in the window. Keep it short: each
/// part has a fixed most (two things that need you, four projects, four tiles).
/// Solid, in Devtop's own light or dark, built from the same parts as the window.
struct MenuPanel: View {
    let model: Model
    @ObservedObject var live: Live
    @ObservedObject var store: DigestStore
    @ObservedObject var stacks: StackStore
    @ObservedObject var shares: ShareStore
    @ObservedObject var mail: MailStore
    @ObservedObject var git: GitStore
    @ObservedObject var health: HealthStore
    @ObservedObject private var launches = LaunchStore.shared
    @ObservedObject private var ci = CIStore.shared
    let openMain: () -> Void
    @AppStorage("dismissed") private var dismissed = ""
    @State private var query = ""
    @FocusState private var typing: Bool
    /// The content's height when not searching.
    @State private var height: CGFloat = 0

    init(model: Model, openMain: @escaping () -> Void) {
        self.model = model; self.openMain = openMain
        live = model.live; store = model.digests; stacks = model.stacks; shares = model.shares; mail = model.mail; git = model.git; health = model.health
    }

    static let width: CGFloat = 380
    private var procs: [Proc] { live.snapshot?.procs ?? [] }
    private func go(_ s: Section, _ q: String = "") { model.show(s, query: q); openMain() }

    var body: some View {
        let finding = !query.trimmingCharacters(in: .whitespaces).isEmpty
        VStack(spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 12) {
                if !finding { MenuFigures(stats: live.stats, go: { go($0, $1) }); needs }
                if Module.stacks.isOn { projects }
                if !finding { MenuTiles(tiles: tiles) }
            }
            .padding(.horizontal, 14).padding(.bottom, 14)
            // Searching keeps the panel's height, so it doesn't jump under the pointer.
            .frame(minHeight: finding ? height : nil, alignment: .top)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if !finding { height = $0 } }
            RowDivider()
            footer
        }
        .frame(width: Self.width).fixedSize(horizontal: false, vertical: true)
        .onAppear {
            typing = true
            // Reads the folders on this Mac, nothing online, and each at most every 20 seconds.
            if Module.git.isOn, Module.stacks.isOn { git.refresh(stacks.stacks.map(\.root)) }
            if Demo.on, let q = UserDefaults.standard.string(forKey: "demoMenuFind") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { query = q } }
        }
    }
    // MARK: Header and footer

    private var header: some View {
        let saved = stacks.stacks, up = saved.filter { stacks.isUp($0.root, procs: procs) ?? false }.count
        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 26, height: 26).accessibilityHidden(true)
                Text("Devtop").font(.headline)
                Text(saved.isEmpty ? "" : up == 0 ? "Nothing running" : "\(up) of \(saved.count) running").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                Spacer(minLength: 8)
                SquareIconButton("gearshape", "Settings") { openMain(); NotificationCenter.default.post(name: Tour.open, object: "settings") }
                SquareIconButton("macwindow", "Open Devtop", action: openMain)
            }
            .smallControls()
            if Module.stacks.isOn, !saved.isEmpty {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Start or open a project", text: $query).plainField().focused($typing)
                        .onSubmit { if let f = found.first { main(f) } }
                    if let f = found.first, !query.isEmpty { Text(f.up > 0 ? "Open" : "Start").font(.caption).foregroundStyle(.secondary); KeyCap("⏎") }
                }
                .padding(.horizontal, 9).frame(height: Metrics.control).controlBox()
            }
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
    }

    private var footer: some View {
        // Only what Devtop started, so nothing needs asking about.
        let mine = stacks.stacks.map { s in (s, s.parts.filter { if case .ours = stacks.state($0, s.root, procs: procs) { true } else { false } }) }.filter { !$0.1.isEmpty }
        return HStack(spacing: 8) {
            Button("Open Devtop", action: openMain).primaryAction()
            if !mine.isEmpty { Button("Stop All") { for (s, p) in mine { stacks.stop(s, parts: p, model: model) } }.destructiveAction().help("Stop everything Devtop started: \(mine.map(\.0.name).joined(separator: ", "))") }
            Spacer(minLength: 0)
            MoreMenu(help: "Appearance, updates and quitting") {
                Picker("Appearance", selection: Binding(get: { UserDefaults.standard.string(forKey: "appearance") ?? "system" }, set: { UserDefaults.standard.set($0, forKey: "appearance"); Appearance.apply() })) {
                    ForEach(Appearance.options, id: \.self) { Text(Appearance.title($0)).tag($0) }
                }
                if Module.stacks.isOn { Button("New Project…") { openMain(); model.newProject() } }
                Button("Why Is My Mac Slow?") { openMain(); model.diagnoseSheet = true }
                Divider()
                // Without a Dock icon the menu bar is the way back to Devtop, so it stays.
                if DockIcon.shown { Button("Hide from Menu Bar") { UserDefaults.standard.set(false, forKey: "menuBar") } }
                Button("Quit Devtop") { NSApp.terminate(nil) }
            }
        }
        .smallControls().padding(.horizontal, 14).padding(.vertical, 10)
    }

    // MARK: What needs you

    private struct Need: Identifiable { let id: String, symbol: String, tone: Tone, title: String; var help = ""; var verb: String?; let run: () -> Void; let show: () -> Void }
    private var allNeeds: [Need] {
        var out: [Need] = []
        for s in stacks.stacks {
            for p in LaunchStore.crashed(s, stacks) {
                out.append(Need(id: "c" + s.root + p.name, symbol: "xmark.octagon.fill", tone: .critical, title: "\(p.name) crashed in \(s.name)", verb: "Restart",
                                run: { stacks.start(s, parts: [p], procs: procs) }, show: { model.showProjectLogs(s.root); openMain() }))
            }
            if let e = stacks.errors(s.root) {
                out.append(Need(id: "e" + s.root, symbol: "exclamationmark.octagon.fill", tone: .critical, title: "\(e.count) new \(e.count == 1 ? "error" : "errors") in \(s.name)", help: e.last, verb: "Logs",
                                run: { model.showProjectLogs(s.root); openMain() }, show: { model.showProjectLogs(s.root); openMain() }))
            }
        }
        for (project, state, run) in MenuFacts.builds where run.state == .failed {
            let show = { model.showBuilds(project, repo: state.id, run: run.id); openMain() }
            out.append(Need(id: "b\(run.id)", symbol: "xmark.circle.fill", tone: .critical, title: "\(run.workflow) failed in \(GitWorkStore.name(project, state))", help: "\(run.title) · \(run.branch)", verb: "Log", run: show, show: show))
        }
        // The same "Worth a look" as Overview (dismissed ones stay hidden), most serious first.
        let gone = Set(dismissed.split(separator: "\n").map(String.init)), rank: (Tone) -> Int = { [.critical: 0, .warning: 1][$0] ?? 2 }
        for i in store.digest.insights.filter({ !gone.contains($0.id) }).sorted(by: { rank($0.kind.tone) < rank($1.kind.tone) }) {
            out.append(Need(id: i.id, symbol: i.kind.symbol, tone: i.kind.tone, title: i.title, help: i.text, run: {}, show: { go(.overview) }))
        }
        return out
    }
    @ViewBuilder private var needs: some View {
        let all = allNeeds, back = stacks.resumable(procs), count = back.reduce(0) { $0 + $1.1.count }
        if !all.isEmpty || count > 0 {
            let room = count > 0 ? 1 : 2
            MenuCard(title: "Needs you", link: all.count > room ? "\(all.count - room) more" : nil, go: { go(.overview) }) {
                if count > 0 {
                    MenuRow(help: back.map { "\($0.0.name): \($0.1.map(\.name).joined(separator: ", "))" }.joined(separator: "\n")) {
                        Image(systemName: "arrow.clockwise.circle.fill").foregroundStyle(Color.accentColor).frame(width: Metrics.icon)
                        Text("Pick up where you left off").lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Button("Start \(count)") { for (s, parts) in back { stacks.start(s, parts: parts, procs: procs) }; stacks.resumeDismissed = true }.startAction()
                    }
                }
                ForEach(all.prefix(room)) { n in
                    MenuRow(help: n.help, action: n.show) {
                        Image(systemName: n.symbol).foregroundStyle(Color(nsColor: n.tone.color)).frame(width: Metrics.icon)
                        Text(n.title).lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        if let v = n.verb { Button(v, action: n.run).secondaryAction() }
                    }
                }
            }
        }
    }

    // MARK: Projects

    private typealias Item = MenuFacts.Project
    /// By name, address or folder; names that begin with what was typed come first. Finds hidden ones too.
    private var found: [Item] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        return MenuFacts.projects(model, ordered: false).compactMap { i -> (Int, Item)? in
            let n = i.stack.name.lowercased()
            if n.hasPrefix(q) { return (0, i) }
            if n.contains(q) { return (1, i) }
            return i.url?.host?.contains(q) == true || i.stack.parts.contains { $0.port.map { String($0) == q } ?? false } ? (2, i) : nil
        }.sorted { ($0.0, $0.1.stack.name.lowercased()) < ($1.0, $1.1.stack.name.lowercased()) }.map(\.1)
    }
    /// Return: starts a stopped project and opens it when it answers; opens one that runs.
    private func main(_ i: Item) {
        if i.up == 0 { LaunchStore.shared.start(i.stack, model: model, open: true); query = "" }
        else if let u = i.url { NSWorkspace.shared.open(u) } else { model.openProject(i.stack.root); openMain() }
    }

    @ViewBuilder private var projects: some View {
        let finding = !query.isEmpty, list = finding ? found : MenuFacts.projects(model), total = stacks.stacks.count
        let most = 4, groups = finding ? [] : Array(model.groups.groups.prefix(1))
        if total == 0 {
            MenuCard(title: "Projects") {
                MenuRow { Text("No projects yet").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading); Button("Add One…") { openMain(); model.newProject() }.secondaryAction() }
            }
        } else {
            MenuCard(title: finding ? "Found" : "Projects", link: finding ? nil : "All \(total)", go: { go(.projects) }) {
                if list.isEmpty { MenuRow { Text("No project called “\(query)”").foregroundStyle(.secondary) } }
                ForEach(groups) { group($0) }
                ForEach(list.prefix(most - groups.count), id: \.stack.root) { row($0) }
            }
        }
    }
    private func row(_ i: Item) -> some View {
        let s = i.stack, starting = i.state == .starting
        let tone: Tone = switch i.state { case .stopped: .neutral; case .starting: .info; case .part: .warning; case .running: .good; case .failing: .critical }
        return MenuRow(help: "Open \(s.name)’s page", action: { model.openProject(s.root); openMain() }) {
            ProjectLogo(root: s.root, side: 26, stack: s, serving: i.serving).opacity(i.state != .stopped ? 1 : 0.6)
            VStack(alignment: .leading, spacing: 1) {
                Text(s.name).fontWeight(.medium).lineLimit(1)
                HStack(spacing: 5) {
                    Dot(tone: tone)
                    Text(i.state == .running ? [i.url.map(MenuFacts.address), i.memory > 0 ? Format.memory(i.memory) : nil].compactMap { $0 }.joined(separator: " · ") : i.note)
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if starting { Spinner() }
            else if i.up > 0 {
                if let u = i.url { SquareIconButton("safari", "Open \(MenuFacts.address(u))") { NSWorkspace.shared.open(u) } }
                SquareIconButton("stop.fill", "Stop \(s.name)", tone: .critical) { stacks.stop(s, model: model) }
            } else { SquareIconButton("play.fill", "Start \(s.name) and open it when it's ready", tone: .good) { LaunchStore.shared.start(s, model: model, open: true) } }
            MoreMenu(help: "More for \(s.name)") { more(i) }
        }
    }
    @ViewBuilder private func more(_ i: Item) -> some View {
        let s = i.stack
        Button("Open Project Page") { model.openProject(s.root); openMain() }
        if let e = Integrations.editor { Button("Open in \(e.name)") { Integrations.open(s.root, in: e) } }
        if let t = Integrations.terminal { Button("Open in \(t.name)") { Integrations.open(s.root, in: t) } }
        Button("Logs") { model.showProjectLogs(s.root); openMain() }
        if Module.git.isOn { Button("Git") { model.openProject(s.root, tab: .git); openMain() } }
        if i.up > 0 {
            Divider()
            if let u = i.url { Button("Copy Address") { Format.copy(u.absoluteString) } }
            ForEach(publicLinks(s), id: \.self) { l in Button("Copy \(l)") { Format.copy("https://" + l) } }
            if i.up < s.parts.count { Button("Start the Rest") { LaunchStore.shared.start(s, model: model) } }
            Button("Restart") { LaunchStore.restart(s, model: model) }
        }
    }
    private func publicLinks(_ s: Stack) -> [String] {
        let ports = Set(s.parts.compactMap(\.port))
        return shares.shares.filter { ports.contains($0.port) }.compactMap(\.url?.host) + shares.permanent.filter { $0.on && ports.contains($0.port) }.map(\.hostname)
    }
    private func group(_ g: StackGroup) -> some View {
        let members = g.roots.compactMap { r in stacks.stacks.first { $0.root == r } }, up = members.filter { stacks.isUp($0.root, procs: procs) ?? false }.count
        return MenuRow(help: members.map(\.name).joined(separator: ", ")) {
            FeatureIcon(symbol: "square.stack.3d.up", side: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(g.name).fontWeight(.medium).lineLimit(1)
                HStack(spacing: 5) { Dot(tone: up == 0 ? .neutral : up < members.count ? .warning : .good); Text("Group, \(up) of \(members.count) running").font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if up < members.count { SquareIconButton("play.fill", "Start everything in \(g.name)", tone: .good) { for s in members { LaunchStore.shared.start(s, model: model) } } }
            if up > 0 { SquareIconButton("stop.fill", "Stop everything in \(g.name)", tone: .critical) { for s in members { stacks.stop(s, model: model) } } }
        }
    }

    // MARK: The rest of Devtop, one tile each

    private var tiles: [MenuTile] {
        let d = store.digest
        var out: [MenuTile] = []
        if Module.mail.isOn {
            let n = mail.unread.count
            out.append(.init(symbol: "envelope", title: "Mail", value: n > 0 ? "\(n) new" : mail.mails.isEmpty ? "None yet" : "\(mail.mails.count) caught", tone: n > 0 ? .info : .neutral, help: mail.mails.first.map { "Latest: \($0.subject)" } ?? "Mail your projects send is caught here") { go(.mail) })
        }
        if Module.git.isOn {
            let dirty = git.info.values.filter(\.dirty).count, ahead = git.info.values.filter { $0.ahead > 0 }.count
            out.append(.init(symbol: "arrow.triangle.branch", title: "Git", value: dirty > 0 ? "\(dirty) changed" : ahead > 0 ? "\(ahead) to push" : git.info.isEmpty ? "Reading…" : "All saved", tone: dirty + ahead > 0 ? .warning : .neutral, help: "\(dirty) with uncommitted work, \(ahead) with commits to push") { go(.git) })
        }
        if Module.agents.isOn {
            let busy = d.agents.filter(\.working).count
            out.append(.init(symbol: "sparkles", title: "Agents", value: busy > 0 ? "\(busy) working" : d.agents.isEmpty ? "None open" : "\(d.agents.count) idle", tone: busy > 0 ? .good : .neutral, help: d.agents.map { "\($0.tool) in \($0.project)" }.joined(separator: "\n")) { go(.agents) })
        }
        // Anyone can reach these, so how many there are is always in view.
        let open = shares.shares.compactMap(\.url?.host) + shares.permanent.filter(\.on).map(\.hostname)
        out.append(.init(symbol: "globe", title: "Public", value: open.isEmpty ? "None" : open.count == 1 ? "1 link" : "\(open.count) links", tone: open.isEmpty ? .neutral : .warning, help: open.isEmpty ? "Nothing on this Mac is shared on the internet" : open.joined(separator: "\n")) { go(.ports) })
        return out
    }

}

/// What the menu bar panel and the widgets both say.
@MainActor enum MenuFacts {
    struct Project {
        let stack: Stack, up: Int, state: WidgetSnapshot.Saved.State, note: String, memory: UInt64, url: URL?, serving: Proc?
    }
    static func address(_ u: URL) -> String { u.host == "localhost" ? ":\(u.port ?? 80)" : u.host ?? "" }
    /// Pinned first, then running, then your own order, then the ones used last. Hidden ones come back while they run.
    static func projects(_ model: Model, ordered: Bool = true) -> [Project] {
        let procs = model.live.snapshot?.procs ?? [], stacks = model.stacks
        let mine = Dictionary(grouping: procs.filter { $0.projectRoot != nil }) { $0.projectRoot! }
        let all = stacks.stacks.map { s -> Project in
            let up = s.parts.filter { switch stacks.state($0, s.root, procs: procs) { case .ours, .elsewhere: true; default: false } }.count
            let failing = s.parts.lazy.compactMap { model.health.health(s.root, $0.name) }.first { $0.confirmed }?.label
            let (state, note): (WidgetSnapshot.Saved.State, String) =
                LaunchStore.shared.stage(s.root) == .starting ? (.starting, "Starting…") : !LaunchStore.crashed(s, stacks).isEmpty ? (.failing, "Crashed")
                : up == 0 ? (.stopped, "Stopped") : failing.map { (.failing, $0) } ?? (up < s.parts.count ? (.part, "\(up) of \(s.parts.count) running") : (.running, "Running"))
            let its = mine[s.root] ?? []
            return Project(stack: s, up: up, state: state, note: note, memory: its.reduce(0) { $0 + ($1.memory ?? 0) }, url: LaunchStore.url(s, model: model), serving: its.first { !$0.listeners.isEmpty })
        }
        guard ordered else { return all }
        let place = model.board.board.places(), recent = PaletteUses.projects()
        let pinned = Set((UserDefaults.standard.string(forKey: "pinnedProjects") ?? "").split(separator: "\n").map(String.init))
        let key: (Project) -> (Int, Int, Int, Double, String) = { i in
            (pinned.contains(i.stack.root) ? 0 : 1, i.state == .stopped ? 1 : 0, place?[i.stack.root] ?? .max, -(recent[i.stack.root] ?? 0), i.stack.name.lowercased()) }
        return all.filter { $0.state != .stopped || !model.board.board.isHidden($0.stack.root) }.map { ($0, key($0)) }.sorted { $0.1 < $1.1 }.map(\.0)
    }
    /// Databases and other services, once each by name: MySQL listens on two ports but is one service.
    static func services(_ servers: [Server]) -> [(name: String, port: UInt16, proc: Proc)] {
        var seen = Set<String>()
        return servers.filter { $0.proc.projectRoot == nil }.sorted { $0.port < $1.port }.compactMap { v in
            guard let f = Frameworks.of(v.proc), f.logo != nil || ["MySQL", "PostgreSQL", "Redis", "Mailpit", "nginx", "Ollama", "MongoDB"].contains(f.name), seen.insert(f.name).inserted else { return nil }
            return (f.name, v.port, v.proc)
        }
    }
    /// Each workflow's newest run on the branch you're on, as last read: failed and running first, then the newest.
    static var builds: [(project: String, state: GitState, run: CIRun)] {
        let ci = CIStore.shared
        let rank: (CIRun) -> Int = { $0.state.active ? 0 : $0.state == .failed ? 1 : 2 }
        return GitWorkStore.shared.states.flatMap { p, l in l.flatMap { s in (ci.report(s)?.current ?? []).map { (project: p, state: s, run: $0) } } }
            // "Running" from a while ago says nothing about now.
            .filter { b in !b.run.state.active || Demo.on || ci.isWatching(b.state.id) || ci.report(b.state).map { -$0.at.timeIntervalSinceNow < 180 } == true }
            .sorted { (rank($0.run), $1.run.started, $0.project) < (rank($1.run), $0.run.started, $1.project) }
    }
}

/// A card in the panel: a small title with its link, and rows inside.
private struct MenuCard<Content: View>: View {
    let title: String
    var link: String? = nil
    var go: () -> Void = {}
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if let link { Button(link, action: go).linkAction().font(.subheadline) }
            }.padding(.horizontal, 2)
            VStack(spacing: 0) { content }.padding(.vertical, 4).frame(maxWidth: .infinity).contentPanel(cornerRadius: Metrics.box)
        }
    }
}

/// One line of a card, highlighted under the pointer when it does something.
private struct MenuRow<Content: View>: View {
    var help = ""
    var action: (() -> Void)? = nil
    @ViewBuilder var content: Content
    @State private var hovering = false
    var body: some View {
        HStack(spacing: 8) { content }
            .smallControls().font(.callout)
            .padding(.horizontal, 10).padding(.vertical, 5).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .background(Color.primary.opacity(hovering && action != nil ? 0.05 : 0))
            .contentShape(Rectangle()).onTapGesture { action?() }.onHover { hovering = $0 }
            .help(help).accessibilityElement(children: .contain)
    }
}

/// CPU, memory, disk and network on one line.
private struct MenuFigures: View {
    let stats: SystemStats, go: (Section, String) -> Void
    var body: some View {
        let s = stats, memory = Double(s.memoryUsed) / Double(max(1, s.memoryTotal)), disk = s.diskTotal > 0 ? 1 - Double(s.diskFree) / Double(s.diskTotal) : 0
        HStack(spacing: 0) {
            figure("CPU", "\(Int(s.cpu.rounded()))%", Theme.cpu) { go(.processes, "cpu>1") }
            Spacer(minLength: 6)
            figure("Memory", "\(Int((memory * 100).rounded()))%", s.pressure >= 4 ? Theme.critical : Theme.memory) { go(.processes, "mem>500") }
            Spacer(minLength: 6)
            figure("Disk", "\(Int((disk * 100).rounded()))%", Theme.disk) { go(.storage, "") }
            Spacer(minLength: 6)
            figure("↓", Format.rate(s.down), Theme.network) { go(.network, "") }
        }
        .padding(.horizontal, 2)
    }
    private func figure(_ title: String, _ value: String, _ color: NSColor, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).foregroundStyle(.secondary)
                Text(value).fontWeight(.semibold).foregroundStyle(Color(nsColor: color)).monospacedDigit()
            }.font(.callout).lineLimit(1).fixedSize().contentShape(Rectangle())
        }.buttonStyle(.plain).help(title == "↓" ? "Downloading now" : title).accessibilityLabel("\(title == "↓" ? "Download" : title) \(value)")
    }
}

struct MenuTile: Identifiable {
    let symbol: String, title: String, value: String, tone: Tone, help: String, action: () -> Void
    var id: String { title }
}
private struct MenuTiles: View {
    let tiles: [MenuTile]
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: max(1, tiles.count)), spacing: 8) { ForEach(tiles) { Tile(t: $0) } }
    }
    private struct Tile: View {
        let t: MenuTile
        @State private var hovering = false
        var body: some View {
            Button(action: t.action) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) { Image(systemName: t.symbol).font(.caption); Text(t.title).font(.caption) }.foregroundStyle(.secondary)
                    Text(t.value).font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(t.tone == .neutral ? Color.primary : Color(nsColor: t.tone.color)).lineLimit(1).minimumScaleFactor(0.75).frame(height: 16)
                }
                .padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(hovering ? 0.05 : 0), in: RoundedRectangle(cornerRadius: Metrics.box, style: .continuous))
                .contentPanel(cornerRadius: Metrics.box).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hovering = $0 }.help(t.help)
        }
    }
}

/// Behind the whole popover, its arrow and edge included, so no see-through material shows.
final class PopoverFill: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = Theme.background.cgColor } }
    static func add(to v: NSView?) {
        guard let v, let frame = v.superview, !frame.subviews.contains(where: { $0 is PopoverFill }) else { return }
        let f = PopoverFill(frame: frame.bounds); f.wantsLayer = true; f.autoresizingMask = [.width, .height]
        frame.addSubview(f, positioned: .below, relativeTo: v)
    }
}
