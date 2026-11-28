import AppKit
import Engine
import UserNotifications

@MainActor final class GitStore: ObservableObject {
    @Published var info: [String: GitInfo] = [:]
    private var checked: [String: Date] = [:]
    private let queue = DispatchQueue(label: "git", qos: .utility)
    private var busy = false
    func refresh(_ roots: [String]) {
        if Demo.on { if info != Demo.git { info = Demo.git }; return }
        guard !busy else { return }
        let due = roots.filter { -(checked[$0]?.timeIntervalSinceNow ?? -.infinity) > 20 }
        guard !due.isEmpty else { return }
        busy = true
        for r in due { checked[r] = Date() }
        queue.async {
            let found = due.map { ($0, Git.info($0)) }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.busy = false
                var n = self.info
                for (r, g) in found { n[r] = g }
                if n != self.info { self.info = n }
            } }
        }
    }
}

@MainActor final class DockerStore: ObservableObject {
    @Published var containers: [Container] = []
    @Published var available: Bool?
    @Published var busy: Set<String> = []
    @Published var error: String?
    func container(_ s: Server) -> Container? { DevServer.isContainerHost(s.proc) ? containers.first { $0.running && $0.ports.contains(s.port) } : nil }
    let client = DockerClient(paths: ProcessInfo.processInfo.environment["DEVTOP_DOCKER"].map { [$0] })
    private let queue = DispatchQueue(label: "docker", qos: .utility)
    private var loading = false, last = Date.distantPast
    func refresh(every s: Double, force: Bool = false) {
        if Demo.on { if available != true { available = true }; if containers != Demo.containers { containers = Demo.containers }; return }
        guard !loading, force || -last.timeIntervalSinceNow >= s else { return }
        loading = true; last = Date()
        queue.async { [client] in
            let r = Result { try client.containers() }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.loading = false
                switch r {
                case .success(let c): if self.available != true { self.available = true }; if c != self.containers { self.containers = c }
                case .failure: if self.available != false { self.available = false }; if !self.containers.isEmpty { self.containers = [] }
                }
            } }
        }
    }
    func perform(_ a: DockerClient.Action, _ c: Container) {
        if Demo.on { error = "Demo mode: containers can't be changed."; return }
        busy.insert(c.id); error = nil
        DispatchQueue.global(qos: .userInitiated).async { [client] in
            let r = Result { try client.perform(a, c.id) }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.busy.remove(c.id)
                if case .failure(let e) = r {
                    if case DockerClient.Failure.http(_, let m) = e { self.error = "\(c.name): \(m)" } else { self.error = "\(c.name): Docker did not respond." }
                }
                self.refresh(every: 0, force: true)
            } }
        }
    }
    func logs(_ c: Container) async -> String {
        if Demo.on { return "INFO  [smtpd] starting on [::]:1025\nINFO  [http] accessible via http://localhost:8025/\nINFO  [smtpd] message received from shop-api" }
        return await withCheckedContinuation { k in
            DispatchQueue.global().async { [client] in k.resume(returning: (try? client.logs(c.id)) ?? "Logs are not available.") }
        }
    }
}

@MainActor final class StorageStore: ObservableObject {
    @Published var items: [StorageItem] = []
    @Published var scanning = false
    @Published var scanned = false
    private final class Flag: @unchecked Sendable { var off = false }
    private var flag = Flag()
    func scan(_ projects: String?) {
        if Demo.on { items = Demo.storage.sorted { $0.bytes > $1.bytes }; scanned = true; return }
        guard !scanning else { return }
        let f = Flag(); flag = f
        items = []; scanning = true
        DispatchQueue.global(qos: .utility).async {
            Storage.scan(projects: projects, cancelled: { f.off }) { i in
                DispatchQueue.main.async { MainActor.assumeIsolated { if !f.off { self.items.append(i); self.items.sort { $0.bytes > $1.bytes } } } }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { if self.flag === f { self.scanning = false; self.scanned = true } } }
        }
    }
    func cancel() { flag.off = true; scanning = false }

    // MARK: Cleanup suggestions

