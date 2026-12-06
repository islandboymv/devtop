import AppKit
import Carbon.HIToolbox
import Engine
import SwiftUI

let supportFolder = Paths.support

/// Trackers fed by every full sample, on the sampler's queue.
final class Watchers: @unchecked Sendable {
    let agents = AgentTracker(file: ProcessInfo.processInfo.environment["DEVTOP_HISTORY"] == nil ? supportFolder + "/agents.json" : nil)
    let trends = Trends(), builds = BuildTracker()
    private var lastSave = Date()
    private var sentRecords = false
    struct Result { var leftovers: [Leftover] = []; var insights: [Insight] = []; var records: [AgentRecord]?; var finished: [BuildRun] = []; var sessions: [AgentSession] = [] }

    func update(_ procs: [Proc], history: History?) -> Result {
        var r = Result()
        // Each part runs only while its module is on.
        if Module.agents.isOn {
            r.sessions = AgentSession.all(procs)
            // The first time always: with every running session already on file, nothing "changes" and the saved
            // history never reached the screen.
            if agents.update(r.sessions) || !sentRecords { r.records = agents.records; sentRecords = true }
            r.leftovers = agents.leftovers(procs)
        }
        if Module.alerts.isOn { r.insights = trends.update(procs) }
        for l in r.leftovers where !l.proc.listeners.isEmpty {
            r.insights.append(Insight(kind: .leftover, title: "\(l.proc.label) was left running",
                                      text: "\(l.reason). It still holds port \(Set(l.proc.listeners.map(\.port)).sorted().map(String.init).joined(separator: ", "))\(l.idleFor().map { " and has been idle for \($0)" } ?? "").", key: l.proc.key))
        }
        if Module.history.isOn {
            r.finished = builds.update(procs)
            for b in r.finished { history?.addBuild(b) }
        }
        if Module.agents.isOn, -lastSave.timeIntervalSinceNow > 60 { lastSave = Date(); agents.save() }
        return r
    }
    func save() { agents.save() }
}

@MainActor final class ExtrasStore: ObservableObject {
    @Published var leftovers: [Leftover] = []
    @Published var records: [AgentRecord] = []
    @Published var builds = 0 // bumps when a build finishes, so History reloads
    func apply(_ r: Watchers.Result) {
        if r.leftovers != leftovers { leftovers = r.leftovers }
        if let rec = r.records { records = rec }
        if !r.finished.isEmpty { builds += r.finished.count }
    }
}

// MARK: Stacks

@MainActor final class StackStore: ObservableObject {
    @Published var stacks: [Stack]
    @Published var suggestions: [Stack] = []
    @Published var problems: [String: String] = [:] // "root|part" → why it didn't start
    let runner: StackRunner
    init() {
        // Tests keep everything next to their own history file.
        if let h = ProcessInfo.processInfo.environment["DEVTOP_HISTORY"] {
            let d = (h as NSString).deletingLastPathComponent
            StackFile.path = d + "/stacks.json"; StackRunner.logs = d + "/logs"
            runner = StackRunner(file: d + "/running.json")
        } else { runner = StackRunner() }
        stacks = StackFile.load()
    }

    func save(_ s: Stack) {
        if let i = stacks.firstIndex(where: { $0.root == s.root }) { stacks[i] = s } else { stacks.append(s) }
        stacks.sort { $0.name.lowercased() < $1.name.lowercased() }
        suggestions.removeAll { $0.root == s.root }
        StackFile.save(stacks)
    }
    func remove(_ s: Stack) { stacks.removeAll { $0.root == s.root }; StackFile.save(stacks) }

