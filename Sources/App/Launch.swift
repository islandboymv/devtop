import AppKit
import Engine
import SwiftUI

/// Starting a project and being told when it's really up: its page answers, not only that a process began. Used by
/// every Start for a whole project, and by "Start and open", which opens the browser by itself at that moment.
@MainActor final class LaunchStore: ObservableObject {
    static let shared = LaunchStore()
    enum Stage: Equatable { case starting, ready(Double), failed(String) }
    struct Launch: Identifiable, Equatable {
        let id = UUID()
        let root: String, name: String, began: Date
        /// How long it took the last time, to show how far along it is.
        var usual: Double?
        var url: URL?
        var stage = Stage.starting
    }
    @Published private(set) var launches: [Launch] = []

    func stage(_ root: String) -> Stage? { launches.last { $0.root == root }?.stage }
    func dismiss(_ l: Launch) { withAnimation(Motion.content) { launches.removeAll { $0.id == l.id } } }

    /// The part that stands for the project: the one with a local address, else a website before an API, else the first with a port.
    static func front(_ stack: Stack, routes: [DomainRoute]) -> StackPart? {
        let ports = stack.parts.filter { $0.port != nil }
        let site = { (p: StackPart) in ["web", "site", "frontend", "app", "www"].contains(p.name.lowercased()) ? 0 : 1 }
        // With addresses: the website's, else the shortest (shop.test before admin.shop.test).
        let mine = routes.filter { $0.enabled && $0.project == stack.root && $0.localPort != nil }
        let addressed = ports.compactMap { p in mine.filter { $0.localPort == p.port }.map { $0.sampleHost.split(separator: ".").count }.min().map { (p, $0) } }
        if let best = addressed.min(by: { (site($0.0), $0.1) < (site($1.0), $1.1) }) { return best.0 }
        return ports.min { site($0) < site($1) }
    }
    /// Where the project opens: its local address over HTTPS when it has one, else localhost.
    static func url(_ stack: Stack, model: Model) -> URL? {
        let routes = Module.domains.isOn ? model.localDomains.routes : []
        guard let port = front(stack, routes: routes)?.port else { return nil }
        if let r = routes.first(where: { $0.enabled && $0.localPort == port && $0.project == stack.root }) { return URL(string: model.localDomains.url(r)) }
        return URL(string: "http://localhost:\(port)")
    }

