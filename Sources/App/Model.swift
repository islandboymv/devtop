import AppKit
import Combine
import Engine
import SwiftUI

enum Section: String, CaseIterable, Identifiable {
    case overview = "Overview", stacks = "Stacks", ports = "Servers", projects = "Projects", services = "Port Registry", databases = "Services", brew = "Homebrew", sites = "Sites", domains = "Domains", mail = "Mail", ssh = "SSH",
         agents = "Agents", git = "Git", docker = "Docker", network = "Network", history = "History", storage = "Storage", processes = "Processes", tree = "Process Tree"
    static let order: [Section] = [.overview, .projects, .git, .agents, .ports, .domains, .databases, .mail, .ssh, .network, .storage, .history]
    /// Screens folded into another: Stacks into Projects; Ports, the port registry, Sites and Docker into Servers;
    /// Databases and Homebrew into Services.
    var mergedInto: Section? {
        switch self {
        case .stacks: .projects
        case .services, .sites, .docker: .ports
        case .brew: .databases
        default: nil
        }
    }
    /// The sidebar item that stands for this screen: the process tree is a view of Processes.
    var sidebarItem: Section { self == .tree ? .processes : self }
    /// A saved screen name, including ones from before screens were merged.
    static func saved(_ name: String?) -> Section? {
        guard let name else { return nil }
        let s = name == "Ports" ? .ports : name == "Databases" ? .databases : Section(rawValue: name)
        return s.map { $0.mergedInto ?? $0 }
    }
    /// Sidebar items for the modules that are on.
    static var develop: [Section] { order.filter(\.shown) }
    /// Every sidebar item in the order it appears (Overview, then each group), for ⌘1–⌘9.
    static var sidebar: [Section] { [.overview] + SidebarGroup.allCases.flatMap(\.items) }
    /// The module that adds this screen; nil for screens that are always there.
    var module: Module? { Module.allCases.first { $0.sections.contains(self) } }
    var shown: Bool {
        if self == .databases { return Module.databases.isOn || Module.brew.isOn } // database servers, Homebrew's services, or both
        return mergedInto == nil && (module?.isOn ?? true)
    }
    var isTable: Bool { [.processes, .tree].contains(self) }
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .stacks: "play.rectangle.on.rectangle"
        case .services: "checklist"
        case .databases: "gearshape.2"
        case .brew: "mug"
        case .sites: "globe"
        case .domains: "link"
        case .mail: "envelope"
        case .ssh: "server.rack"
        case .network: "arrow.up.arrow.down"
        case .ports: "network"
        case .projects: "folder"
        case .agents: "sparkles"
        case .git: "arrow.triangle.branch"
        case .docker: "shippingbox"
        case .history: "chart.xyaxis.line"
        case .storage: "externaldrive"
        case .processes: "list.bullet"
        case .tree: "list.bullet.indent"
        }
    }
}

/// The sidebar's groups, by what a developer is looking for: their own work, what is running and reachable,
/// and the Mac underneath.
enum SidebarGroup: String, CaseIterable, Identifiable {
    case work = "Work", running = "Running", mac = "This Mac"
    var id: String { rawValue }
    var sections: [Section] {
        switch self {
        case .work: [.projects, .git, .agents] // Stacks are part of Projects
        case .running: [.ports, .domains, .databases, .mail, .ssh] // Servers: ports, registry, containers, Herd sites. Domains: names with HTTPS. Services: databases and background services
        case .mac: [.network, .storage, .history, .processes] // Processes has a List and a Tree view
        }
    }
    /// The items whose modules are on; a group with none is left out.
    var items: [Section] { sections.filter(\.shown) }
}

struct Server: Identifiable {
    let proc: Proc, port: UInt16, addresses: [String]
    /// The other processes that answer on the same port for it: `php artisan serve`'s workers, a Node cluster, Puma.
    var workers: [Proc] = []
    var procs: [Proc] { [proc] + workers }
    var cpu: Double? { let l = procs.compactMap(\.cpu); return l.isEmpty ? nil : l.reduce(0, +) }
    var memory: UInt64? { let l = procs.compactMap(\.memory); return l.isEmpty ? nil : l.reduce(0, +) }
    var id: String { "\(proc.pid):\(proc.key.start):\(port)" }
    var stats: String { "\(Int((cpu ?? 0).rounded()))% CPU · \(Format.memory(memory)) · \(Format.uptime(proc.key))" }
    /// Reachable from other machines on the network, not only this Mac.
    var exposed: Bool { addresses.contains { !$0.hasPrefix("127.") && $0 != "::1" } }
    var url: URL? {
        let local = addresses.contains { $0 == "*" || $0.hasPrefix("127.") || $0 == "::1" }
        let a = addresses.first ?? "localhost"
        return URL(string: "http://\(local ? "localhost" : a.contains(":") ? "[\(a)]" : a):\(port)")
    }
    static func all(_ procs: [Proc]) -> [Server] {
        let each = procs.flatMap { p in
            Dictionary(grouping: p.listeners, by: \.port).map { Server(proc: p, port: $0.key, addresses: $0.value.map(\.address)) }
        }
        return Dictionary(grouping: each, by: \.port).values.flatMap(merged).sorted { ($0.port, $0.proc.pid) < ($1.port, $1.proc.pid) }
    }
    /// Processes that share one port are one server when one started the other, or when the same parent started them and
    /// they run the same program. Two programs that merely hold the same port number (on different addresses) stay apart.
    private static func merged(_ list: [Server]) -> [Server] {
        guard list.count > 1 else { return list }
        let byPid = Dictionary(list.map { ($0.proc.pid, $0) }, uniquingKeysWith: { a, _ in a })
        func top(_ s: Server) -> Int32 {
            var p = s.proc, seen: Set<Int32> = [p.pid]
            while let up = byPid[p.ppid]?.proc, seen.insert(up.pid).inserted { p = up }
            guard p.ppid > 1 else { return p.pid }
            return list.filter { $0.proc.ppid == p.ppid && $0.proc.name == p.name && $0.proc.projectRoot == p.projectRoot }.map(\.proc.pid).min() ?? p.pid
        }
        return Dictionary(grouping: list, by: top).map { lead, all in
            guard all.count > 1, let first = byPid[lead] else { return all[0] }
            var seen: Set<String> = []
            return Server(proc: first.proc, port: first.port, addresses: (first.addresses + all.flatMap(\.addresses)).filter { seen.insert($0).inserted },
                          workers: all.map(\.proc).filter { $0.key != first.proc.key }.sorted { $0.pid < $1.pid })
        }
    }
}

