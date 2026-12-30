import Foundation

/// What Devtop's widgets show. The app writes it every few seconds; the widget extension, which is sandboxed and
/// can read only this one file, shows the latest copy. Widgets aren't live (macOS refreshes them every few minutes,
/// more often while Devtop is the active app), so each one says when its figures are from.
public struct WidgetSnapshot: Codable, Sendable, Equatable {
    public struct Server: Codable, Sendable, Equatable {
        public var project: String, framework: String, port: UInt16, exposed: Bool
        /// The framework's logo, a PNG Devtop saved beside this file (see `iconFolder`).
        public var icon: String?
        /// When it started, for "up 2h", and what it uses.
        public var since: Date?
        public var cpu: Double = 0, memory: UInt64 = 0
        /// Its local address, when it has one: shop.test.
        public var host: String?
        public init(project: String, framework: String, port: UInt16, exposed: Bool, icon: String? = nil, since: Date? = nil, cpu: Double = 0, memory: UInt64 = 0, host: String? = nil) {
            self.project = project; self.framework = framework; self.port = port; self.exposed = exposed; self.icon = icon; self.since = since
            self.cpu = cpu; self.memory = memory; self.host = host
        }
    }
    public struct Project: Codable, Sendable, Equatable {
        public var name: String, cpu: Double, memory: UInt64, branch: String?, changed: Int
        /// Commits not pushed, the ports its servers listen on, its framework and logo.
        public var ahead: Int = 0, ports: [UInt16] = []
        public var framework: String?, icon: String?
        public init(name: String, cpu: Double, memory: UInt64, branch: String?, changed: Int, ahead: Int = 0, ports: [UInt16] = [], framework: String? = nil, icon: String? = nil) {
            self.name = name; self.cpu = cpu; self.memory = memory; self.branch = branch; self.changed = changed; self.ahead = ahead; self.ports = ports
            self.framework = framework; self.icon = icon
        }
    }
    /// A database or service with no project of its own: PostgreSQL, Redis, nginx, Ollama.
    public struct Service: Codable, Sendable, Equatable {
        public var name: String, port: UInt16, icon: String?
        public init(name: String, port: UInt16, icon: String? = nil) { self.name = name; self.port = port; self.icon = icon }
    }
    public struct Agent: Codable, Sendable, Equatable {
        public var tool: String, project: String, working: Bool, since: Date, started: Int
        public init(tool: String, project: String, working: Bool, since: Date, started: Int) {
            self.tool = tool; self.project = project; self.working = working; self.since = since; self.started = started
        }
    }
    /// A saved project, running or not: pinned ones first, then the running ones, as in the menu bar.
    public struct Saved: Codable, Sendable, Equatable {
        public enum State: String, Codable, Sendable { case stopped, starting, part, running, failing }
        public var name: String, root: String, state: State
        /// What to say about it: "Crashed", "500 error", "1 of 2 running".
        public var note: String
        /// Where it opens: "shop.test" or ":4000".
        public var address: String?, icon: String?, memory: UInt64
        public init(name: String, root: String, state: State, note: String, address: String? = nil, icon: String? = nil, memory: UInt64 = 0) {
            self.name = name; self.root = root; self.state = state; self.note = note; self.address = address; self.icon = icon; self.memory = memory
        }
        public var up: Bool { state != .stopped && state != .starting }
    }
    public struct Mail: Codable, Sendable, Equatable {
        public var from: String, subject: String, date: Date, unread: Bool
        public init(from: String, subject: String, date: Date, unread: Bool) {
            // "Shop <orders@example.com>" is Shop.
            let name = from.prefix { $0 != "<" }.trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            self.from = name.isEmpty ? from.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")) : name; self.subject = subject; self.date = date; self.unread = unread }
    }
    /// A workflow's newest run on the branch you're on.
    public struct Build: Codable, Sendable, Equatable {
        public enum State: String, Codable, Sendable { case failed, running, passed, other }
        public var project: String, root: String, workflow: String, branch: String, state: State, date: Date
        public init(project: String, root: String, workflow: String, branch: String, state: State, date: Date) {
            self.project = project; self.root = root; self.workflow = workflow; self.branch = branch; self.state = state; self.date = date
        }
    }
    /// An address anyone can open.
    public struct PublicLink: Codable, Sendable, Equatable {
        public var host: String, name: String, port: UInt16, permanent: Bool, live: Bool
        public init(host: String, name: String, port: UInt16, permanent: Bool, live: Bool) { self.host = host; self.name = name; self.port = port; self.permanent = permanent; self.live = live }
    }
    /// A project with work only this Mac has.
    public struct Unsaved: Codable, Sendable, Equatable {
        public var name: String, root: String, branch: String, changed: Int, ahead: Int
        public init(name: String, root: String, branch: String, changed: Int, ahead: Int) { self.name = name; self.root = root; self.branch = branch; self.changed = changed; self.ahead = ahead }
    }
    /// How the widgets look: Devtop's own settings, or the widget settings when "Match Devtop" is off.
    public struct Style: Codable, Sendable, Equatable {
        /// "system", "light" or "dark".
        public var appearance: String
        /// "colourful", "neutral" or "system" (macOS's own widget background).
        public var backdrop: String
        /// How strong the colourful glows are (0…1) and how frosted the glass is (0…1), as in Devtop.
        public var glow: Double, frost: Double
        public init(appearance: String = "system", backdrop: String = "solid", glow: Double = 0, frost: Double = 0) {
            self.appearance = appearance; self.backdrop = backdrop; self.glow = glow; self.frost = frost
        }
    }
    public var date: Date
    public var style: Style = Style()
    public var cpu: Double, memoryUsed: UInt64, memoryTotal: UInt64, pressure: Int
    /// Network now (bytes a second) and the startup disk, as on Overview.
    public var down: Double = 0, up: Double = 0, diskUsed: UInt64 = 0, diskTotal: UInt64 = 0
    public var servers: [Server], projects: [Project], alerts: [String]
    public var agents: [Agent] = []
    public var services: [Service] = []
    /// Optional, so a file written by an earlier Devtop can still be read; nil also when that part of Devtop is off.
    public var saved: [Saved]?, savedCount: Int?, savedUp: Int?
    public var mail: [Mail]?, unread: Int?
    public var builds: [Build]?
    public var links: [PublicLink]?
    /// nil until the folders were read, so a widget never says all is saved before anyone looked.
    public var unsaved: [Unsaved]?, gitOff: Bool?
    /// The key the widgets' Start, Stop and Open buttons add to their links (see LinkKey). Only programs on this Mac
    /// can read this file; a web page can't.
    public var linkKey: String?
    public init(date: Date, cpu: Double, memoryUsed: UInt64, memoryTotal: UInt64, pressure: Int, servers: [Server], projects: [Project], alerts: [String], agents: [Agent] = []) {
        self.date = date; self.cpu = cpu; self.memoryUsed = memoryUsed; self.memoryTotal = memoryTotal; self.pressure = pressure
        self.servers = servers; self.projects = projects; self.alerts = alerts; self.agents = agents
    }
    /// The same file for the app and the sandboxed widget. Inside the sandbox NSHomeDirectory() is the widget's own
    /// container, so the real home folder comes from the user database.
    public static var file: String {
        // Checks and pictures keep theirs apart from yours.
        if let f = ProcessInfo.processInfo.environment["DEVTOP_WIDGET_FILE"] { return f }
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return home + "/Library/Application Support/Devtop/widget.json"
    }
    /// Logos for the widgets, drawn by the app (the widget has no copy of them) and saved as small PNGs.
    public static var iconFolder: String { (file as NSString).deletingLastPathComponent + "/widget-icons" }
    /// A logo's file, in its light or dark colours.
    public static func iconPath(_ name: String, dark: Bool) -> String { iconFolder + "/" + name + (dark ? "-dark" : "") + ".png" }
    public static func read() -> WidgetSnapshot? {
        guard let d = FileManager.default.contents(atPath: file) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return try? dec.decode(WidgetSnapshot.self, from: d)
    }
    public func write() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        guard let d = try? enc.encode(self) else { return }
        try? FileManager.default.createDirectory(atPath: (Self.file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? d.write(to: URL(fileURLWithPath: Self.file), options: .atomic)
    }
}
