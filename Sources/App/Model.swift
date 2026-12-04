import AppKit
import Combine
import Engine
import SwiftUI

enum Section: String, CaseIterable, Identifiable {
    case overview = "Overview", stacks = "Stacks", ports = "Ports", projects = "Projects", services = "Services", databases = "Databases", brew = "Homebrew", sites = "Sites",
         agents = "Agents", docker = "Docker", network = "Network", history = "History", storage = "Storage", processes = "Processes", tree = "Process Tree"
    static let order: [Section] = [.overview, .stacks, .ports, .projects, .services, .databases, .brew, .sites, .agents, .docker, .network, .history, .storage]
    /// Sidebar items for the modules that are on.
    static var develop: [Section] { order.filter(\.shown) }
    /// The module that adds this screen; nil for screens that are always there.
    var module: Module? { Module.allCases.first { $0.sections.contains(self) } }
    var shown: Bool { module?.isOn ?? true }
    var isTable: Bool { [.ports, .projects, .processes, .tree].contains(self) }
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .stacks: "play.rectangle.on.rectangle"
        case .services: "checklist"
        case .databases: "cylinder.split.1x2"
        case .brew: "mug"
        case .sites: "globe"
        case .network: "arrow.up.arrow.down"
        case .ports: "network"
        case .projects: "folder"
        case .agents: "sparkles"
        case .docker: "shippingbox"
        case .history: "chart.xyaxis.line"
        case .storage: "externaldrive"
        case .processes: "list.bullet"
        case .tree: "list.bullet.indent"
        }
    }
}

struct Server: Identifiable {
    let proc: Proc, port: UInt16, addresses: [String]
    var id: String { "\(proc.pid):\(proc.key.start):\(port)" }
    var stats: String { "\(Int((proc.cpu ?? 0).rounded()))% · \(Format.memory(proc.memory)) · \(Format.uptime(proc.key))" }
    /// Reachable from other machines on the network, not only this Mac.
    var exposed: Bool { addresses.contains { !$0.hasPrefix("127.") && $0 != "::1" } }
    var url: URL? {
        let local = addresses.contains { $0 == "*" || $0.hasPrefix("127.") || $0 == "::1" }
        let a = addresses.first ?? "localhost"
        return URL(string: "http://\(local ? "localhost" : a.contains(":") ? "[\(a)]" : a):\(port)")
    }
    static func all(_ procs: [Proc]) -> [Server] {
        procs.flatMap { p in
            Dictionary(grouping: p.listeners, by: \.port).map { Server(proc: p, port: $0.key, addresses: $0.value.map(\.address)) }
        }.sorted { ($0.port, $0.proc.pid) < ($1.port, $1.proc.pid) }
    }
}

struct ProjectUsage: Identifiable {
    let root: String, procs: [Proc]
    var id: String { root }
    var name: String { (root as NSString).lastPathComponent }
    var cpu: Double { procs.reduce(0) { $0 + ($1.cpu ?? 0) } }
    var memory: UInt64 { procs.reduce(0) { $0 + ($1.memory ?? 0) } }
    static func all(_ procs: [Proc]) -> [ProjectUsage] {
        Dictionary(grouping: procs.filter { $0.projectRoot != nil }, by: { $0.projectRoot! }).map { .init(root: $0.key, procs: $0.value) }
    }
}

/// What Overview and the menu panel show below the graphs. Built off the main thread.
struct Digest {
    var servers: [Server] = [], projects: [ProjectUsage] = [], insights: [Insight] = [], busiest: [Proc] = [], agents: [AgentSession] = []
    var tunnels: [Tunnel] = []
    var processCount = 0
    /// Exactly the visible text, so an unchanged digest is never republished.
    let signature: [String]
    init(_ procs: [Proc] = [], registry: PortRegistry? = nil, extra: [Insight] = [], sessions: [AgentSession]? = nil, tunnels known: [ProcKey: [Tunnel]] = [:]) {
        tunnels = Tunnels.find(procs, known: known)
        servers = Server.all(procs).filter { DevServer.matches($0.proc) }
            .sorted { ($0.proc.projectRoot == nil ? 1 : 0, $0.port) < ($1.proc.projectRoot == nil ? 1 : 0, $1.port) }
        projects = ProjectUsage.all(procs).sorted { $0.memory > $1.memory }
        insights = Insights.find(procs, registry: registry, tunnels: tunnels) + extra
        busiest = Array(procs.filter { ($0.cpu ?? 0) >= 0.5 }.sorted { ($0.cpu ?? 0) > ($1.cpu ?? 0) }.prefix(5))
        agents = sessions ?? AgentSession.all(procs)
        processCount = procs.count
        signature = servers.map { $0.id + $0.stats + $0.addresses.joined() } + projects.map { "\($0.root)\($0.procs.count)\(Format.cpu($0.cpu))\(Format.memory($0.memory))" }
            + insights.map { $0.id + $0.text } + agents.map { "\($0.proc.pid)\(Format.cpu($0.cpu))\(Format.memory($0.memory))\($0.children.count)" }
            + busiest.map { "\($0.pid)\(Format.cpu($0.cpu))" } + tunnels.map(\.id)
    }
}

