import AppKit
import Engine
import Foundation
import WidgetKit

/// Keeps the widgets' file up to date: every 10 seconds at most, and asks macOS to redraw the widgets only when
/// what they show has changed (or once a minute for the CPU and memory figures).
@MainActor enum WidgetFeed {
    private static var lastWrite = Date.distantPast, lastReload = Date.distantPast
    private static var last: WidgetSnapshot?

    static func update(_ s: Snapshot, digest d: Digest, git: [String: GitInfo]) {
        // Demo mode leaves your widgets alone, unless asked to fill them for screenshots.
        guard !Demo.on || ProcessInfo.processInfo.environment["DEVTOP_DEMO_WIDGETS"] != nil else { return }
        let now = Date()
        guard now.timeIntervalSince(lastWrite) >= 10 else { return }
        lastWrite = now
        let servers = d.servers.filter { $0.proc.projectRoot != nil }.sorted { $0.port < $1.port }.prefix(8).map { v in
            let framework = Frameworks.of(v.proc)
            return WidgetSnapshot.Server(project: ((v.proc.projectRoot ?? "") as NSString).lastPathComponent,
                                         framework: framework?.title ?? v.proc.label, port: v.port, exposed: v.exposed,
                                         icon: saveIcon(v.proc, name: framework?.logo ?? framework?.name ?? v.proc.name),
                                         since: Date(timeIntervalSince1970: Double(v.proc.key.start) / 1e6),
                                         cpu: v.proc.cpu ?? 0, memory: v.proc.memory ?? 0)
        }
        // Databases and services: listening, with no project, and named (not macOS's own helpers).
        var seen = Set<String>()
        let services: [WidgetSnapshot.Service] = d.servers.filter { $0.proc.projectRoot == nil }.sorted { $0.port < $1.port }.compactMap { v in
            guard let f = Frameworks.of(v.proc), f.logo != nil || ["MySQL", "PostgreSQL", "Redis", "Mailpit", "nginx", "Ollama", "MongoDB"].contains(f.name), seen.insert(f.name).inserted else { return nil }
            return WidgetSnapshot.Service(name: f.name, port: v.port, icon: saveIcon(v.proc, name: f.logo ?? f.name))
        }
        let projects = d.projects.sorted { $0.cpu > $1.cpu }.prefix(8).map { u in
            // Only its servers' ports, not every socket a tool inside the project happens to hold.
            let own = d.servers.filter { $0.proc.projectRoot == u.root }
            let main = own.first?.proc ?? u.procs.max { ($0.memory ?? 0) < ($1.memory ?? 0) }
            let f = main.flatMap { Frameworks.of($0) } ?? Frameworks.project(u.root)
            return WidgetSnapshot.Project(name: u.name, cpu: u.cpu, memory: u.memory, branch: git[u.root]?.branch,
                                   changed: git[u.root].map { $0.changed + $0.untracked } ?? 0, ahead: git[u.root]?.ahead ?? 0,
                                   ports: Array(Set(own.map(\.port))).sorted(), framework: f?.title,
                                   icon: f == nil ? nil : main.flatMap { p in saveIcon(p, name: f?.logo ?? f?.name ?? p.name) }) // no framework, no logo: the folder symbol
        }
        let agents = d.agents.prefix(6).map { a in
            WidgetSnapshot.Agent(tool: a.tool, project: a.projectRoot.map { ($0 as NSString).lastPathComponent } ?? "No project",
                                 working: a.working, since: Date(timeIntervalSince1970: Double(a.proc.key.start) / 1e6), started: a.children.count)
        }
        var snap = WidgetSnapshot(date: now, cpu: s.system.cpu, memoryUsed: s.system.memoryUsed, memoryTotal: s.system.memoryTotal,
                                  pressure: s.system.pressure, servers: Array(servers), projects: Array(projects),
                                  alerts: d.insights.prefix(5).map(\.title), agents: Array(agents))
        snap.services = Array(services.prefix(6))
        snap.down = s.system.down; snap.up = s.system.up
        snap.diskTotal = s.system.diskTotal; snap.diskUsed = s.system.diskTotal - min(s.system.diskTotal, s.system.diskFree)
        var styled = snap
        styled.style = WidgetLook.current
        styled.write()
        let changed = last.map { $0.style != styled.style || $0.agents.map(\.working) != snap.agents.map(\.working) || $0.servers.map(\.port) != snap.servers.map(\.port) || $0.projects.map(\.name) != snap.projects.map(\.name) || $0.alerts != snap.alerts } ?? true
        last = styled
        if changed || now.timeIntervalSince(lastReload) >= 60 {
            lastReload = now
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// Saves the logo once per framework, at twice the size the widget draws it, so it stays sharp.
    private static var saved: Set<String> = []
    private static func saveIcon(_ p: Proc, name: String) -> String? {
        let file = name.lowercased().filter { $0.isLetter || $0.isNumber } + ".png"
        guard file.count > 4 else { return nil }
        if saved.contains(file) { return file }
        let path = WidgetSnapshot.iconFolder + "/" + file
        try? FileManager.default.createDirectory(atPath: WidgetSnapshot.iconFolder, withIntermediateDirectories: true)
        let image = Icons.icon(p, side: 32)
        guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return nil }
        try? png.write(to: URL(fileURLWithPath: path))
        saved.insert(file)
        return file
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