struct ProjectUsage: Identifiable {
    let root: String, procs: [Proc]
    var id: String { root }
    var name: String { (root as NSString).lastPathComponent }
    var cpu: Double { procs.reduce(0) { $0 + ($1.cpu ?? 0) } }
    var memory: UInt64 { procs.reduce(0) { $0 + ($1.memory ?? 0) } }
    static func all(_ procs: [Proc]) -> [ProjectUsage] {
        let passing = Stop.passing(procs)
        return Dictionary(grouping: procs.filter { $0.projectRoot != nil && !passing.contains($0.pid) }, by: { $0.projectRoot! }).map { .init(root: $0.key, procs: $0.value) }
    }
}

/// What Overview and the menu panel show below the graphs. Built off the main thread.
struct Digest {
    var servers: [Server] = [], projects: [ProjectUsage] = [], insights: [Insight] = [], busiest: [Proc] = [], agents: [AgentSession] = []
    var tunnels: [Tunnel] = []
    /// Projects something of their own runs in: not only a terminal, an editor, or an agent with what it started.
    var atWork: Set<String> = []
    var processCount = 0
    /// Exactly the visible text, so an unchanged digest is never republished.
    let signature: [String]
    init(_ procs: [Proc] = [], registry: PortRegistry? = nil, ownList: Bool = false, extra: [Insight] = [], sessions: [AgentSession]? = nil, tunnels known: [ProcKey: [Tunnel]] = [:], started: Set<ProcKey> = []) {
        tunnels = Tunnels.find(procs, known: known)
        servers = Server.all(procs).filter { DevServer.matches($0.proc) }
            .sorted { ($0.proc.projectRoot == nil ? 1 : 0, $0.port) < ($1.proc.projectRoot == nil ? 1 : 0, $1.port) }
        projects = ProjectUsage.all(procs).sorted { $0.memory > $1.memory }
        // With Devtop's own list (no PORTS.md), a server outside your saved projects isn't a mistake worth flagging.
        insights = Insights.find(procs, registry: registry, tunnels: tunnels, started: started).filter { !ownList || $0.kind != .unregistered } + extra
        busiest = Array(procs.filter { ($0.cpu ?? 0) >= 0.5 }.sorted { ($0.cpu ?? 0) > ($1.cpu ?? 0) }.prefix(5))
        agents = sessions ?? AgentSession.all(procs)
        let theirs = Set(agents.flatMap { [$0.proc.pid] + $0.children.map(\.pid) })
        atWork = Set(projects.filter { $0.procs.contains { p in !Stop.isInteractive(p) && !Stop.isIdle(p) && (!theirs.contains(p.pid) || p.listeners.contains { AgentSession.served($0.port) }) } }.map(\.root))
        processCount = procs.count
        signature = servers.map { $0.id + $0.stats + $0.addresses.joined() } + projects.map { "\($0.root)\($0.procs.count)\(Format.cpu($0.cpu))\(Format.memory($0.memory))" }
            + insights.map { $0.id + $0.text } + agents.map { "\($0.proc.pid)\(Format.cpu($0.cpu))\(Format.memory($0.memory))\($0.children.count)" }
            + busiest.map { "\($0.pid)\(Format.cpu($0.cpu))" } + tunnels.map(\.id)
    }
}

@MainActor final class DigestStore: ObservableObject {
    @Published var digest = Digest()
    /// Whether a saved project is up; nil for one that isn't saved. Set by the model.
    var savedUp: (String) -> Bool? = { _ in nil }
    /// The projects that run. A saved one does when one of its parts or servers is up, so a terminal or an agent open in its
    /// folder doesn't count; any other does while something of its own runs from its folder.
    var running: [ProjectUsage] {
        let serving = Set(digest.servers.compactMap(\.proc.projectRoot))
        return digest.projects.filter { serving.contains($0.root) || savedUp($0.root) ?? digest.atWork.contains($0.root) }
    }
}

/// Changes every tick. Kept apart from `Model` so only the views that show live numbers redraw.
@MainActor final class Live: ObservableObject {
    var snapshot: Snapshot?
    /// While no window shows, readings are kept but nothing is redrawn for them.
    var quiet = false
    var stats = SystemStats() { willSet { if !quiet { objectWillChange.send() } } }
    var cpu: [Float] = [], memory: [Float] = [], down: [Float] = [], up: [Float] = []
    /// Disk reads and writes across all processes, bytes per second: history and the latest value.
    var diskRead: [Float] = [], diskWrite: [Float] = []
    var readRate = 0.0, writeRate = 0.0
}

/// Calls back only when the visible text changes, so the menu bar item redraws as little as possible.
@MainActor final class MenuBar {
    private var text = ""
    private var last = Date.distantPast
    var onChange: ((String) -> Void)?
    var enabled: Bool { Self.isOn }
    static var isOn: Bool { UserDefaults.standard.object(forKey: "menuBar") as? Bool ?? true }
    func update(_ s: SystemStats) {
        let t = "\(Int(s.cpu.rounded()))%"
        // Redrawing a status item is surprisingly costly, so limit how often it happens.
        guard t != text, text.isEmpty || -last.timeIntervalSinceNow > 5.5 else { return }
        text = t; last = Date(); onChange?(t)
    }
}

@MainActor final class DetailStore: ObservableObject {
    @Published var proc: Proc?
    @Published var detail: Detail?
    @Published var ancestors: [Proc] = []
}

