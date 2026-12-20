import AppKit
import Engine
import Foundation
import WidgetKit

/// Keeps the widgets' file up to date: every 10 seconds at most, and asks macOS to redraw the widgets only when
/// what they show has changed (or once a minute for the CPU and memory figures).
@MainActor enum WidgetFeed {
    private static var lastWrite = Date.distantPast, lastReload = Date.distantPast
    private static var last: WidgetSnapshot?

    /// The kinds of widget on the desktop, asked once a minute: with none, the file is written once a minute too, so a
    /// new widget has something to show, and nothing extra is read.
    private static var kinds: Set<String> = [], askedKinds = Date.distantPast, readGit = Date.distantPast, readBuilds = Date.distantPast
    static var installed: Bool { !kinds.isEmpty }
    /// Ends the widgets' process, when Devtop quits (an update comes next, perhaps) and when it starts (it may be newer
    /// than the widgets still running). macOS starts it again, from the installed app, when a widget next needs drawing.
    static func restartProcess() {
        let mine = "/DevtopWidgets.appex/Contents/MacOS/DevtopWidgets"
        guard let x = Bundle.main.builtInPlugInsURL, FileManager.default.fileExists(atPath: x.path + mine), !Demo.on, ProcessInfo.processInfo.environment["DEVTOP_CHECK"] == nil else { return }
        for pid in Kernel.pids(named: "DevtopWidgets") { kill(pid, SIGTERM) }
    }
    private static func has(_ k: String) -> Bool { kinds.contains("io.github.islandboymv.devtop." + k) }

    static func update(_ s: Snapshot, digest d: Digest, read: Bool, model: Model) {
        // Demo mode leaves your widgets alone, unless asked to fill them for screenshots.
        guard !Demo.on || ProcessInfo.processInfo.environment["DEVTOP_DEMO_WIDGETS"] != nil else { return }
        let now = Date()
        // Asked before anything is read: knowing there are widgets is what makes Devtop read for them while its window
        // is closed (after an update, say). Asked after, they kept the old app's figures until the window opened.
        if now.timeIntervalSince(askedKinds) >= 60 {
            askedKinds = now
            WidgetCenter.shared.getCurrentConfigurations { r in
                let found = Set((try? r.get())?.map(\.kind) ?? [])
                DispatchQueue.main.async { MainActor.assumeIsolated { if !found.subtracting(kinds).isEmpty { lastWrite = .distantPast }; kinds = found } }
            }
        }
        guard read else { return } // nothing known yet: the widgets keep what they had
        guard now.timeIntervalSince(lastWrite) >= (kinds.isEmpty ? 60 : 10) else { return }
        lastWrite = now
        keepFresh(model, now)
        let snap = make(s, digest: d, model: model, now: now)
        snap.write()
        guard !kinds.isEmpty else { last = snap; return }
        if last.map({ shown($0) != shown(snap) }) ?? true || now.timeIntervalSince(lastReload) >= 60 {
            lastReload = now
            WidgetCenter.shared.reloadAllTimelines()
        }
        last = snap
    }
    /// Git and builds are otherwise read when their screens open. A widget about them keeps them fresh, gently:
    /// the folders every 2 minutes, GitHub every 15.
    private static func keepFresh(_ model: Model, _ now: Date) {
        guard !Demo.on, Module.git.isOn else { return }
        let roots = model.stacks.stacks.map(\.root)
        if has("git") || has("glance"), now.timeIntervalSince(readGit) >= 120 { readGit = now; model.git.refresh(roots) }
        if has("builds"), now.timeIntervalSince(readBuilds) >= 900 {
            readBuilds = now
            Task { await GitWorkStore.shared.refresh(all: roots); CIStore.shared.check(roots.flatMap { GitWorkStore.shared.states[$0] ?? [] }) }
        }
    }
    /// What is worth redrawing for at once: everything but the figures that move all the time.
    private static func shown(_ s: WidgetSnapshot) -> WidgetSnapshot {
        var s = s
        s.date = .distantPast; s.cpu = 0; s.memoryUsed = 0; s.down = 0; s.up = 0; s.diskUsed = 0; s.projects = []
        for i in s.servers.indices { s.servers[i].cpu = 0; s.servers[i].memory = 0 }
        if let l = s.saved { for i in l.indices { s.saved![i].memory = 0 } }
        return s
    }