    @Published var cleanup: [CleanupItem]?
    @Published var finding = false
    @Published var removing: Set<String> = []
    @Published var cleanupNote: String?
    func findCleanup(projects: String?, docker: DockerClient?) {
        if Demo.on { cleanup = Demo.cleanup; return }
        guard !finding else { return }
        finding = true; cleanupNote = nil
        DispatchQueue.global(qos: .utility).async {
            let items = Cleanup.suggest(projects: projects) + (docker.map { Cleanup.docker($0) } ?? [])
            DispatchQueue.main.async { MainActor.assumeIsolated { self.cleanup = items; self.finding = false } }
        }
    }
    /// Folders go to the Bin, so they can be put back. Docker only removes stopped containers and untagged images.
    func remove(_ i: CleanupItem, docker: DockerClient, ask: (NSAlert) -> Bool) {
        let a = NSAlert()
        switch i.action {
        case .trash(let p): a.messageText = "Move \((p as NSString).lastPathComponent) to the Bin?"; a.informativeText = "\(p)\n\n\(i.detail)"
        case .command(let c, let args): a.messageText = "Run “\(([c] + args).map { ($0 as NSString).lastPathComponent }.joined(separator: " "))”?"; a.informativeText = i.detail
        case .container: a.messageText = "Remove \(i.title)?"; a.informativeText = "It is stopped. Its volumes are kept."
        case .image: a.messageText = "Remove \(i.title)?"; a.informativeText = "Docker can rebuild or pull it again."
        }
        a.addButton(withTitle: "Remove"); a.addButton(withTitle: "Cancel")
        guard ask(a) else { return }
        if Demo.on { cleanupNote = "Demo mode: nothing was removed."; return }
        removing.insert(i.id)
        DispatchQueue.global(qos: .userInitiated).async {
            var ok = true
            switch i.action {
            case .trash(let p): ok = (try? FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil)) != nil
            case .command(let c, let args):
                let pr = Process(); pr.executableURL = URL(fileURLWithPath: c); pr.arguments = args
                ok = (try? pr.run()) != nil; pr.waitUntilExit(); ok = ok && pr.terminationStatus == 0
            case .container(let id): ok = (try? docker.removeContainer(id)) != nil
            case .image(let id): ok = (try? docker.removeImage(id)) != nil
            }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.removing.remove(i.id)
                if ok { self.cleanup?.removeAll { $0.id == i.id }; self.cleanupNote = "Removed \(i.title)." } else { self.cleanupNote = "\(i.title) couldn't be removed." }
            } }
        }
    }
}

struct ServerEvent: Identifiable {
    let id = UUID()
    let time: Date, started: Bool, name: String, port: UInt16
}

@MainActor final class EventStore: ObservableObject {
    @Published var events: [ServerEvent] = []
    private var known: [String: ServerEvent]?
    /// Servers on fixed ports only; short-lived high ports would bury the useful entries.
    func update(_ servers: [Server]) {
        var now: [String: ServerEvent] = [:]
        for s in servers where s.port < 49152 { now["\(s.port)|\(s.proc.project ?? s.proc.label)"] = ServerEvent(time: Date(), started: true, name: s.proc.project ?? s.proc.label, port: s.port) }
        defer { known = now }
        guard let known else { return }
        var new: [ServerEvent] = []
        for (k, e) in now where known[k] == nil { new.append(e) }
        for (k, e) in known where now[k] == nil { new.append(ServerEvent(time: Date(), started: false, name: e.name, port: e.port)) }
        if !new.isEmpty { events = Array((new.sorted { $0.port < $1.port } + events).prefix(50)) }
    }
}

/// Off unless the user turns it on in Settings.
@MainActor enum Notifier {
    private static var sent: Set<String> = []
    static var available: Bool { Bundle.main.bundleIdentifier != nil }
    static func enable(_ done: @escaping @MainActor (Bool) -> Void) {
        guard available else { done(false); return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in DispatchQueue.main.async { MainActor.assumeIsolated { done(ok) } } }
    }
    static func post(_ list: [Insight]) {
        guard UserDefaults.standard.bool(forKey: "notify"), available else { return }
        for i in list where [.conflict, .cpu, .memory, .runaway, .leak, .leftover, .wrongPort].contains(i.kind) && sent.insert(i.id).inserted {
            let c = UNMutableNotificationContent(); c.title = i.title; c.body = i.text
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: i.id, content: c, trigger: nil))
        }
    }
}