    /// Projects in the dev folder that have something to run, and no saved stack yet.
    func suggest(scope: String?, registry: PortRegistry?) {
        if Demo.on { suggestions = Demo.suggestions; return } // never scan real folders in demo mode
        guard let scope else { return }
        let saved = Set(stacks.map(\.root))
        Task.detached {
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: scope)) ?? []).filter { !$0.hasPrefix(".") }.sorted { $0.lowercased() < $1.lowercased() }
            let found = names.map { scope + "/" + $0 }.filter { !saved.contains($0) }.compactMap { root -> Stack? in
                let p = StackSuggest.parts(root: root, registry: registry)
                return p.isEmpty ? nil : Stack(root: root, parts: p)
            }
            await MainActor.run { self.suggestions = found }
        }
    }

    enum State { case stopped, ours(StackRunner.Started), elsewhere(Proc), blocked(Proc) }
    func state(_ part: StackPart, _ root: String, procs: [Proc]) -> State {
        if let s = runner.started(root, part.name) { return .ours(s) }
        guard let port = part.port, let p = procs.first(where: { $0.listeners.contains { $0.port == port } }) else { return .stopped }
        return p.projectRoot == root || (p.projectRoot.map { $0.hasPrefix(root + "/") } ?? false) ? .elsewhere(p) : .blocked(p)
    }

    func start(_ stack: Stack, parts: [StackPart]? = nil, procs: [Proc]) {
        if Demo.on { for p in parts ?? stack.parts { problems[stack.root + "|" + p.name] = "Demo mode: nothing is started." }; return }
        for part in parts ?? stack.parts {
            let k = stack.root + "|" + part.name
            if case .stopped = state(part, stack.root, procs: procs) {} else { continue }
            do {
                _ = try runner.start(part, in: stack.root) { port in
                    procs.first { $0.listeners.contains { $0.port == port } }.map { "\($0.label)\($0.project.map { " in \($0)" } ?? "")" }
                }
                problems[k] = nil
            } catch StackRunner.Failure.portTaken(let p, let o) { problems[k] = "Port \(p) is already used by \(o)." }
            catch StackRunner.Failure.missingFolder(let f) { problems[k] = "The folder \(f) doesn't exist." }
            catch { problems[k] = "It couldn't be started." }
        }
        objectWillChange.send()
    }

    /// Stops what this app started; asks before stopping a part that something else started.
    func stop(_ stack: Stack, parts: [StackPart]? = nil, model: Model) {
        var others: [Proc] = []
        for part in parts ?? stack.parts {
            switch state(part, stack.root, procs: model.live.snapshot?.procs ?? []) {
            case .ours(let s):
                runner.stop(s)
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [runner] in if Stop.alive(s.key) { runner.stop(s, force: true) } }
            case .elsewhere(let p): others.append(p)
            default: break
            }
        }
        if !others.isEmpty {
            let procs = others.flatMap { ProcTree.subtree(of: $0.key, in: model.live.snapshot?.procs ?? []) }
            model.stop(procs.isEmpty ? others : procs, what: stack.name, force: false, note: "These were started outside Devtop.")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.objectWillChange.send(); model.tick(full: true) }
    }
}

// MARK: Logs

struct LogRequest: Identifiable {
    let id = UUID()
    let title: String, sources: [LogSource]
}

// MARK: Response checks

/// Times one request to each watched server every 30 seconds. Only servers the person chose are checked.
@MainActor final class CheckStore: ObservableObject {
    @AppStorage("watched") private var stored = ""
    @Published var last: [String: String] = [:]
    var watched: [String] { stored.split(separator: "\n").map(String.init) }
    private var timer: Timer?
    weak var model: Model?

    func isWatched(_ port: UInt16) -> Bool { watched.contains("port:\(port)") }
    func toggle(_ port: UInt16) {
        var w = watched, t = "port:\(port)"
        if let i = w.firstIndex(of: t) { w.remove(at: i) } else { w.append(t) }
        stored = w.joined(separator: "\n")
        schedule()
        if w.contains(t) { run([t]) }
    }
    func schedule() {
        timer?.invalidate(); timer = nil
        guard !watched.isEmpty, Module.history.isOn else { return }
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.run(self?.watched ?? []) } }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    func run(_ targets: [String]) {
        if Demo.on { for t in targets { last[t] = "200 · \(30 + abs(t.hashValue % 40)) ms" }; return }
        let history = model?.history
        for t in targets {
            guard let port = UInt16(t.dropFirst(5)), let url = URL(string: "http://localhost:\(port)/") else { continue }
            Task {
                let r = await Self.time(url)
                history?.addCheck(t, ms: r.ms, status: r.status)
                last[t] = r.status == 0 ? (r.ms == nil ? "timed out" : "no response") : "\(r.status) · \(Int(r.ms ?? 0)) ms"
            }
        }
    }
    nonisolated static func time(_ u: URL) async -> (ms: Double?, status: Int) {
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 10
        let s = URLSession(configuration: c), t = Date()
        defer { s.finishTasksAndInvalidate() }
        do {
            let (_, r) = try await s.data(from: u)
            return (-t.timeIntervalSinceNow * 1000, (r as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let e as URLError { return (e.code == .timedOut ? nil : -t.timeIntervalSinceNow * 1000, 0) }
        catch { return (nil, 0) }
    }
}

// MARK: Network

@MainActor final class NetStore: ObservableObject {
    @Published var rates: [NetRate] = []
    private let top = NetTop()
    private var users = 0
    init() { top.onFrame = { r in DispatchQueue.main.async { MainActor.assumeIsolated { self.rates = r } } } }
    private var demoTimer: Timer?
    func begin() {
        users += 1
        guard users == 1 else { return }
        if Demo.on { demoRates(); demoTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.demoRates() } }; return }
        top.start()
    }
    private func demoRates() {
        let k: Double = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
        let base: [(Int32, String, Double, Double)] = [(1210, "Safari", 420_000, 18_000), (2002, "node", 96_000, 60_000),
                                                       (3100, "com.docker.backend", 40_000, 12_000), (4001, "codex", 12_000, 3_000), (1240, "Mail", 2_000, 400),
                                                       (2402, "node", 64_000, 40_000), (2601, "python3", 38_000, 9_000), (4301, "aider", 6_000, 2_500), (3301, "ollama", 1_500, 800)]
        var out: [NetRate] = []
        for (pid, name, down, up) in base {
            let d: Double = down * (0.6 + 0.4 * sin(k / 5 + Double(pid)))
            out.append(NetRate(pid: pid, name: name, down: d, up: up, totalIn: UInt64(down * 900), totalOut: UInt64(up * 700)))
        }
        rates = out
    }
    func end() { users = max(0, users - 1); if users == 0 { top.stop(); demoTimer?.invalidate(); demoTimer = nil; rates = [] } }
}

