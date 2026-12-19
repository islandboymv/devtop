import AppKit
import Engine
import UserNotifications

@MainActor final class GitStore: ObservableObject {
    @Published var info: [String: GitInfo] = [:]
    private var checked: [String: Date] = [:]
    private let queue = DispatchQueue(label: "git", qos: .utility)
    private var busy = false
    /// What the Git tab just read, so the project's card and header agree with it at once.
    func set(_ root: String, _ states: [GitState]) {
        guard !Demo.on, let first = states.first else { return }
        func sum(_ f: (GitState) -> Int) -> Int { states.reduce(0) { $0 + f($1) } }
        var g = GitInfo(branch: states.count > 1 ? "\(states.count) repositories" : first.place, changed: sum { $0.files.filter { $0.kind != .new }.count }, untracked: sum { $0.files.filter { $0.kind == .new }.count },
                        ahead: sum(\.ahead), behind: sum(\.behind), remote: states.count > 1 ? nil : first.web)
        g.own = states.count == 1 && first.repo.root == root
        if info[root] != g { info[root] = g }
        checked[root] = Date()
    }
    func refresh(_ roots: [String]) {
        if Demo.on { if info != Demo.git { info = Demo.git }; return }
        guard !busy else { return }
        let due = roots.filter { -(checked[$0]?.timeIntervalSinceNow ?? -.infinity) > 20 }
        guard !due.isEmpty else { return }
        busy = true
        for r in due { checked[r] = Date() }
        queue.async {
            let found = due.map { ($0, Git.project($0)) }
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
    /// Docker Desktop is paused: its ports stay open, but nothing behind them answers and its API refuses to list.
    @Published var paused = false
    /// The container last seen on each port, kept across pauses and launches, so a paused port still has a name.
    private(set) var lastNames: [UInt16: String] = (UserDefaults.standard.dictionary(forKey: "dockerPortNames") as? [String: String] ?? [:])
        .reduce(into: [:]) { d, kv in if let p = UInt16(kv.key) { d[p] = kv.value } }
    private func remember(_ list: [Container]) {
        var n: [UInt16: String] = [:]
        for c in list where c.running { for p in c.ports { n[p] = c.name } }
        guard !n.isEmpty, n != lastNames else { return }
        lastNames = n
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: n.map { (String($0.key), $0.value) }), forKey: "dockerPortNames")
    }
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
                case .success(let c):
                    if self.available != true { self.available = true }; if self.paused { self.paused = false }
                    if c != self.containers { self.containers = c; self.remember(c) }
                case .failure(let e):
                    if self.available != false { self.available = false }; if !self.containers.isEmpty { self.containers = [] }
                    let paused: Bool = { if case DockerClient.Failure.http(_, let m) = e { return m.lowercased().contains("paused") }; return false }()
                    if paused != self.paused { self.paused = paused }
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
            let days = max(14, UserDefaults.standard.integer(forKey: "cleanupDays")) // 30, 60 or 90; 90 until chosen
            let items = Cleanup.suggest(projects: projects, days: UserDefaults.standard.object(forKey: "cleanupDays") == nil ? 90 : days) + (docker.map { Cleanup.docker($0) } ?? [])
            DispatchQueue.main.async { MainActor.assumeIsolated { self.cleanup = items; self.finding = false } }
        }
    }
    /// The monthly look for what's safe to clean, when the reminder is on (it is by default).
    func remindIfDue(projects: String?) {
        let d = UserDefaults.standard
        guard !Demo.on, d.object(forKey: "cleanupReminder") as? Bool ?? true, Module.storage.isOn else { return }
        let last = d.object(forKey: "cleanupRemindedAt") as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 30 * 86400 else { return }
        if last == .distantPast { d.set(Date(), forKey: "cleanupRemindedAt"); return } // first launch: start counting
        d.set(Date(), forKey: "cleanupRemindedAt")
        let days = d.object(forKey: "cleanupDays") == nil ? 90 : max(14, d.integer(forKey: "cleanupDays"))
        DispatchQueue.global(qos: .background).async {
            let items = Cleanup.suggest(projects: projects, days: days)
            let total = items.compactMap(\.bytes).reduce(0, +)
            guard total > 1 << 30 else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { Notifier.cleanupReminder(bytes: total, items: items.count) } }
        }
    }

    /// Every project folder in the list to the Trash at once, after one question with the total.
    func trashAllFolders(ask: (NSAlert) -> Bool) {
        let items = (cleanup ?? []).filter { if case .trash = $0.action { true } else { false } }
        guard !items.isEmpty else { return }
        let total = items.compactMap(\.bytes).reduce(0, +)
        let a = NSAlert()
        a.messageText = "Move \(items.count) folders (\(Format.bytes(total))) to the Trash?"
        a.informativeText = "Dependency and build folders in projects you haven't touched for a while. They come back with the project's install command, and you can put them back from the Trash."
        a.addButton(withTitle: "Move to Trash"); a.addButton(withTitle: "Cancel")
        guard ask(a) else { return }
        if Demo.on { cleanupNote = "Demo mode: nothing was removed."; return }
        removing.formUnion(items.map(\.id))
        DispatchQueue.global(qos: .userInitiated).async {
            var done: [String] = [], freed: UInt64 = 0
            for i in items {
                if case .trash(let p) = i.action, (try? FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil)) != nil {
                    done.append(i.id); freed += i.bytes ?? 0
                }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.removing.subtract(items.map(\.id))
                self.cleanup?.removeAll { done.contains($0.id) }
                self.cleanupNote = "Moved \(done.count) folders (\(Format.bytes(freed))) to the Trash." + (done.count < items.count ? " \(items.count - done.count) couldn't be moved." : "")
            } }
        }
    }

    /// Folders go to the Trash, so they can be put back. Docker only removes stopped containers and untagged images.
    func remove(_ i: CleanupItem, docker: DockerClient, ask: (NSAlert) -> Bool) {
        let a = NSAlert()
        switch i.action {
        case .trash(let p): a.messageText = "Move \((p as NSString).lastPathComponent) to the Trash?"; a.informativeText = "\(p)\n\n\(i.detail)"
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

/// Problem alerts are off unless the user turns them on in Settings; crash alerts for stacks are on unless turned off.
@MainActor enum Notifier {
    private static var sent: Set<String> = []
    static var available: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app") && !Demo.on }

    /// Sets up the Restart and Show Logs buttons on crash alerts, and what clicking them does. Called once at launch.
    static func setUp() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let restart = UNNotificationAction(identifier: "restart", title: "Restart")
        let logs = UNNotificationAction(identifier: "logs", title: "Show Logs", options: [.foreground])
        let restore = UNNotificationAction(identifier: "restore", title: "Restore", options: [.destructive])
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: "crash", actions: [restart, logs], intentIdentifiers: []),
            UNNotificationCategory(identifier: "branch", actions: [restore], intentIdentifiers: []),
            UNNotificationCategory(identifier: "launch", actions: [UNNotificationAction(identifier: "open", title: "Open")], intentIdentifiers: []),
        ])
        UNUserNotificationCenter.current().delegate = Responder.shared
    }
    /// Asks for permission the first time a stack is started, so the first crash alert can be shown.
    static func askOnce() {
        guard available, crashAlerts, !UserDefaults.standard.bool(forKey: "askedNotify") else { return }
        UserDefaults.standard.set(true, forKey: "askedNotify")
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
    /// Devtop's window is in front and visible: what happens shows as a card in its corner. Otherwise as a macOS notification.
    static var inView: Bool {
        NSApp.isActive && NSApp.windows.contains { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) }
    }
    static func deliver(_ c: UNMutableNotificationContent, id: String) {
        if inView { Toasts.shared.show(c, id: id); return }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }
    /// A project that started, or didn't, while Devtop wasn't in view. In view, its own card says so.
    static func launch(_ name: String, root: String, ready: Double?, why: String?, url: URL?) {
        guard available, !inView, UserDefaults.standard.object(forKey: "notifyLaunches") as? Bool ?? true else { return }
        let c = UNMutableNotificationContent()
        if let s = ready { c.title = "\(name) is ready"; c.body = "In \(LaunchCards.span(s))" + (url?.host.map { " · \($0)" } ?? "") }
        else { c.title = "\(name) didn't start"; c.body = why ?? ""; c.sound = .default }
        c.userInfo = ["kind": "launch", "root": root, "url": url?.absoluteString ?? ""]
        if ready != nil, url != nil { c.categoryIdentifier = "launch" }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "launch|\(root)", content: c, trigger: nil))
    }
    /// A test run that ended: passed, or what failed.
    static func tests(project: String, root: String, passed: Int, failed: Int, took: Double) {
        guard available || inView, UserDefaults.standard.object(forKey: "notifyTests") as? Bool ?? true else { return }
        let c = UNMutableNotificationContent()
        c.title = failed > 0 ? "\(project): \(failed) \(failed == 1 ? "test" : "tests") failed" : "\(project): tests passed"
        c.body = "\(passed) passed" + (failed > 0 ? ", \(failed) failed" : "") + " in \(LaunchCards.span(took))"
        if failed > 0 { c.sound = .default }
        c.userInfo = ["kind": "tests", "root": root, "failed": failed > 0]
        deliver(c, id: "tests|\(root)")
    }
    static var crashAlerts: Bool { UserDefaults.standard.object(forKey: "notifyCrashes") as? Bool ?? true }
    /// Once a month at most: how much is safe to clean. Only a reminder; nothing is removed.
    static func cleanupReminder(bytes: UInt64, items: Int) {
        guard available else { return }
        let c = UNMutableNotificationContent()
        c.title = "\(Format.bytes(bytes)) is safe to clean"
        c.body = "\(items) build folders and caches in projects you haven't touched for a while. Review them in Storage; nothing is removed without asking."
        c.userInfo = ["kind": "storage"]
        deliver(c, id: "cleanup|\(Int(Date().timeIntervalSince1970))")
    }
    /// Something that finished in the background; clicking it opens the screen named by `kind`.
    static func post(title: String, body: String, kind: String) {
        guard available else { return }
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.userInfo = ["kind": kind]
        deliver(c, id: "\(kind)|\(UUID().uuidString)")
    }
    static var buildAlerts: Bool { UserDefaults.standard.object(forKey: "notifyBuilds") as? Bool ?? true }
    /// Asks the first time a push is followed, so its result can be shown.
    static func askOnceForBuilds() {
        guard available, buildAlerts, !UserDefaults.standard.bool(forKey: "askedNotify") else { return }
        UserDefaults.standard.set(true, forKey: "askedNotify")
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
    /// How the runs of a push made in Devtop ended. Clicking it opens them.
    static func build(project: String, repo: String, title: String, body: String) {
        guard available, buildAlerts else { return }
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default
        c.userInfo = ["kind": "build", "root": project, "repo": repo]
        deliver(c, id: "build|\(repo)")
    }
    static func mailCaught(_ m: CaughtMail) {
        guard available, UserDefaults.standard.object(forKey: "notifyMail") as? Bool ?? true else { return }
        let c = UNMutableNotificationContent()
        c.title = "Mail to \(m.to.first ?? "someone")"
        c.body = m.subject
        c.userInfo = ["kind": "mail"]
        deliver(c, id: "mail|\(m.id)")
    }
    static func crash(project: String, part: String, root: String, what: String, last: String?) {
        guard available, crashAlerts else { return }
        let c = UNMutableNotificationContent()
        c.title = "\(project) · \(part) stopped"
        c.body = [what, last].compactMap { $0 }.joined(separator: "\n")
        c.sound = .default
        c.categoryIdentifier = "crash"
        c.userInfo = ["root": root, "part": part]
        deliver(c, id: "crash|\(root)|\(part)")
    }

    static func unhealthy(project: String, part: String, root: String, port: UInt16, what: String) {
        guard available else { return }
        let c = UNMutableNotificationContent()
        c.title = "\(project) · \(part) isn't answering"
        c.body = "\(what) on port \(port). It's still running; its log may say why."
        c.sound = .default
        c.categoryIdentifier = "crash"
        c.userInfo = ["root": root, "part": part]
        deliver(c, id: "health|\(root)|\(part)")
    }

    /// The first new error in a part's output, once until it is looked at. Off with crash alerts.
    static func firstError(_ key: String, line: String) {
        guard available, crashAlerts else { return }
        let bits = key.split(separator: "|", maxSplits: 1).map(String.init)
        guard bits.count == 2 else { return }
        let c = UNMutableNotificationContent()
        c.title = "\((bits[0] as NSString).lastPathComponent) · \(bits[1]) logged an error"
        c.body = String(line.prefix(200))
        c.categoryIdentifier = "crash"
        c.userInfo = ["root": bits[0], "part": bits[1]]
        deliver(c, id: "error|\(key)")
    }
    /// After a migration was paused for a backup: which databases were saved, and where to restore them.
    static func migrationBackup(project: String, kind: String, done: [String], failed: [String]) {
        guard available else { return }
        let c = UNMutableNotificationContent()
        c.title = done.isEmpty ? "\(project): no backup before \(kind)" : "\(project): backed up before \(kind)"
        c.body = (done.isEmpty ? "" : "Saved \(done.joined(separator: ", ")). Restore it in Services if the migration goes wrong.")
            + (failed.isEmpty ? "" : (done.isEmpty ? "" : " ") + "Couldn't back up \(failed.joined(separator: ", ")); the migration carried on.")
        c.userInfo = ["kind": "databases"]
        deliver(c, id: "migrate|\(project)|\(Int(Date().timeIntervalSince1970))")
    }
    /// "shop: saved the database as it was on feature/cart", with Restore when the branch you're on has a snapshot.
    static func branchSnapshot(project: String, root: String, left: String, now: String, saved: [String], restore: [[String: String]]) {
        guard available, !saved.isEmpty || !restore.isEmpty else { return }
        let c = UNMutableNotificationContent()
        c.title = "\(project): switched to \(now)"
        c.body = (saved.isEmpty ? "" : "Saved \(saved.joined(separator: ", ")) as it was on \(left). ")
            + (restore.isEmpty ? "" : "There's a snapshot from when you left \(now); press Restore to go back to it.")
        c.userInfo = ["kind": "branch", "root": root, "restore": restore]
        if !restore.isEmpty { c.categoryIdentifier = "branch" }
        deliver(c, id: "branch|\(root)|\(Int(Date().timeIntervalSince1970))")
    }
    static var agentAlerts: Bool { UserDefaults.standard.object(forKey: "notifyAgents") as? Bool ?? true }
    /// "shop-web: Codex finished" with how long it worked and what it left uncommitted.
    static func agentFinished(_ s: AgentSession, worked: TimeInterval, exited: Bool) {
        guard available, agentAlerts else { return }
        let root = s.projectRoot
        let name = s.project ?? root.map { ($0 as NSString).lastPathComponent } ?? s.tool
        let git = root.flatMap { Delegate.current?.model.git.info[$0] }
        let c = UNMutableNotificationContent()
        c.title = "\(name): \(s.tool) \(exited ? "finished and closed" : "is done")"
        var body = ["Worked \(AgentAnalysis.span(worked))"]
        if let g = git, g.dirty { body.append("\(g.changed + g.untracked) \(g.changed + g.untracked == 1 ? "file" : "files") changed on \(g.branch)") }
        c.body = body.joined(separator: " · ")
        c.sound = .default
        c.userInfo = ["kind": "agent", "root": root ?? ""]
        deliver(c, id: "agent|\(s.proc.pid)|\(Int(Date().timeIntervalSince1970))")
    }

    final class Responder: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
        static let shared = Responder()
        // Shown even while Devtop is the frontmost app.
        func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }
        func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
            await Self.handle(r.notification.request.content.userInfo, action: r.actionIdentifier)
        }
        /// What clicking a notification, a card or one of their buttons does.
        static func handle(_ info: [AnyHashable: Any], action: String) async {
            if info["kind"] as? String == "launch", let root = info["root"] as? String {
                await MainActor.run {
                    if action == "open", let u = (info["url"] as? String).flatMap(URL.init(string:)) { NSWorkspace.shared.open(u) }
                    else { Delegate.current?.model.openProject(root); NSApp.activate() }
                }
                return
            }
            if info["kind"] as? String == "tests", let root = info["root"] as? String {
                await MainActor.run { Delegate.current?.model.openProject(root, tab: .tests); NSApp.activate() }
                return
            }
            if info["kind"] as? String == "databases" {
                await MainActor.run { Delegate.current?.model.show(.databases); NSApp.activate() }
                return
            }
            if info["kind"] as? String == "branch" {
                let list = info["restore"] as? [[String: String]] ?? [], root = info["root"] as? String ?? ""
                if action == "restore" {
                    // A copy of what's there now is taken first, so this can be undone from the database's Restore menu.
                    let procs = await MainActor.run { Delegate.current?.model.live.snapshot?.procs ?? [] }
                    await Task.detached {
                        let servers = DBControl.all(procs: procs).databases
                        for item in list {
                            guard let s = servers.first(where: { $0.id == item["server"] }), let db = item["db"], let path = item["path"],
                                  let b = DBTools.backups(s, db).first(where: { $0.path == path }) else { continue }
                            try? DBTools.restore(s, db, from: b)
                        }
                    }.value
                } else {
                    await MainActor.run { Delegate.current?.model.openProject(root, tab: .jobs); NSApp.activate() }
                }
                return
            }
            if info["kind"] as? String == "build", let root = info["root"] as? String {
                let repo = info["repo"] as? String
                await MainActor.run { if let m = Delegate.current?.model { m.repoRequest = repo; m.buildsRequest = true; m.openProject(root, tab: .git) }; NSApp.activate() }
                return
            }
            if info["kind"] as? String == "storage" {
                await MainActor.run { Delegate.current?.model.show(.storage); NSApp.activate() }
                return
            }
            if info["kind"] as? String == "mail" {
                await MainActor.run { Delegate.current?.model.show(.mail); NSApp.activate() }
                return
            }
            if let k = info["kind"] as? String, k.hasPrefix("tasks|") {
                let root = String(k.dropFirst(6))
                await MainActor.run { Delegate.current?.model.openProject(root); NSApp.activate() }
                return
            }
            if info["kind"] as? String == "agent" {
                await MainActor.run { Delegate.current?.model.show(.agents); NSApp.activate() }
                return
            }
            guard let root = info["root"] as? String, let part = info["part"] as? String else { return }
            let running = info["running"] as? Bool ?? false
            await MainActor.run {
                guard let model = Delegate.current?.model else { return }
                let name = (root as NSString).lastPathComponent
                if action == "restart", running, let st = model.stacks.stacks.first(where: { $0.root == root }), let p = st.parts.first(where: { $0.name == part }) {
                    model.stacks.restartRunning(st, p, model: model)
                } else if action == "restart" { model.stacks.restart(root: root, part: part, procs: model.live.snapshot?.procs ?? []) }
                else {
                    model.show(.projects)
                    model.showLogs("\(name) · \(part)", extra: [LogSource(name: "Output of \(part)", path: StackRunner.logPath(root, part))])
                    NSApp.activate()
                }
            }
        }
    }
    static func enable(_ done: @escaping @MainActor (Bool) -> Void) {
        guard available else { done(false); return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in DispatchQueue.main.async { MainActor.assumeIsolated { done(ok) } } }
    }
    static func post(_ list: [Insight]) {
        guard UserDefaults.standard.bool(forKey: "notify"), available else { return }
        for i in list where [.conflict, .cpu, .memory, .runaway, .leak, .leftover, .wrongPort].contains(i.kind) && sent.insert(i.id).inserted {
            let c = UNMutableNotificationContent(); c.title = i.title; c.body = i.text
            if i.kind == .leak, let model = Delegate.current?.model, let (st, p) = model.stacks.part(of: i.key, procs: model.live.snapshot?.procs ?? []) {
                c.categoryIdentifier = "crash" // Restart and Show Logs
                c.userInfo = ["root": st.root, "part": p.name, "running": true]
            }
            deliver(c, id: i.id)
        }
    }
}