    static func make(_ s: Snapshot, digest d: Digest, model: Model, now: Date) -> WidgetSnapshot {
        let routes = Module.domains.isOn ? model.localDomains.routes : []
        let servers = d.servers.filter { $0.proc.projectRoot != nil }.sorted { $0.port < $1.port }.prefix(8).map { v in
            let f = Frameworks.of(v.proc)
            return WidgetSnapshot.Server(project: ((v.proc.projectRoot ?? "") as NSString).lastPathComponent, framework: f?.title ?? v.proc.label, port: v.port, exposed: v.exposed,
                                         icon: saveIcon(v.proc, f), since: Date(timeIntervalSince1970: Double(v.proc.key.start) / 1e6), cpu: v.cpu ?? 0, memory: v.memory ?? 0,
                                         host: routes.first { $0.enabled && $0.localPort == v.port }.flatMap { URL(string: model.localDomains.url($0))?.host })
        }
        let projects = d.projects.sorted { $0.cpu > $1.cpu }.prefix(8).map { u in
            let g = model.git.info[u.root]
            return WidgetSnapshot.Project(name: u.name, cpu: u.cpu, memory: u.memory, branch: g?.branch, changed: g.map { $0.changed + $0.untracked } ?? 0, ahead: g?.ahead ?? 0,
                                          ports: Array(Set(d.servers.filter { $0.proc.projectRoot == u.root }.map(\.port))).sorted())
        }
        let agents = !Module.agents.isOn ? [] : d.agents.sorted { $0.working && !$1.working }.prefix(6).map { a in
            WidgetSnapshot.Agent(tool: a.tool, project: a.projectRoot.map { ($0 as NSString).lastPathComponent } ?? "No project",
                                 working: a.working, since: Date(timeIntervalSince1970: Double(a.proc.key.start) / 1e6), started: a.children.count)
        }
        // The ones dismissed on Overview stay away here too.
        let gone = Set((UserDefaults.standard.string(forKey: "dismissed") ?? "").split(separator: "\n").map(String.init))
        var snap = WidgetSnapshot(date: now, cpu: s.system.cpu, memoryUsed: s.system.memoryUsed, memoryTotal: s.system.memoryTotal,
                                  pressure: s.system.pressure, servers: Array(servers), projects: Array(projects),
                                  alerts: d.insights.filter { !gone.contains($0.id) }.prefix(6).map(\.title), agents: Array(agents))
        snap.services = MenuFacts.services(d.servers).prefix(6).map { .init(name: $0.name, port: $0.port, icon: saveIcon($0.proc, Frameworks.of($0.proc))) }
        snap.down = s.system.down; snap.up = s.system.up
        snap.diskTotal = s.system.diskTotal; snap.diskUsed = s.system.diskTotal - min(s.system.diskTotal, s.system.diskFree)
        if Module.stacks.isOn {
            let all = MenuFacts.projects(model)
            snap.savedCount = model.stacks.stacks.count; snap.savedUp = all.filter { $0.up > 0 }.count
            snap.linkKey = LinkKey.current()
            snap.saved = all.prefix(8).map { p in
                .init(name: p.stack.name, root: p.stack.root, state: p.state, note: p.note, address: p.url.map(MenuFacts.address),
                      icon: ProjectLogo.slug(p.stack.root, stack: p.stack, serving: p.serving).flatMap { saveLogo($0) }, memory: p.memory)
            }
        }
        if Module.mail.isOn {
            snap.unread = model.mail.unread.count
            snap.mail = model.mail.mails.prefix(7).map { .init(from: $0.from, subject: $0.subject.isEmpty ? "No subject" : $0.subject, date: $0.received, unread: model.mail.unread.contains($0.id)) }
        }
        snap.gitOff = !Module.git.isOn
        if Module.git.isOn {
            if !CIStore.shared.reports.isEmpty || !CIStore.shared.problems.isEmpty { snap.builds = MenuFacts.builds.prefix(7).map { b in
                .init(project: GitWorkStore.name(b.project, b.state), root: b.project, workflow: b.run.workflow, branch: b.run.branch,
                      state: b.run.state == .failed ? .failed : b.run.state.active ? .running : b.run.state == .passed ? .passed : .other, date: b.run.started)
            } }
            if !model.git.info.isEmpty {
            let names = Dictionary(model.stacks.stacks.map { ($0.root, $0.name) }, uniquingKeysWith: { a, _ in a })
            snap.unsaved = model.git.info.compactMap { root, g in
                guard let name = names[root], g.dirty || g.ahead > 0 else { return nil }
                return .init(name: name, root: root, branch: g.branch, changed: g.changed + g.untracked, ahead: g.ahead)
            }.sorted { ($1.changed, $1.ahead, $0.name) < ($0.changed, $0.ahead, $1.name) }
            }
        }
        let byPort = { (port: UInt16) in model.stacks.stacks.first { $0.parts.contains { $0.port == port } }?.name }
        snap.links = model.shares.shares.compactMap { x in x.url?.host.map { .init(host: $0, name: byPort(x.port) ?? "Port \(x.port)", port: x.port, permanent: false, live: true) } }
            + model.shares.permanent.filter(\.on).map { .init(host: $0.hostname, name: byPort($0.port) ?? $0.name, port: $0.port, permanent: true, live: model.shares.resolved.contains($0.hostname)) }
        snap.style = WidgetLook.current
        return snap
    }