@MainActor final class DigestStore: ObservableObject { @Published var digest = Digest() }

/// Changes every tick. Kept apart from `Model` so only the views that show live numbers redraw.
@MainActor final class Live: ObservableObject {
    var snapshot: Snapshot?
    @Published var stats = SystemStats()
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
    var enabled: Bool { UserDefaults.standard.object(forKey: "menuBar") as? Bool ?? true }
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
    @Published var section: Section = UserDefaults.standard.string(forKey: "section").flatMap(Section.init) ?? .overview { didSet { if [.overview, .agents].contains(section) { tick(full: true) }; if section == .docker { docker.refresh(every: 0, force: true) } } }
    @Published var query = ""
    @Published var paused = false
    @Published var inspector = true
    let menuBar = MenuBar()
    let digests = DigestStore()
    let git = GitStore(), docker = DockerStore(), storage = StorageStore(), events = EventStore()
    let tunnels = TunnelStore()
    let domains = DomainStore()
    /// The port whose domains sheet is open.
    @Published var domainTarget: Server?
    let stacks = StackStore(), extras = ExtrasStore(), checks = CheckStore(), net = NetStore()
    let watchers = Watchers()
    let modules = ModuleStore()
    private var moduleWatch: AnyCancellable?
    @Published var logs: LogRequest?
    @Published var diagnosing = false
    @Published var diagnoseSheet = false
    /// Text the command palette types in when it opens (demo tour only).
    var paletteSeed: String?
    let history = History(path: ProcessInfo.processInfo.environment["DEVTOP_HISTORY"] ?? Paths.support + "/history.sqlite")
    weak var table: TableController?
    @Published var palette = false
    @Published private(set) var projectRoot: String?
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
    private var active: Bool { visible || menuOpen }

    init() {
        loadRegistry()
        checks.model = self; checks.schedule()
        if Demo.on { storage.scan(nil); storage.findCleanup(projects: nil, docker: nil) }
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
        schedule()
        if v { tick(full: true) }
    }

    func setMenuOpen(_ v: Bool) {
        menuOpen = v
        schedule()
        if v { tick(full: true) }
    }

    /// Chosen in Settings, else the first PORTS.md found in the usual places (see docs/port-registry.md).
    static var registryPath: String { if Demo.on { return Demo.ports }; return UserDefaults.standard.string(forKey: "portsRegistry").flatMap { $0.isEmpty ? nil : $0 } ?? Paths.defaultRegistry ?? Paths.registryCandidates[0] }
    private var registryLoaded = ""
    /// Clears what switched-off modules had loaded, and leaves a screen that was just hidden.
    private func modulesChanged() {
        objectWillChange.send()
        if !section.shown { section = .overview }
        if !Module.docker.isOn { docker.containers = []; docker.available = nil }
        if !Module.git.isOn { git.info = [:] }
        if !Module.agents.isOn { extras.leftovers = []; extras.records = [] }
        if !Module.registry.isOn { registry = nil }
        registryLoaded = ""; loadRegistry()
        checks.schedule()
        tick(full: true)
    }

    private func loadRegistry() {
        guard Module.registry.isOn else { registry = nil; registryLoaded = ""; return }
        let date = (try? FileManager.default.attributesOfItem(atPath: Self.registryPath))?[.modificationDate] as? Date
        guard date != registryDate || registryLoaded != Self.registryPath else { return }
        registryDate = date; registryLoaded = Self.registryPath
        registry = (try? String(contentsOfFile: Self.registryPath, encoding: .utf8)).map { PortRegistry(markdown: $0) }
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
        guard !paused, !busy else { return }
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
        let key = selection, registry = registry, known = tunnels.known
        // The digest feeds Overview and the menu panel only, and refreshes every other tick.
        tickCount += 1
        let wantDigest = full || menuOpen || ([.overview, .agents, .services].contains(section) && (tickCount % 2 == 0 || tickCount < 4))
        queue.async { [sampler, watchers, history] in
            let snap = sampler.sample()
            let detail = key.flatMap { sampler.detail($0) }
            let extra = watchers.update(snap.procs, history: history)
            let digest = wantDigest ? Digest(snap.procs, registry: registry, extra: extra.insights, sessions: extra.sessions, tunnels: known) : nil
            DispatchQueue.main.async { MainActor.assumeIsolated { self.extras.apply(extra); self.apply(snap, key, detail, digest) } }
        }
    }