    /// Starts whatever of the project isn't running. With `open`, its page opens as soon as it answers.
    func start(_ stack: Stack, model: Model, open: Bool = false) {
        guard stage(stack.root) != .starting else { return }
        let times = UserDefaults.standard.dictionary(forKey: "launchTimes") as? [String: Double] ?? [:]
        let l = Launch(root: stack.root, name: stack.name, began: Date(), usual: Demo.on ? 2 : times[stack.root], url: Self.url(stack, model: model))
        withAnimation(Motion.content) { launches.removeAll { $0.root == stack.root }; launches.append(l) }
        let stacks = model.stacks
        if Demo.on {
            Task { try? await Task.sleep(for: .seconds(2)); finish(l, .ready(2.1)) }
            return
        }
        for p in stack.parts { stacks.problems[stack.root + "|" + p.name] = nil } // an earlier try's
        stacks.start(stack, procs: model.live.snapshot?.procs ?? [])
        let front = Self.front(stack, routes: Module.domains.isOn ? model.localDomains.routes : [])
        Task {
            while Date().timeIntervalSince(l.began) < 120 {
                try? await Task.sleep(for: .milliseconds(250))
                if let why = trouble(stack, since: l.began, stacks) { finish(l, .failed(why)); return }
                // Stopped again before it was up: nothing to say.
                if stack.parts.contains(where: { (stacks.stoppedHere[stack.root + "|" + $0.name] ?? .distantPast) > l.began }) { dismiss(l); return }
                let up: Bool
                if let f = front, let port = f.port {
                    // Ours or the project's own, so another program on its port isn't taken for it.
                    switch stacks.state(f, stack.root, procs: model.live.snapshot?.procs ?? []) {
                    case .ours, .elsewhere: up = await Task.detached { StackStore.answers(port) }.value
                    default: up = false
                    }
                } else { up = stack.parts.allSatisfy { if case .ours = stacks.state($0, stack.root, procs: []) { true } else { false } } }
                guard up else { continue }
                let took = Date().timeIntervalSince(l.began)
                var t = UserDefaults.standard.dictionary(forKey: "launchTimes") as? [String: Double] ?? [:]
                t[stack.root] = took; UserDefaults.standard.set(t, forKey: "launchTimes")
                finish(l, .ready(took))
                if open, let u = l.url { NSWorkspace.shared.open(u) }
                model.tick(full: true)
                return
            }
            finish(l, .failed("It started, but nothing answers yet. Its logs may say why."))
        }
    }
    private func trouble(_ stack: Stack, since: Date, _ stacks: StackStore) -> String? {
        if let b = stacks.blocked[stack.root] { return b }
        for p in stack.parts {
            let k = stack.root + "|" + p.name
            if let c = stacks.crashes[k], c.at > since { return "\(p.name) stopped: \(c.tail.last ?? c.exit.summary)" }
            if let w = stacks.problems[k] { return "\(p.name): \(w)" }
        }
        return nil
    }
    private func finish(_ l: Launch, _ s: Stage) {
        guard let i = launches.firstIndex(where: { $0.id == l.id }) else { return }
        withAnimation(Motion.content) { launches[i].stage = s }
        switch s {
        case .ready(let took): Notifier.launch(l.name, root: l.root, ready: took, why: nil, url: l.url)
        case .failed(let why): Notifier.launch(l.name, root: l.root, ready: nil, why: why, url: l.url)
        case .starting: break
        }
        guard case .ready = s else { return } // a failure stays until it's closed
        Task { try? await Task.sleep(for: .seconds(6)); dismiss(l) }
    }

    /// Restarts what runs of a project, each part once the old one has gone.
    static func restart(_ stack: Stack, model: Model) {
        let stacks = model.stacks, procs = model.live.snapshot?.procs ?? []
        for p in stack.parts {
            switch stacks.state(p, stack.root, procs: procs) {
            case .ours: stacks.relaunch(stack, p, model: model)
            case .elsewhere: stacks.restartRunning(stack, p, model: model)
            default: break
            }
        }
    }
    /// Parts that stopped on their own, to start again in one click.
    static func crashed(_ stack: Stack, _ stacks: StackStore) -> [StackPart] { stack.parts.filter { stacks.crashes[stack.root + "|" + $0.name] != nil } }
}