@MainActor final class Model: ObservableObject {
    @Published var section: Section = Section.saved(UserDefaults.standard.string(forKey: "section")) ?? .overview { didSet {
        if let m = section.mergedInto { section = m; return } // an old screen name opens the screen it is part of now
        // A filter a link put in the search field goes when you move on; one you typed, or changed, stays.
        // Between the list and the tree of Processes it stays: same screen, seen another way.
        let sameScreen = section != oldValue && section.isTable && oldValue.isTable
        if section != oldValue { if section.isTable { peek = nil } else { closePeek() } } // the panel belongs to the screen it was opened on
        if let q = linkQuery, !sameScreen { linkQuery = nil; if query == q { query = "" } }
        // What this screen shows may not have been worked out while another was open (a search on History needs no list
        // of servers): do it now rather than at the next refresh, so nothing opens saying 0 processes.
        if Self.readsDigest.contains(section), -digestRead.timeIntervalSinceNow > 4 { tick(full: true) }
        if section == .ports, Module.docker.isOn { docker.refresh(every: 0, force: true) }
    } }
    private static let readsDigest: Set<Section> = [.overview, .projects, .ports, .agents, .services, .processes, .tree]
    private var digestRead = Date.distantPast, fullWanted = false
    @Published var query = ""
    /// The details panel open beside the current screen (see `inspect`).
    @Published var peek: Peek?
    /// The search a link filled in ("pid:812" from a server's row), until you leave the screen it opened.
    private var linkQuery: String?
    @Published var paused = false
    /// Whether the Processes inspector opens for a selected process; remembered between launches.
    @Published var inspector = UserDefaults.standard.object(forKey: "inspector") as? Bool ?? true {
        didSet { UserDefaults.standard.set(inspector, forKey: "inspector") }
    }
    let menuBar = MenuBar()
    let digests = DigestStore()
    let git = GitStore(), docker = DockerStore(), storage = StorageStore(), events = EventStore(), mail = MailStore(), groups = GroupStore(), board = BoardStore(), healthSummary = HealthSummaryStore(), traffic = TrafficStore()
    let tunnels = TunnelStore()
    let domains = DomainStore()
    /// Devtop's own local domains (devtopd): names with HTTPS for projects.
    let localDomains = LocalDomainsStore()
    /// The port whose domains sheet is open.
    @Published var domainTarget: Server?
    let stacks = StackStore(), extras = ExtrasStore(), checks = CheckStore(), net = NetStore(), health = HealthStore(), shares = ShareStore()
    let watchers = Watchers()
    let modules = ModuleStore()
    private var moduleWatch: AnyCancellable?
    @Published var logs: LogRequest?
    @Published var dbSetup: DBSetupRequest?
    /// Opens the database browser.
    @Published var dbBrowse: DBBrowseRequest?
    /// Asks Services to open New Database Server (from the welcome).
    @Published var newDBServer = false
    /// A project page to open on Projects (its folder), from a link, the menu bar or a notification.
    @Published var pageRequest: String?
    /// "Add to a Group…" from a project card asks for the group sheet.
    @Published var groupRequest: StackGroup?
    @Published var categoryRequest: CategoryEdit?
    /// Opens New Project on Projects, from anywhere.
    @Published var newProjectRequest = false
    func newProject() { closePeek(); show(.projects); newProjectRequest = true }
    /// A stack to open in the stack editor on Projects (from another screen, such as a domain with nothing to start).
    @Published var stackRequest: Stack?
    /// A "Run with Devtop" link waiting for the person to agree (or to read why it can't be used).
    @Published var cloneRequest: CloneRequest?
    /// The What's New sheet: after an update, or from Help › What's New in Devtop.
    @Published var whatsNew: WhatsNewRequest?
    /// The setup steps of the first launch, opened again from Help › Setup Guide.
    @Published var setupGuide = false
    /// The step the setup guide opens on; the first unless something else sent you there.
    var setupStep: WelcomeSheet.Step?
    func showSetup(_ step: WelcomeSheet.Step? = nil) { openMain(); setupStep = step; setupGuide = true }
    /// A problem to hand to a coding agent (Fix with Agent…).
    @Published var fixRequest: FixRequest?
    func openProject(_ root: String, tab: ProjectTab? = nil) {
        if let tab { ProjectTab.last[root] = tab; tabRequest = tab }
        closePeek() // also when already on Projects
        pageRequest = root; show(.projects) // asked for first, so Projects opens on the page without building its list
    }
    /// A tab for the project page to switch to, also when it is already open.
    @Published var tabRequest: ProjectTab?
    /// The repository for the Git tab to show, for a project that has several.
    @Published var repoRequest: String?
    /// Open the Git tab on CI/CD, from a notification.
    @Published var buildsRequest = false
    /// The run to open there.
    var runRequest: Int?
    /// A server for the SSH page to open.
    @Published var serverRequest: String?
    func showServer(_ alias: String) { closePeek(); show(.ssh); serverRequest = alias }
    func showBuilds(_ project: String, repo: String, run: Int? = nil) { repoRequest = repo; runRequest = run; buildsRequest = true; openProject(project, tab: .git) }
    @Published var diagnosing = false
    @Published var diagnoseSheet = false
    /// Text the command palette types in when it opens (demo tour only).
    var paletteSeed: String?
    let history = History(path: ProcessInfo.processInfo.environment["DEVTOP_HISTORY"] ?? Paths.support + "/history.sqlite")
    weak var table: TableController?
    @Published var palette = false
    /// devtop://servers, devtop://projects?q=…: links from the widgets. The host is the screen, `q` a search.
    func open(_ url: URL) {
        guard url.scheme == "devtop" else { return }
        let screens: [String: Section] = ["overview": .overview, "projects": .projects, "agents": .agents, "servers": .ports, "domains": .domains,
                                          "services": .databases, "mail": .mail, "git": .git, "ssh": .ssh, "network": .network, "storage": .storage, "history": .history, "processes": .processes]
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
        if let s = screens[url.host ?? ""] { show(s, query: q ?? "") }
        // devtop://services?new=1 opens New Database Server.
        if url.host == "services", URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: { $0.name == "new" }) == true { newDBServer = true }
        // From the command line: devtop://start?root=…, devtop://stop?root=…, devtop://project?root=…
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        // devtop://reload: the saved projects changed outside the window (`devtop mcp` added one).
        if url.host == "reload" { stacks.reloadIfChanged(); return }
        // devtop://clone?repo=https://github.com/owner/name: a "Run with Devtop" button. Any page can open it, so it
        // only asks; cloning waits for the person's click in the sheet.
        if url.host == "clone" {
            openMain()
            // One at a time: another link can't replace a sheet that is open, perhaps with a clone under way.
            guard cloneRequest == nil else { NSApp.activate(); return }
            show(.projects)
            cloneRequest = CloneRequest(result: RepoLink.parse(link: url))
            NSApp.activate(); return
        }
        // A project saved or changed a moment ago from outside (`devtop mcp` add_project, then start_project) may not
        // be read yet: start what is saved now, not what was read before.
        if items.contains(where: { $0.name == "root" }) { stacks.reloadIfChanged() }
        if let root = items.first(where: { $0.name == "root" })?.value, let stack = stacks.stacks.first(where: { $0.root == root }) {
            let parts = items.first { $0.name == "part" }?.value.flatMap { p in stack.parts.filter { $0.name == p } }
            // Any web page can open a devtop:// link. Devtop's widgets, command-line tool and MCP server add this Mac's
            // key; without it, the person says yes first.
            if LinkKey.needsConsent(url), !confirmLink(url.host ?? "", stack, part: items.first { $0.name == "part" }?.value) { return }
            switch url.host {
            case "start": stacks.start(stack, parts: parts, procs: live.snapshot?.procs ?? []); WidgetFeed.soon(self); return // stays in the background
            // From a widget: opens the project's page in the browser.
            case "visit": if let u = LaunchStore.url(stack, model: self) { NSWorkspace.shared.open(u) }; return
            case "stop":
                WidgetFeed.soon(self)
                // A part Devtop still runs under a name the project no longer has.
                if let p = items.first(where: { $0.name == "part" })?.value, parts?.isEmpty == true {
                    for s in stacks.runner.running where s.root == root && s.part == p { _ = stacks.runner.stop(s) }
                    return
                }
                stacks.stop(stack, parts: parts, model: self); return
            case "project":
                // devtop://project?root=…&tab=Jobs opens that tab.
                openProject(root, tab: items.first { $0.name == "tab" }?.value.flatMap(ProjectTab.init(rawValue:)))
            default: break
            }
        }
        // A project that isn't saved has a page too.
        else if url.host == "project", let root = items.first(where: { $0.name == "root" })?.value, FileManager.default.fileExists(atPath: root) { openProject(root) }
        NSApp.activate()
    }
    /// Asks before a link from outside Devtop starts, stops or opens a project.
    private func confirmLink(_ verb: String, _ stack: Stack, part: String?) -> Bool {
        let what = stack.name + (part.map { " (\($0))" } ?? "")
        let action = ["start": "Start", "stop": "Stop", "visit": "Open"][verb] ?? "Continue"
        let a = NSAlert()
        a.messageText = "\(action) \(what)?"
        a.informativeText = "A link opened outside Devtop asked to \(action.lowercased()) \(what). If you didn't click a Devtop button or run a devtop command just now, choose Cancel."
        a.addButton(withTitle: action)
        a.addButton(withTitle: "Cancel")
        NSApp.activate()
        return ask(a)
    }
    /// Replaced in end-to-end tests; everywhere else it asks the person.
    var ask: (NSAlert) -> Bool = { $0.runModal() == .alertFirstButtonReturn }
    var tell: (NSAlert) -> Void = { $0.runModal() }
    private var tickCount = 0
    private var reorder = false
    /// True once after something was stopped, so tables drop it straight away.
    func takeReorder() -> Bool { defer { reorder = false }; return reorder }
    let live = Live(), details = DetailStore()
    let updates = PassthroughSubject<Snapshot, Never>()
    var openMain: () -> Void = {}
    private(set) var selection: ProcKey?
    private let queue = DispatchQueue(label: "sampler", qos: .utility)
    private let sampler: ProcessSource = Demo.on ? DemoSource() : Sampler()
    private var timer: Timer?
    private var busy = false
    private var visible = true
    private var menuOpen = false
    private var lastFull = Date.distantPast
    private(set) var registry: PortRegistry?
    private var registryDate: Date?
    var debugState: String { "visible=\(visible) menuOpen=\(menuOpen)" }
    var active: Bool { visible || menuOpen }

    init() {
        domains.devtop = { [unowned self] in Module.domains.isOn ? localDomains.asLocalDomains : [] }
        // Public links to a server with a local domain go through Devtop's proxy, so their requests are recorded.
        shares.captureRoute = { [unowned self] port in
            guard Module.domains.isOn, localDomains.running,
                  let r = localDomains.routes.first(where: { $0.enabled && $0.localPort == port }) else { return nil }
            return (localDomains.settings.httpPort, r.sampleHost)
        }
        // Asked for at once, not at the first tick of an active window: cards name projects by their address.
        if Module.domains.isOn { localDomains.refresh() }
        domains.devtopReady = { [unowned self] in Module.domains.isOn && localDomains.running }
        digests.savedUp = { [unowned self] in Module.stacks.isOn ? stacks.isUp($0, procs: live.snapshot?.procs ?? []) : nil }
        stacks.dockerPaused = { [unowned self] in Module.docker.isOn && docker.paused }
        stacks.added = { [unowned self] stack, config in
            guard Module.domains.isOn, localDomains.running, !config.domains.isEmpty, localDomains.routes(for: stack.root).isEmpty,
                  let part = stack.parts.first(where: { $0.port != nil }), let port = part.port else { return }
            if !config.apps.isEmpty { // each app's addresses to the port it has here
                for a in config.addresses { localDomains.link(project: stack.root, part: a.part, port: stack.parts.first { $0.name == a.part }?.port ?? a.port, domains: a.domains, https: a.https) }
                return
            }
            localDomains.link(project: stack.root, part: part.name, port: port, domains: config.domains, https: config.https ?? true)
        }
        domains.addDevtop = { [unowned self] name, port, done in
            localDomains.add(DomainRoute(domain: name, target: "http://127.0.0.1:\(port)", preserveHost: true), done: done)
        }
        loadRegistry()
        checks.model = self; checks.schedule()
        health.model = self; health.start()
        if Demo.on { storage.scan(nil); storage.findCleanup(projects: nil, docker: nil) }
        if Module.mail.isOn { mail.start() }
        traffic.model = self; traffic.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in // after launch has settled
            guard let self else { return }
            self.storage.remindIfDue(projects: self.registry?.scope ?? [NSHomeDirectory() + "/dev", NSHomeDirectory() + "/Developer", NSHomeDirectory() + "/Projects"].first { FileManager.default.fileExists(atPath: $0) })
        }
        moduleWatch = modules.$on.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { self?.modulesChanged() } }
        tick()
        // Second sample soon after launch so CPU figures appear quickly.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.tick(); self?.schedule() }
    }

    /// Set by end-to-end tests, which must run even when the display is asleep.
    var alwaysVisible = false

    func setVisible(_ v: Bool) {
        let v = v || alwaysVisible
        guard v != visible else { return }
        visible = v
        wake()
        schedule()
        if v { tick(full: true) }
    }

    private func wake() {
        guard live.quiet == active else { return }
        live.quiet = !active
        if active { live.objectWillChange.send() } // what was read meanwhile
    }

    func setMenuOpen(_ v: Bool) {
        menuOpen = v
        wake()
        schedule()
        if v { tick(full: true) }
    }

    /// Chosen in Settings, else the first PORTS.md found in the usual places (see docs/port-registry.md).
    static var registryPath: String { if Demo.on { return Demo.ports }; return UserDefaults.standard.string(forKey: "portsRegistry").flatMap { $0.isEmpty ? nil : $0 } ?? Paths.defaultRegistry ?? Paths.registryCandidates[0] }
    private var registryLoaded = ""
    /// Clears what switched-off modules had loaded, and leaves a screen that was just hidden.
    private func modulesChanged() {
        if Module.mail.isOn { mail.start() } else { mail.stop() }
        objectWillChange.send()
        if !section.shown { section = .overview }
        if !Module.docker.isOn { docker.containers = []; docker.available = nil }
        if !Module.git.isOn { git.info = [:]; GitWorkStore.shared.clear() }
        if !Module.agents.isOn { extras.leftovers = []; extras.records = [] }
        if !Module.registry.isOn { registry = nil }
        registryLoaded = ""; loadRegistry()
        checks.schedule()
        tick(full: true)
    }

    /// True when there is no PORTS.md and Devtop keeps the port list itself, from the saved projects.
    private(set) var registryFromStacks = false
    private var stacksSeen: [Stack] = []
    /// The reserved ports and ranges in Devtop's own list.
    private(set) var portBook = PortBook()
    /// The list was changed here: read it again now rather than at the next reading.
    func portsChanged() { registryLoaded = ""; registryDate = nil; registryFromStacks = false; loadRegistry(); objectWillChange.send() }
    private func loadRegistry() {
        guard Module.registry.isOn else { registry = nil; registryLoaded = ""; return }
        if Self.registryPath.hasPrefix("/"), FileManager.default.fileExists(atPath: Self.registryPath) {
            let date = (try? FileManager.default.attributesOfItem(atPath: Self.registryPath))?[.modificationDate] as? Date
            guard date != registryDate || registryLoaded != Self.registryPath || registryFromStacks else { return }
            registryDate = date; registryLoaded = Self.registryPath; registryFromStacks = false
            registry = (try? String(contentsOfFile: Self.registryPath, encoding: .utf8)).map { PortRegistry(markdown: $0) }
            if let scope = registry?.scope, !ProjectName.folders.contains(scope) { ProjectName.folders.insert(scope, at: 0) }
        } else {
            // No PORTS.md: the saved projects are the registry, rebuilt whenever they change.
            let stamp = PortBookFile.stamp
            guard !registryFromStacks || registry == nil || stacksSeen != stacks.stacks || stamp != registryDate else { return }
            stacksSeen = stacks.stacks; registryFromStacks = true; registryLoaded = ""; registryDate = stamp
            portBook = PortBookFile.load()
            registry = PortRegistry.fromStacks(stacks.stacks, book: portBook)
            if let scope = registry?.scope, !ProjectName.folders.contains(scope) { ProjectName.folders.insert(scope, at: 0) }
        }
    }
    /// Every port already spoken for: saved projects, the registry and whatever is listening now.
    var takenPorts: Set<UInt16> {
        SavedPorts.all(stacks.stacks)
            .union(registry?.entries.keys.map { $0 } ?? [])
            .union(live.snapshot?.procs.flatMap { $0.listeners.map(\.port) } ?? [])
    }

    static var interval: Double { let v = UserDefaults.standard.double(forKey: "interval"); return [1, 2, 5].contains(v) ? v : 2 }
    func schedule() {
        timer?.invalidate()
        let t = Timer(timeInterval: active ? Self.interval : 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        t.tolerance = active ? Self.interval / 10 : 1.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func tick(full: Bool = false) {
        guard !paused else { return }
        guard !busy else { fullWanted = fullWanted || full; return } // a reading is under way: the full one follows it
        // Hidden: cheap totals for the menu bar, and a full sample only every 30 seconds to keep insights going.
        if !active, !full, -lastFull.timeIntervalSinceNow < 30 {
            guard menuBar.enabled else { return }
            queue.async { [sampler] in
                let s = sampler.systemOnly()
                DispatchQueue.main.async { MainActor.assumeIsolated { self.record(s) } }
            }
            return
        }
        lastFull = Date()
        busy = true
        let key = selection, registry = registry, known = tunnels.known, ownList = registryFromStacks, started = Set(stacks.runner.running.map(\.key))
        // The digest feeds Overview, Projects, Servers, Agents and the menu panel, and refreshes every other tick.
        tickCount += 1
        stacks.reloadIfChanged() // one stat of stacks.json; reads it only when someone else saved
        stacks.syncWatchers()
        // Widgets show servers, agents and alerts whatever screen is open, and with the window hidden.
        let widgets = WidgetFeed.installed && -digestRead.timeIntervalSinceNow > 25
        let wantDigest = full || menuOpen || widgets || peek != nil && tickCount % 2 == 0 || (Self.readsDigest.contains(section) && (tickCount % 2 == 0 || tickCount < 4))
        queue.async { [sampler, watchers, history] in
            let snap = sampler.sample()
            let detail = key.flatMap { sampler.detail($0) }
            let extra = watchers.update(snap.procs, history: history)
            let digest = wantDigest ? Digest(snap.procs, registry: registry, ownList: ownList, extra: extra.insights, sessions: extra.sessions, tunnels: known, started: started) : nil
            DispatchQueue.main.async { MainActor.assumeIsolated { self.extras.apply(extra); self.apply(snap, key, detail, digest) } }
        }
    }

    private func apply(_ s: Snapshot, _ key: ProcKey?, _ d: Detail?, _ digest: Digest?) {
        busy = false
        if let digest { digestRead = Date(); if digest.signature != digests.digest.signature { digests.digest = digest } }
        loadRegistry()
        live.snapshot = s
        record(s.system)
        updates.send(s)
        if key == selection { setDetail(s, d) }
        followPeek()
        WidgetFeed.update(s, digest: digests.digest, read: digestRead != .distantPast, model: self)
        sideTasks(s, digest)
        if fullWanted { fullWanted = false; if digest == nil { tick(full: true) } }
    }

    private func record(_ s: SystemStats) {
        live.cpu.append(Float(s.cpu)); live.memory.append(Float(s.memoryUsed) / Float(max(1, s.memoryTotal)) * 100)
        live.down.append(Float(s.down)); live.up.append(Float(s.up))
        let procs = live.snapshot?.procs ?? []
        live.readRate = procs.reduce(0) { $0 + ($1.diskRead ?? 0) }; live.writeRate = procs.reduce(0) { $0 + ($1.diskWrite ?? 0) }
        live.diskRead.append(Float(live.readRate)); live.diskWrite.append(Float(live.writeRate))
        if live.cpu.count > 90 { live.cpu.removeFirst(); live.memory.removeFirst(); live.down.removeFirst(); live.up.removeFirst() }
        if live.diskRead.count > 90 { live.diskRead.removeFirst(); live.diskWrite.removeFirst() }
        live.stats = s
        menuBar.update(s)
    }

    private func sideTasks(_ s: Snapshot, _ digest: Digest?) {
        tunnels.refresh(s.procs)
        stacks.remember(s.procs)
        stacks.scanLogs()
        migrations.check(s.procs)
        migrations.checkBranches(Set(stacks.stacks.map(\.root) + s.procs.compactMap(\.projectRoot)), procs: s.procs)
        let projects = ProjectUsage.all(s.procs)
        if let history, Module.history.isOn {
            // A project with only a terminal open in its folder isn't being worked on.
            var v = Dictionary(projects.filter { !$0.procs.allSatisfy(Stop.isIdle) }.map { ($0.root, ($0.cpu, Double($0.memory))) }, uniquingKeysWith: { a, _ in a })
            v[History.system] = (s.system.cpu, Double(s.system.memoryUsed))
            // Busy apps outside projects (a quarter of a core or more), so a slow build can say what else ran.
            var apps: [String: (Double, Double)] = [:]
            for p in s.procs where p.projectRoot == nil { if let c = p.cpu { let k = History.app(p.label); apps[k] = ((apps[k]?.0 ?? 0) + c, (apps[k]?.1 ?? 0) + Double(p.memory ?? 0)) } }
            for (k, a) in apps where a.0 >= 25 { v[k] = a }
            // The first sample has no CPU figures yet.
            if s.system.cpu > 0 { queue.async { history.add(v) } }
        }
        if let digest {
            events.update(digest.servers)
            Notifier.post(digest.insights)
        } else if !active { // hidden: still notice changes and problems
            let d = Digest(s.procs, registry: registry, ownList: registryFromStacks, extra: [], tunnels: tunnels.known, started: Set(stacks.runner.running.map(\.key)))
            events.update(d.servers); Notifier.post(d.insights)
        }
        guard active else { return }
        if Module.git.isOn, [.overview, .projects, .agents].contains(section) {
            // Projects also shows stacks that aren't running, with their branches.
            git.refresh(projects.map(\.root) + (section == .projects && Module.stacks.isOn ? stacks.stacks.map(\.root) : []))
        }
        if Module.domains.isOn, [.overview, .ports, .projects].contains(section) || domainTarget != nil, tickCount % 5 == 0 || !localDomains.loaded { localDomains.refresh() }
        if [.overview, .ports, .domains].contains(section) || domainTarget != nil { domains.refresh(s.procs, containers: Module.docker.isOn ? docker.containers : []) }
        guard Module.docker.isOn else { return }
        if section == .ports { docker.refresh(every: 4) } else if [.overview, .domains, .projects].contains(section) || menuOpen { docker.refresh(every: section == .overview || menuOpen ? 30 : 15) }
    }

    let migrations = MigrationGuard()
    func shutdown() { if let p = live.snapshot?.procs { stacks.remember(p, now: true) }; shares.stopAll(); history?.flush(); queue.sync { watchers.save() } }

    // MARK: Logs and diagnosis

    func showLogs(_ title: String, proc: Proc? = nil, root: String? = nil, folder: String? = nil, extra: [LogSource] = [], merged: Bool = false) {
        let started = stacks.runner.running
        let project = root ?? proc?.projectRoot
        let folders = stacks.stacks.first { $0.root == project }?.parts.compactMap(\.folder).filter { !$0.isEmpty } ?? []
        Task.detached {
            var found = extra + LogFinder.sources(for: proc, root: root, folder: folder, started: started)
            // A project's own logs: what is running now, then earlier runs of parts that aren't, then its log files.
            if merged {
                let live = Set(found.filter { $0.name.hasPrefix("Output of ") }.map { LogViewer.short($0.name) })
                found.removeAll { $0.name.hasPrefix("Last run of ") && live.contains(LogViewer.short($0.name)) }
            }
            let list = found
            await MainActor.run { self.logs = LogRequest(title: title, sources: list, root: project, folders: folders, merged: merged) }
        }
    }
    /// Every part of a project in one place: output of each part, and its log files, merged.
    func showProjectLogs(_ root: String) {
        showLogs("\((root as NSString).lastPathComponent) · Logs", root: root, merged: true)
    }

    /// Samples once a second for `seconds`, then explains what it saw. Normal refreshes pause meanwhile.
    func diagnose(seconds: Int = 10, progress: @escaping @MainActor (Double) -> Void) async -> [Finding] {
        while busy { try? await Task.sleep(for: .milliseconds(100)) }
        busy = true; diagnosing = true; Demo.busy = Demo.on
        defer { busy = false; diagnosing = false; Demo.busy = false }
        var c = Diagnose.Capture()
        c.thermal = ProcessInfo.processInfo.thermalState
        for i in 0...seconds {
            let s = await withCheckedContinuation { k in queue.async { [sampler] in k.resume(returning: sampler.sample()) } }
            if i == 0 { c.swapStart = s.system.swapUsed }
            c.samples.append(s)
            progress(Double(i) / Double(seconds))
            if i < seconds { try? await Task.sleep(for: .seconds(1)) }
        }
        if ProcessInfo.processInfo.thermalState.rawValue > c.thermal.rawValue { c.thermal = ProcessInfo.processInfo.thermalState }
        return Diagnose.run(c)
    }

    func procs(in root: String) -> [Proc] { (live.snapshot?.procs ?? []).filter { $0.projectRoot == root } }

    private func setDetail(_ s: Snapshot, _ d: Detail?) {
        guard let k = selection else { return }
        let byPid = Dictionary(s.procs.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        guard let p = byPid[k.pid], p.key == k else { details.proc = nil; details.detail = nil; return }
        details.proc = p; details.detail = d
        var chain: [Proc] = [], seen: Set<Int32> = [p.pid], cur = p
        while let up = byPid[cur.ppid], seen.insert(up.pid).inserted { chain.append(up); cur = up }
        details.ancestors = chain
    }

    func select(_ key: ProcKey?) {
        guard key != selection else { return }
        selection = key
        details.detail = nil
        guard let key, let s = live.snapshot else { details.proc = nil; return }
        setDetail(s, nil)
        queue.async { [sampler] in
            let d = sampler.detail(key)
            DispatchQueue.main.async { MainActor.assumeIsolated { if key == self.selection { self.details.detail = d } } }
        }
    }

    func show(_ s: Section, query q: String = "") {
        section = s // first: changing the screen clears the last link's filter
        query = q; linkQuery = q.isEmpty ? nil : q
    }
    /// Servers on its Map tab: the full request map.
    func showMap() { UserDefaults.standard.set("Map", forKey: "serversTab"); show(.ports) }

    // MARK: Stopping

    func stopTree(_ p: Proc, force: Bool = false) {
        let t = ProcTree.subtree(of: p.key, in: live.snapshot?.procs ?? [])
        stop(t.isEmpty ? [p] : t, what: p.label, force: force)
    }

    /// Stops what serves a port: the owning container for Docker ports, otherwise the process and its children.
    func stopServer(_ s: Server) {
        guard DevServer.isContainerHost(s.proc) else {
            guard !s.workers.isEmpty else { return stopTree(s.proc) }
            var seen: Set<ProcKey> = [] // its workers too, also those another process started
            let all = s.procs.flatMap { p in [p] + ProcTree.subtree(of: p.key, in: live.snapshot?.procs ?? []) }.filter { seen.insert($0.key).inserted }
            return stop(all, what: s.proc.label, force: false)
        }
        guard let c = docker.container(s) else { return message("Nothing was stopped", "Port \(s.port) belongs to Docker, but its container isn't known yet. Open the Docker screen and try there.") }
        confirm(.stop, c)
    }
    func confirm(_ a: DockerClient.Action, _ c: Container) {
        let n = NSAlert(); n.messageText = "\(a.rawValue.capitalized) \(c.name)?"
        n.informativeText = "Anything using this container will lose its connection."
        n.addButton(withTitle: a.rawValue.capitalized); n.addButton(withTitle: "Cancel")
        if ask(n) { docker.perform(a, c) }
    }

    func stopProject(_ u: ProjectUsage) {
        let t = u.procs.filter { !Stop.isInteractive($0) }
        stop(t, what: u.name, force: false, note: "Shells, editors, apps and coding agents in this project are left running.")
    }

    func stop(_ procs: [Proc], what: String, force: Bool, note: String = "") {
        if Demo.on { return message("Demo mode", "Nothing is stopped in demo mode. These processes are sample data.") }
        if procs.contains(where: DevServer.isContainerHost) {
            return message("Docker was left running", "Stopping this process would stop every container. Use the Docker screen for one container, or quit Docker from its own menu.")
        }
        let targets = procs.filter { $0.pid > 1 && $0.pid != getpid() && !$0.zombie }
        guard !targets.isEmpty else { return message("Nothing to stop", "No processes here can be stopped.") }
        let list = targets.prefix(8).map { "• \($0.label) (\($0.pid))" }.joined(separator: "\n")
            + (targets.count > 8 ? "\n…and \(targets.count - 8) more" : "")
        let a = NSAlert()
        a.alertStyle = force ? .critical : .warning
        a.messageText = force ? "Force stop \(what)?" : "Stop \(what)?"
        a.informativeText = [list, note, force ? "Unsaved work in these processes will be lost." : ""].filter { !$0.isEmpty }.joined(separator: "\n\n")
        a.addButton(withTitle: force ? "Force Stop" : targets.count == 1 ? "Stop" : "Stop \(targets.count) Processes").hasDestructiveAction = true
        a.addButton(withTitle: "Cancel")
        guard ask(a) else { return }

        var denied = 0, sent: [Proc] = []
        for p in targets {
            switch Stop.signal(p.key, force: force) {
            case .sent: sent.append(p)
            case .failed, .refused: denied += 1
            case .gone: break
            }
        }
        if denied > 0 { message("Some processes were not stopped", "\(denied) belong to the system or another user.") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.reorder = true; self?.tick(full: true) }
        guard !force, !sent.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            let left = sent.filter { Stop.alive($0.key) }
            if !left.isEmpty { self?.stop(left, what: "\(what) (still running)", force: true) }
        }
    }

    private func message(_ t: String, _ i: String) { let a = NSAlert(); a.messageText = t; a.informativeText = i; tell(a) }
}

enum Format {
    static func cpu(_ v: Double?) -> String { v.map { String(format: "%.1f%%", $0) } ?? "—" }
    static func memory(_ v: UInt64?) -> String {
        guard let v else { return "—" }
        let mb = Double(v) / 1_048_576
        return mb >= 1024 ? String(format: "%.2f GB", mb / 1024) : mb >= 10 ? String(format: "%.0f MB", mb) : String(format: "%.1f MB", mb)
    }
    static func bytes(_ v: UInt64) -> String {
        let g = Double(v) / 1e9
        return g >= 1000 ? String(format: "%.2f TB", g / 1000) : g >= 1 ? String(format: "%.0f GB", g) : String(format: "%.0f MB", g * 1000)
    }
    static func traffic(_ v: UInt64) -> String {
        v >= 1_000_000_000 ? String(format: "%.2f GB", Double(v) / 1e9) : v >= 1_000_000 ? String(format: "%.1f MB", Double(v) / 1e6) : "\(v / 1000) KB"
    }
    static func rate(_ v: Double) -> String {
        v >= 1e6 ? String(format: "%.1f MB/s", v / 1e6) : v >= 1000 ? String(format: "%.0f KB/s", v / 1000) : "0 KB/s"
    }
    static func uptime(_ key: ProcKey) -> String {
        let s = max(0, Int(Date().timeIntervalSince1970) - Int(key.start / 1_000_000))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m" }
        if s < 86400 { return "\(s / 3600)h \(s % 3600 / 60)m" }
        return "\(s / 86400)d \(s % 86400 / 3600)h"
    }
    private static var users: [UInt32: String] = [:]
    static func user(_ u: UInt32) -> String {
        if let n = users[u] { return n }
        if Demo.on { return "demo" }
        let n = getpwuid(u).map { String(cString: $0.pointee.pw_name) } ?? String(u)
        users[u] = n
        return n
    }
    static func copy(_ s: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }
}

/// Coloured runtime badges, real icons for apps, a plain glyph for everything else. All cached.
@MainActor enum Icons {
    private static var cache: [String: NSImage] = [:]
    private static let runtimes: [(String, String, NSColor)] = [
        ("node", "JS", .systemGreen), ("next", "N", .labelColor), ("bun", "B", .systemBrown), ("deno", "D", .systemTeal),
        ("php", "P", .systemIndigo), ("python", "Py", .systemBlue), ("ruby", "Rb", .systemRed), ("java", "J", .systemOrange),
        ("postgres", "PG", .systemBlue), ("mysqld", "My", .systemOrange), ("redis", "R", .systemRed), ("docker", "Do", .systemCyan),
        ("com.docker", "Do", .systemCyan), ("cargo", "Rs", .systemOrange), ("go", "Go", .systemCyan), ("claude", "C", .systemOrange),
    ]
    /// The process's icon at `side` points (18 in lists; larger on server cards), drawn at that size so it stays sharp.
    /// The framework's or service's logo first (Frameworks), then a lettered badge, an app's own icon, or a symbol.
    /// Pass the container for a Docker-published port, so the image decides ("caddy" shows Caddy, not Docker).
    /// - Parameter framework: false for the program itself (a coding agent), not what its project is built with.
    static func icon(_ p: Proc, side: CGFloat = 18, container: Container? = nil, framework: Bool = true) -> NSImage {
        let n = p.name.lowercased()
        if framework, let f = Frameworks.of(p, container: container) {
            if let slug = f.logo, let tile = logoTile(slug, side: side) { return tile }
            // MySQL's mark is too fine at this size: a database symbol in its blue instead.
            if f.name == "MySQL" { return symbolTile("cylinder.split.1x2", side: side, color: NSColor(srgbRed: 0x44 / 255, green: 0x79 / 255, blue: 0xA1 / 255, alpha: 1)) }
        }
        // A container whose image has no logo of its own (Mailpit, your own images) keeps the Docker whale.
        if container != nil, let whale = logoTile("docker", side: side) { return whale }
        for k in [n, p.label.lowercased()] {
            if let r = runtimes.first(where: { k == $0.0 || (k.hasPrefix($0.0) && (k.dropFirst($0.0.count).first.map { !$0.isLetter } ?? true)) }) {
                return badge(r.1, r.2, side: side)
            }
        }
        if let i = p.path.range(of: ".app/") {
            let app = String(p.path[..<i.lowerBound]) + ".app"
            let key = side == 18 ? app : "\(app)@\(Int(side))"
            if let c = cache[key] { return c }
            guard FileManager.default.fileExists(atPath: app) else { return symbolTile("gearshape", side: side) } // a blank page icon otherwise
            // Keep one small bitmap rather than every resolution of the original icon.
            let full = NSWorkspace.shared.icon(forFile: app), size = NSSize(width: side, height: side), px = Int(side * 2)
            let img = NSImage(size: size)
            if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                          isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
                rep.size = size
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                full.draw(in: NSRect(origin: .zero, size: size))
                NSGraphicsContext.restoreGraphicsState()
                img.addRepresentation(rep)
            }
            cache[key] = img
            return img
        }
        return symbolTile(["zsh", "bash", "fish", "sh", "login", "tmux"].contains(n) ? "terminal" : "gearshape", side: side)
    }
    /// A colour as it looks in light and in dark, for a cache's key. Not the object: a colour made again is another
    /// object, and a cache keyed by it would grow by one more picture each time.
    static func inks(_ c: NSColor) -> String {
        [NSAppearance.Name.aqua, .darkAqua].map { look in
            var s = ""
            NSAppearance(named: look)?.performAsCurrentDrawingAppearance {
                if let x = c.usingColorSpace(.sRGB) { s = String(format: "%.3f,%.3f,%.3f,%.3f", x.redComponent, x.greenComponent, x.blueComponent, x.alphaComponent) }
            }
            return s
        }.joined(separator: "/")
    }
    /// A system symbol in the same tile as the logos, for processes with no logo or badge of their own.
    static func symbolTile(_ name: String, side: CGFloat, color: NSColor? = nil) -> NSImage {
        let key = "symtile\(name)@\(Int(side))\(color.map(inks) ?? "")"
        if let i = cache[key] { return i }
        let k = side / 18
        let i = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let ink = color.map { dark ? $0.blended(withFraction: 0.45, of: .white) ?? $0 : $0 } ?? .secondaryLabelColor
            (color == nil ? NSColor.labelColor.withAlphaComponent(0.12) : ink.withAlphaComponent(0.18)).setFill()
            NSBezierPath(roundedRect: r, xRadius: 5 * k, yRadius: 5 * k).fill()
            let config = NSImage.SymbolConfiguration(pointSize: side * 0.5, weight: .medium).applying(.init(paletteColors: [ink]))
            if let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                let z = sym.size
                sym.draw(in: NSRect(x: (r.width - z.width) / 2, y: (r.height - z.height) / 2, width: z.width, height: z.height))
            }
            return true
        }
        cache[key] = i
        return i
    }
    static func symbol(_ name: String) -> NSImage {
        if let c = cache[name] { return c }
        let i = NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage()
        cache[name] = i
        return i
    }
    /// A logo in the same rounded tile as the lettered badges: a soft tint of the brand colour behind the logo,
    /// which is drawn at one size in every tile. Colours too dark or light for the appearance are adjusted.
    static func logoTile(_ slug: String, side: CGFloat, dark look: Bool? = nil) -> NSImage? {
        guard let l = Logos.all[slug] else { return nil }
        // The app's appearance, not the drawing context's: SwiftUI can draw the image with a different one, which left
        // black marks white (and invisible) on a white card in light mode.
        // Asked while drawing, so a logo made before the appearance changed is right after it.
        let key = "logo\(slug)@\(Int(side))\(look.map { $0 ? "d" : "l" } ?? "")"
        if let i = cache[key] { return i }
        let brand = NSColor(srgbRed: CGFloat((l.hex >> 16) & 255) / 255, green: CGFloat((l.hex >> 8) & 255) / 255, blue: CGFloat(l.hex & 255) / 255, alpha: 1)
        let k = side / 18
        let i = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
            let dark = look ?? (NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            let lum = 0.2126 * brand.redComponent + 0.7152 * brand.greenComponent + 0.0722 * brand.blueComponent
            let neutral = lum < 0.06 // black marks (Next.js, Bun, Ollama…) take the text colour
            let ink: NSColor = neutral ? (dark ? .white : .black)
                : dark && lum < 0.5 ? brand.blended(withFraction: lum < 0.3 ? 0.55 : 0.45, of: .white) ?? brand
                : !dark && lum > 0.7 ? brand.blended(withFraction: 0.35, of: .black) ?? brand : brand
            (neutral ? (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.10) : ink.withAlphaComponent(0.18)).setFill()
            NSBezierPath(roundedRect: r, xRadius: 5 * k, yRadius: 5 * k).fill()
            svg(l.path, ink)?.draw(in: r.insetBy(dx: r.width * 0.2, dy: r.height * 0.2))
            return true
        }
        i.cacheMode = .never
        cache[key] = i
        return i
    }
    private static func svg(_ path: String, _ color: NSColor) -> NSImage? {
        let c = color.usingColorSpace(.sRGB) ?? color
        let hex = String(format: "%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
        let key = "svg\(hex)\(path.hashValue)"
        if let i = cache[key] { return i }
        let doc = "<svg viewBox=\"0 0 24 24\" xmlns=\"http://www.w3.org/2000/svg\"><path fill=\"#\(hex)\" d=\"\(path)\"/></svg>"
        let i = NSImage(data: Data(doc.utf8))
        cache[key] = i
        return i
    }

    private static func badge(_ t: String, _ c: NSColor, side: CGFloat = 18) -> NSImage {
        let key = "badge\(t)@\(Int(side))"
        if let i = cache[key] { return i }
        let k = side / 18 // everything scales from the 18-point original
        let i = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
            c.withAlphaComponent(0.18).setFill()
            NSBezierPath(roundedRect: r, xRadius: 5 * k, yRadius: 5 * k).fill()
            let s = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: (t.count > 1 ? 9 : 11) * k, weight: .bold), .foregroundColor: c])
            let z = s.size()
            s.draw(at: NSPoint(x: (r.width - z.width) / 2, y: (r.height - z.height) / 2))
            return true
        }
        cache[key] = i
        return i
    }
}