    /// Saved once per logo, in its light and its dark colours, at twice the size the widget draws it.
    private static var saved: Set<String> = []
    private static func save(_ name: String, _ draw: (Bool) -> NSImage?) -> String? {
        let file = name.lowercased().filter { $0.isLetter || $0.isNumber }
        guard !file.isEmpty else { return nil }
        if saved.contains(file) { return file }
        try? FileManager.default.createDirectory(atPath: WidgetSnapshot.iconFolder, withIntermediateDirectories: true)
        for dark in [false, true] {
            guard let image = draw(dark) else { return nil }
            var png: Data?
            NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                png = image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(using: .png, properties: [:])
            }
            guard let png else { return nil }
            try? png.write(to: URL(fileURLWithPath: WidgetSnapshot.iconPath(file, dark: dark)))
        }
        saved.insert(file)
        return file
    }
    private static func saveLogo(_ slug: String) -> String? { save(slug) { Icons.logoTile(slug, side: 48, dark: $0) } }
    private static func saveIcon(_ p: Proc, _ f: Framework?) -> String? {
        f?.logo.flatMap(saveLogo) ?? save("app " + (f?.name ?? p.name)) { _ in Icons.icon(p, side: 48) }
    }

    /// Something was started or stopped from a widget: write again as soon as there is news.
    static func soon(_ model: Model) {
        guard installed else { return }
        for s in [1.5, 5.0] { DispatchQueue.main.asyncAfter(deadline: .now() + s) { lastWrite = .distantPast; model.tick(full: true) } }
    }
    /// Redraws the widgets now, after a look setting changed (the next write carries the new look).
    static func refresh() { lastWrite = .distantPast; last = nil }
}

/// The widgets' look: Devtop's own appearance and glass settings, or the widget settings when "Match Devtop" is off.
enum WidgetLook {
    static let matchKey = "widgetMatch", backdropKey = "widgetBackdrop", appearanceKey = "widgetAppearance"
    static var current: WidgetSnapshot.Style {
        let d = UserDefaults.standard
        // A solid background by default: macOS's own (Liquid Glass) widget background went pale and lost its text when
        // macOS dimmed the desktop or switched spaces. Devtop's colourful or neutral backdrop is a choice.
        let backdrop = d.string(forKey: backdropKey) ?? "solid"
        let appearance = d.object(forKey: matchKey) as? Bool ?? true ? d.string(forKey: "appearance") ?? "system" : d.string(forKey: appearanceKey) ?? "system"
        // The glow for the mode the widgets show (a widget following the system uses the Mac's current mode).
        let dark = appearance == "dark" || (appearance == "system" && NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        // Devtop's window has no glass or glows any more; a widget that picks its colourful backdrop gets the default glow.
        return .init(appearance: appearance, backdrop: backdrop, glow: dark ? 0 : 0.6, frost: 0)
    }
}

extension WidgetFeed {
    /// Back on a space (from a full-screen app, say), macOS redraws the desktop's widgets and may drop the first
    /// request; asking again a moment later brings them back promptly.
    @MainActor private static var watching = false
    static func watchSpaces() {
        guard !watching else { return }
        watching = true
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            for delay in [1.0, 3.0] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { WidgetCenter.shared.reloadAllTimelines() } }
        }
    }
}