/// The launches going on now, in the window's corner: a bar that fills at the project's usual pace, then Open.
struct LaunchCards: View {
    let model: Model
    @ObservedObject private var store = LaunchStore.shared
    @ObservedObject private var toasts = Toasts.shared
    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            ForEach(toasts.list) { ToastCard(toast: $0) }
            ForEach(store.launches.suffix(4)) { card($0) }
        }
        .padding(Metrics.page)
        .task { if Demo.on, UserDefaults.standard.bool(forKey: "demoToasts") { try? await Task.sleep(for: .seconds(2)); Demo.toasts() } }
    }
    private func card(_ l: LaunchStore.Launch) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ProjectLogo(root: l.root, side: 28)
                VStack(alignment: .leading, spacing: 2) {
                    switch l.stage {
                    case .starting:
                        Text("Starting \(l.name)").fontWeight(.semibold)
                        TimelineView(.periodic(from: l.began, by: 1)) { t in
                            Text("\(max(0, Int(t.date.timeIntervalSince(l.began))))s" + (l.usual.map { " · usually \(Self.span($0))" } ?? "")).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                    case .ready(let s):
                        Text("\(l.name) is ready").fontWeight(.semibold)
                        Text("in \(Self.span(s))" + (l.url?.host.map { " · \($0)" } ?? "")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    case .failed(let why):
                        Text("\(l.name) didn't start").fontWeight(.semibold)
                        Text(why).font(.caption).foregroundStyle(.secondary).lineLimit(3).help(why)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                switch l.stage {
                case .starting: EmptyView()
                case .ready: if let u = l.url { Button("Open") { NSWorkspace.shared.open(u); store.dismiss(l) }.primaryAction() }
                case .failed: Button("Show Why") { model.openProject(l.root, tab: .overview); store.dismiss(l) }.secondaryAction()
                }
                SquareIconButton("xmark", "Close") { store.dismiss(l) }
            }.smallControls()
            if l.stage == .starting {
                TimelineView(.animation(minimumInterval: 1 / 20, paused: Motion.reduced)) { t in
                    // Slows as it nears the end, so it never claims to be done before it is.
                    let x = t.date.timeIntervalSince(l.began) / max(1, l.usual ?? 6)
                    FillBar(fraction: 1 - exp(-1.6 * max(0, x)), color: .controlAccentColor)
                }.frame(height: 4)
            }
        }
        .padding(12).frame(width: 340).floatingSurface(cornerRadius: 12)
        .tonedEdge(tone(l.stage).color, radius: 12)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .contain)
    }
    private func tone(_ s: LaunchStore.Stage) -> Tone { switch s { case .starting: .info; case .ready: .good; case .failed: .critical } }
    static func span(_ s: Double) -> String { s < 10 ? String(format: "%.1fs", s) : s < 60 ? "\(Int(s.rounded()))s" : "\(Int(s) / 60)m \(Int(s) % 60)s" }
}

/// A project's logo: its framework's, from its saved parts, its folder, or what serves it now.
struct ProjectLogo: View {
    let root: String
    var side: CGFloat = 24
    /// Passed in where it's known, so the logo is drawn again when they change.
    var stack: Stack? = nil
    var serving: Proc? = nil
    var body: some View {
        if let i = image { Image(nsImage: i).resizable().interpolation(.high).frame(width: side, height: side) }
        else { FeatureIcon(symbol: "folder.fill", side: side) }
    }
    private static var known: [String: String] = [:]
    private var image: NSImage? { Self.slug(root, stack: stack, serving: serving).flatMap { Icons.logoTile($0, side: side) } }
    /// Which logo stands for a project, for the widgets too.
    static func slug(_ root: String, stack: Stack? = nil, serving: Proc? = nil) -> String? {
        if known[root] == nil {
            let model = Delegate.current?.model
            let saved = stack ?? model?.stacks.stacks.first { $0.root == root }
            let proc = serving ?? model?.live.snapshot?.procs.first { $0.projectRoot == root && !$0.listeners.isEmpty }
            // Once known it stays; one without a logo yet may get one when it runs.
            known[root] = saved.flatMap { Frameworks.of($0).lazy.compactMap(\.logo).first } ?? Frameworks.project(root)?.logo ?? proc.flatMap { Frameworks.of($0)?.logo }
        }
        return known[root]
    }
}