    private func apply(_ s: Snapshot, _ key: ProcKey?, _ d: Detail?, _ digest: Digest?) {
        busy = false
        if let digest, digest.signature != digests.digest.signature { digests.digest = digest }
        loadRegistry()
        live.snapshot = s
        record(s.system)
        updates.send(s)
        if key == selection { setDetail(s, d) }
        sideTasks(s, digest)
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
        let projects = ProjectUsage.all(s.procs)
        if let history, Module.history.isOn {
            var v = Dictionary(projects.map { ($0.root, ($0.cpu, Double($0.memory))) }, uniquingKeysWith: { a, _ in a })
            v[History.system] = (s.system.cpu, Double(s.system.memoryUsed))
            // The first sample has no CPU figures yet.
            if s.system.cpu > 0 { queue.async { history.add(v) } }
        }
        if let digest {
            events.update(digest.servers)
            Notifier.post(digest.insights)
        } else if !active { // hidden: still notice changes and problems
            let d = Digest(s.procs, registry: registry, extra: [], tunnels: tunnels.known)
            events.update(d.servers); Notifier.post(d.insights)
        }
        guard active else { return }
        if Module.git.isOn, [.overview, .projects, .agents, .stacks].contains(section) || projectRoot != nil { git.refresh(projects.map(\.root)) }
        if [.overview, .ports].contains(section) || domainTarget != nil { domains.refresh(s.procs, containers: Module.docker.isOn ? docker.containers : []) }
        guard Module.docker.isOn else { return }
        if section == .docker { docker.refresh(every: 4) } else if [.overview, .ports].contains(section) || menuOpen { docker.refresh(every: 30) }
    }

    func shutdown() { history?.flush(); queue.sync { watchers.save() } }

    // MARK: Logs and diagnosis

    func showLogs(_ title: String, proc: Proc? = nil, root: String? = nil, extra: [LogSource] = []) {
        let started = stacks.runner.running
        Task.detached {
            let found = extra + LogFinder.sources(for: proc, root: root, started: started)
            await MainActor.run { self.logs = LogRequest(title: title, sources: found) }
        }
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

    func selectProject(_ root: String?) { if projectRoot != root { projectRoot = root } }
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

    func show(_ s: Section, query q: String = "") { query = q; section = s }

    /// Shows one process in the process list with the inspector open.
    func inspect(_ key: ProcKey) { show(.processes, query: "pid:\(key.pid)"); inspector = true; select(key) }

    // MARK: Stopping

    func stopTree(_ p: Proc, force: Bool = false) {
        let t = ProcTree.subtree(of: p.key, in: live.snapshot?.procs ?? [])
        stop(t.isEmpty ? [p] : t, what: p.label, force: force)
    }

    /// Stops what serves a port: the owning container for Docker ports, otherwise the process and its children.
    func stopServer(_ s: Server) {
        guard DevServer.isContainerHost(s.proc) else { return stopTree(s.proc) }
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
    static func icon(_ p: Proc) -> NSImage {
        let n = p.name.lowercased()
        for k in [n, p.label.lowercased()] {
            if let r = runtimes.first(where: { k == $0.0 || (k.hasPrefix($0.0) && (k.dropFirst($0.0.count).first.map { !$0.isLetter } ?? true)) }) {
                return badge(r.1, r.2)
            }
        }
        if let i = p.path.range(of: ".app/") {
            let app = String(p.path[..<i.lowerBound]) + ".app"
            if let c = cache[app] { return c }
            guard FileManager.default.fileExists(atPath: app) else { return symbol("gearshape") } // a blank page icon otherwise
            // Keep one small bitmap rather than every resolution of the original icon.
            let full = NSWorkspace.shared.icon(forFile: app), size = NSSize(width: 18, height: 18)
            let img = NSImage(size: size)
            if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 36, pixelsHigh: 36, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                          isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
                rep.size = size
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                full.draw(in: NSRect(origin: .zero, size: size))
                NSGraphicsContext.restoreGraphicsState()
                img.addRepresentation(rep)
            }
            cache[app] = img
            return img
        }
        return symbol(["zsh", "bash", "fish", "sh", "login", "tmux"].contains(n) ? "terminal" : "gearshape")
    }
    static func symbol(_ name: String) -> NSImage {
        if let c = cache[name] { return c }
        let i = NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage()
        cache[name] = i
        return i
    }
    private static func badge(_ t: String, _ c: NSColor) -> NSImage {
        if let i = cache["badge" + t] { return i }
        let i = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            c.withAlphaComponent(0.18).setFill()
            NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
            let s = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: t.count > 1 ? 9 : 11, weight: .bold), .foregroundColor: c])
            let z = s.size()
            s.draw(at: NSPoint(x: (r.width - z.width) / 2, y: (r.height - z.height) / 2))
            return true
        }
        cache["badge" + t] = i
        return i
    }
}
