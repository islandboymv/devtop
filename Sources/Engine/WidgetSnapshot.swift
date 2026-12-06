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
        public init(project: String, framework: String, port: UInt16, exposed: Bool, icon: String? = nil, since: Date? = nil, cpu: Double = 0, memory: UInt64 = 0) {
            self.project = project; self.framework = framework; self.port = port; self.exposed = exposed; self.icon = icon; self.since = since
            self.cpu = cpu; self.memory = memory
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
    /// How the widgets look: Devtop's own settings, or the widget settings when "Match Devtop" is off.
    public struct Style: Codable, Sendable, Equatable {
        /// "system", "light" or "dark".
        public var appearance: String
        /// "colourful", "neutral" or "system" (macOS's own widget background).
        public var backdrop: String
        /// How strong the colourful glows are (0…1) and how frosted the glass is (0…1), as in Devtop.
        public var glow: Double, frost: Double
        public init(appearance: String = "system", backdrop: String = "colourful", glow: Double = 0.6, frost: Double = 0) {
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
    public init(date: Date, cpu: Double, memoryUsed: UInt64, memoryTotal: UInt64, pressure: Int, servers: [Server], projects: [Project], alerts: [String], agents: [Agent] = []) {
        self.date = date; self.cpu = cpu; self.memoryUsed = memoryUsed; self.memoryTotal = memoryTotal; self.pressure = pressure
        self.servers = servers; self.projects = projects; self.alerts = alerts; self.agents = agents
    }
    /// The same file for the app and the sandboxed widget. Inside the sandbox NSHomeDirectory() is the widget's own
    /// container, so the real home folder comes from the user database.
    public static var file: String {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return home + "/Library/Application Support/Devtop/widget.json"
    }
    /// Logos for the widgets, drawn by the app (the widget has no copy of them) and saved as small PNGs.
    public static var iconFolder: String { (file as NSString).deletingLastPathComponent + "/widget-icons" }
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