/// Overview's first row: every project one click from running, open in the browser, or back after a crash.
struct LaunchStrip: View {
    let model: Model
    @ObservedObject var stacks: StackStore
    @ObservedObject var live: Live
    @ObservedObject private var launches = LaunchStore.shared
    @AppStorage("pinnedProjects") private var pinnedText = ""
    private struct Item { let stack: Stack, up: Int, crashed: [StackPart], memory: UInt64, cpu: Double, serving: Proc? }
    var body: some View {
        let procs = live.snapshot?.procs ?? [], pinned = Set(pinnedText.split(separator: "\n").map(String.init)), recent = PaletteUses.projects()
        let list = stacks.stacks.map { s -> Item in
            let mine = procs.filter { $0.projectRoot == s.root }
            let up = s.parts.filter { switch stacks.state($0, s.root, procs: procs) { case .ours, .elsewhere: true; default: false } }.count
            return Item(stack: s, up: up, crashed: LaunchStore.crashed(s, stacks), memory: mine.reduce(0) { $0 + ($1.memory ?? 0) }, cpu: mine.reduce(0) { $0 + ($1.cpu ?? 0) }, serving: mine.first { !$0.listeners.isEmpty })
        }.sorted { a, b in
            let k: (Item) -> (Int, Int, Double, String) = { i in (pinned.contains(i.stack.root) ? 0 : 1, i.up > 0 || !i.crashed.isEmpty ? 0 : 1, -(recent[i.stack.root] ?? 0), i.stack.name.lowercased()) }
            return k(a) < k(b)
        }.filter { $0.up > 0 || !$0.crashed.isEmpty || !model.board.board.isHidden($0.stack.root) }
        if !list.isEmpty {
            let running = list.filter { $0.up > 0 }.count
            SectionCard(title: "Your projects", detail: running > 0 ? "\(running) of \(list.count) running" : "\(list.count)",
                        link: list.count > 8 ? "All projects" : nil, go: { model.show(.projects) }) {
                Button { model.palette = true } label: { HStack(spacing: 6) { Text("Start anything"); KeyCap("⌘K") } }.buttonStyle(.plain).foregroundStyle(.secondary).font(.callout)
                Button("New Project…") { model.newProject() }.secondaryAction()
            } content: {
                FillGrid(count: min(8, list.count), minimum: 250) { ForEach(list.prefix(8), id: \.stack.root) { tile($0) } }.padding(Metrics.cardPadding)
            }
        }
    }
    private func tile(_ i: Item) -> some View {
        let s = i.stack, starting = launches.stage(s.root) == .starting
        let tone: Tone = starting ? .info : !i.crashed.isEmpty ? .critical : i.up > 0 ? .good : .neutral
        return LaunchTile(tone: tone, action: { model.openProject(s.root) }) {
            ProjectLogo(root: s.root, side: 30, stack: s, serving: i.serving).opacity(i.up > 0 || starting || !i.crashed.isEmpty ? 1 : 0.55)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).fontWeight(.semibold).lineLimit(1)
                HStack(spacing: 5) {
                    Dot(tone: tone)
                    Text(starting ? "Starting…" : !i.crashed.isEmpty ? "\(i.crashed.map(\.name).joined(separator: ", ")) crashed" : i.up == 0 ? "Stopped" : i.memory > 0 ? "\(Format.cpu(i.cpu)) · \(Format.memory(i.memory))" : "Running")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                if starting { Spinner() }
                else if !i.crashed.isEmpty {
                    SquareIconButton("arrow.clockwise", "Restart \(i.crashed.map(\.name).joined(separator: ", "))", tone: .good) { stacks.start(s, parts: i.crashed, procs: live.snapshot?.procs ?? []) }
                }
                if i.up > 0, !starting {
                    if let u = LaunchStore.url(s, model: model) { SquareIconButton("safari", "Open \(u.host ?? s.name)") { NSWorkspace.shared.open(u) } }
                    SquareIconButton("stop.fill", "Stop \(s.name)", tone: .critical) { stacks.stop(s, model: model) }
                } else if !starting, i.crashed.isEmpty {
                    SquareIconButton("play.fill", "Start \(s.name) and open it when it's ready", tone: .good) { LaunchStore.shared.start(s, model: model, open: true) }
                }
            }.smallControls()
        }.help("Open \(s.name)'s page")
    }
}
private struct LaunchTile<C: View>: View {
    let tone: Tone, action: () -> Void
    @ViewBuilder var content: C
    @State private var hovering = false
    var body: some View {
        HStack(spacing: 10) { content }
            .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity)
            .outlinedBox(fill: Color.primary.opacity(hovering ? 0.05 : 0))
            .tonedEdge(tone == .neutral || tone == .good ? .clear : tone.color, radius: Metrics.box)
            .contentShape(Rectangle()).onTapGesture(perform: action).onHover { hovering = $0 }
            .accessibilityElement(children: .contain)
    }
}