// MARK: Global shortcut

/// ⌃⌥Space anywhere opens a small command window. Uses a Carbon hot key, which needs no Accessibility permission.
@MainActor final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var panel: NSPanel?
    private let model: Model
    init(_ m: Model) { model = m }

    var enabled: Bool { UserDefaults.standard.object(forKey: "hotKey") as? Bool ?? true }
    func refresh() {
        if enabled, ref == nil { register() } else if !enabled, let r = ref { UnregisterEventHotKey(r); ref = nil }
    }
    private func register() {
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, data in
                guard let data else { return noErr }
                let me = Unmanaged<HotKey>.fromOpaque(data).takeUnretainedValue()
                DispatchQueue.main.async { MainActor.assumeIsolated { me.toggle() } }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x414D_5021), id: 1) // "AMP!"
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &ref)
    }

    func toggle() {
        if let p = panel, p.isVisible { p.orderOut(nil); return }
        let p = panel ?? makePanel()
        panel = p
        p.contentViewController = NSHostingController(rootView: QuickPanel(model: model) { [weak self] in self?.panel?.orderOut(nil) })
        // On the screen you are working on (where the pointer is), not the one Devtop's window is on.
        if let s = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main {
            let f = s.visibleFrame
            p.setFrameTopLeftPoint(NSPoint(x: f.midX - 320, y: f.maxY - f.height * 0.2))
        }
        // A non-activating panel takes the keyboard without making Devtop the active app, which would pull the
        // Space over to Devtop's own window (in full screen on another display, the panel went with it, unseen).
        p.makeKeyAndOrderFront(nil)
    }
    private func makePanel() -> NSPanel {
        let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 420), styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: true)
        p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true; p.isMovableByWindowBackground = true
        p.level = .floating; p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false // Devtop never becomes active; it closes on losing the keyboard instead
        // Opens on the Space in front, over another app's full-screen window too, instead of switching Spaces (it
        // is ordered out whenever it closes, so joining every Space only matters while it is open).
        p.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
        // Devtop isn't the active app while it is open, so close it when it loses the keyboard (a click elsewhere).
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { [weak p] _ in
            MainActor.assumeIsolated { p?.orderOut(nil) }
        }
        p.standardWindowButton(.closeButton)?.isHidden = true; p.standardWindowButton(.miniaturizeButton)?.isHidden = true; p.standardWindowButton(.zoomButton)?.isHidden = true
        p.backgroundColor = .clear; p.isOpaque = false; p.hasShadow = true
        return p
    }
    final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { orderOut(nil) } // Esc, wherever the focus is inside it
    }
}

struct QuickPanel: View {
    let model: Model
    let close: () -> Void
    var body: some View {
        Palette(model: model, onClose: close, openMain: { close(); model.openMain(); NSApp.activate(ignoringOtherApps: true) })
            .fixedSize()
    }
}

/// Public URLs of running tunnels, asked from the tunnel agents' own local APIs (ngrok's inspector, cloudflared's
/// metrics server). Requests go only to 127.0.0.1, only while a tunnel is running, and at most every 10 seconds.
@MainActor final class TunnelStore {
    private(set) var known: [ProcKey: [Tunnel]] = [:]
    private var last = Date.distantPast
    private var busy = false
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 1; c.connectionProxyDictionary = [:]
        return URLSession(configuration: c)
    }()

    func refresh(_ procs: [Proc]) {
        let agents = procs.filter { !Tunnels.apiPorts($0).isEmpty }
        // Forget tunnels that have stopped.
        let live = Set(procs.map(\.key)); known = known.filter { live.contains($0.key) }
        guard !Demo.on, !agents.isEmpty, !busy, -last.timeIntervalSinceNow > 10 else { return }
        busy = true; last = Date()
        let session = session
        Task {
            var found: [ProcKey: [Tunnel]] = [:]
            for p in agents {
                guard let k = Tunnels.kind(p) else { continue }
                for port in Tunnels.apiPorts(p) {
                    guard let u = URL(string: "http://127.0.0.1:\(port)\(Tunnels.apiPath(k))"),
                          let (data, r) = try? await session.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200 else { continue }
                    if k == .ngrok {
                        let t = Tunnels.ngrokTunnels(data, key: p.key)
                        if !t.isEmpty { found[p.key] = t; break }
                    } else if let url = Tunnels.cloudflaredURL(data) {
                        var t = Tunnels.find([p]).first ?? Tunnel(kind: .cloudflared, key: p.key)
                        t.url = url; found[p.key] = [t]; break
                    }
                }
            }
            known = found; busy = false
        }
    }
}