/// What to call a project folder in a list. An app inside a bigger project (shop/api, members/portal) is
/// named with the project it belongs to, "drm › api", so two folders called api or web can be told apart: by its
/// place in the projects folder, or failing that by the git repository around it.
enum ProjectName {
    nonisolated(unsafe) private static var cache: [String: String] = [:]
    private static let lock = NSLock()
    /// The usual projects folders; the registry's, when there is one, is set at launch.
    nonisolated(unsafe) static var folders: [String] = ["dev", "Developer", "Projects", "projects", "code", "Code", "src", "Sites", "workspace", "repos", "GitHub"]
        .map { NSHomeDirectory() + "/" + $0 }
    static func short(_ path: String) -> String {
        if let c = lock.withLock({ cache[path] }) { return c }
        let fm = FileManager.default, name = (path as NSString).lastPathComponent
        var result = name
        if let base = folders.first(where: { path.hasPrefix($0 + "/") }) {
            let parts = path.dropFirst(base.count + 1).split(separator: "/")
            if parts.count > 1 { result = parts[0] + " › " + name }
        } else if !fm.fileExists(atPath: path + "/.git") {
            var dir = (path as NSString).deletingLastPathComponent
            for _ in 0..<3 where dir.count > 1 {
                if fm.fileExists(atPath: dir + "/.git") { result = (dir as NSString).lastPathComponent + " › " + name; break }
                dir = (dir as NSString).deletingLastPathComponent
            }
        }
        lock.withLock { cache[path] = result }
        return result
    }
}
