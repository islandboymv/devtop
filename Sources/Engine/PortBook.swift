import Foundation

/// A port given out that isn't a saved project's part: a database, a tool, a project Devtop doesn't run. `locked` ones
/// are written down somewhere Devtop can't change (a sign-in provider's redirect address, say), so nothing moves them.
public struct ReservedPort: Codable, Hashable, Sendable, Identifiable {
    public var port: UInt16
    public var owner: String
    /// Folder names that may use it; empty for a service every project shares.
    public var projects: [String]
    public var note: String
    public var group: String?
    public var locked: Bool?
    public var id: String { "\(port) \(owner)" }
    public var isLocked: Bool { locked == true }
    public init(port: UInt16, owner: String, projects: [String] = [], note: String = "", group: String? = nil, locked: Bool = false) {
        self.port = port; self.owner = owner; self.projects = projects; self.note = note; self.group = group; self.locked = locked ? true : nil
    }
}

/// What Devtop's own port list holds beside the saved projects: reserved ports and the ranges new ports come from.
public struct PortBook: Codable, Hashable, Sendable {
    public struct Span: Codable, Hashable, Sendable {
        public var from: UInt16, to: UInt16, use: String
        public init(from: UInt16, to: UInt16, use: String) { self.from = from; self.to = to; self.use = use }
    }
    public var reserved: [ReservedPort] = []
    public var ranges: [Span] = []
    /// Ports that come and go by design (Vite counts up from 5173), never called unregistered.
    public var passing: [Span] = []
    /// The folder projects live in.
    public var folder: String?
    public init() {}

    /// Everything a PORTS.md says that the saved projects don't say already. Rows under a heading that calls them
    /// frozen, fixed or locked come in locked, also when a saved project has the port.
    public init(importing r: PortRegistry, stacks: [Stack]) {
        let words = ["frozen", "fixed", "locked", "never move"]
        for e in r.all {
            // A port a sign-in provider sends people back to breaks when it moves, whatever its heading calls it.
            let locked = words.contains(where: e.group.lowercased().contains) || (e.service == "frontend" && Insights.signIn(e.group))
            let saved = stacks.contains { s in PortBook.same(e.projects, s) && s.parts.contains { $0.ports.contains(e.port) } }
            if saved && !locked { continue }
            reserved.append(ReservedPort(port: e.port, owner: e.owner, projects: e.projects, note: e.service == e.owner ? "" : e.service, group: e.group.isEmpty ? nil : e.group, locked: locked))
        }
        ranges = r.ranges.map { Span(from: $0.ports.lowerBound, to: $0.ports.upperBound, use: $0.use) }
        passing = r.passing.map { Span(from: $0.lowerBound, to: $0.upperBound, use: "") }
        folder = r.scope
    }

    public struct Conflict: Equatable, Sendable {
        public let port: UInt16
        public let kept: String
        public let incoming: String

        public var message: String {
            "\(port) stays with \(kept). The imported list gives it to \(incoming)."
        }
    }

    /// Adds another book's ports, keeping what is here where both have one. Returns the ports whose owner here isn't
    /// among the owners the other book gives. A port the other book lists twice, and this one not at all, isn't one.
    @discardableResult public mutating func merge(_ b: PortBook) -> [Conflict] {
        let mine = Dictionary(reserved.map { ($0.port, $0.owner) }, uniquingKeysWith: { a, _ in a })
        var conflicts: [Conflict] = []
        for e in b.reserved {
            if let kept = mine[e.port] {
                if !b.reserved.contains(where: { $0.port == e.port && $0.owner == kept }) {
                    conflicts.append(Conflict(port: e.port, kept: kept, incoming: e.owner))
                }
            } else if !reserved.contains(where: { $0.port == e.port }) { reserved.append(e) }
        }
        if ranges.isEmpty { ranges = b.ranges }
        if passing.isEmpty { passing = b.passing }
        folder = folder ?? b.folder
        return conflicts
    }

    /// Whether names a list uses for a project mean this saved one: its folder, or the one around it.
    static func same(_ names: [String], _ s: Stack) -> Bool {
        let own = Set((s.root as NSString).pathComponents.suffix(2).map { $0.lowercased() })
        return names.contains { own.contains($0.lowercased()) }
    }
}

/// Where the book is kept: beside the saved projects, so a test or a sample copy has its own.
public enum PortBookFile {
    public static var path: String { (StackFile.path as NSString).deletingLastPathComponent + "/ports.json" }
    /// The `portsRegistry` setting when Devtop keeps the list although a PORTS.md exists somewhere it would look.
    public static let own = "devtop"
    /// Which file is there, so a change by the command line or an agent shows in the app.
    public static var stamp: Date? { (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date }
    public static func load() -> PortBook {
        FileManager.default.contents(atPath: path).flatMap { try? JSONDecoder().decode(PortBook.self, from: $0) } ?? PortBook()
    }
    /// Check the owners inside the same lock that protects the update.
    public static func merge(_ incoming: PortBook) -> (book: PortBook, conflicts: [PortBook.Conflict]) {
        var conflicts: [PortBook.Conflict] = []
        let book = update { conflicts = $0.merge(incoming) }
        return (book, conflicts)
    }

    /// Changes the book as it is on disk now, under a lock, as StackFile does.
    @discardableResult public static func update(_ change: (inout PortBook) -> Void) -> PortBook {
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = Foundation.open(path + ".lock", O_CREAT | O_RDWR, 0o600)
        if fd >= 0 { flock(fd, LOCK_EX) }
        defer { if fd >= 0 { flock(fd, LOCK_UN); close(fd) } }
        var b = load()
        change(&b)
        b.reserved.sort { ($0.port, $0.owner) < ($1.port, $1.owner) }
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let d = try? e.encode(b) { try? d.write(to: URL(fileURLWithPath: path), options: .atomic); chmod(path, 0o600) }
        return b
    }
}

extension DevtopTools {
    static func portTools(_ env: Env) -> [MCPTool] {
        [
            MCPTool("port_registry", "Every port given out on this Mac, running or not: saved projects' parts, reserved ports (databases, tools, sign-in servers) and the ranges new ports come from. Locked ports must never be moved. Look here instead of in a PORTS.md when Devtop keeps the list.",
                    properties: ["project": ["type": "string", "description": "Only this project's ports."]]) { a in portList(a.string("project"), env) },
            MCPTool("reserve_port", "Keep a port for something that isn't a part of a saved project (a database, a container's host port, a test server), so it is never given to another. A project's own servers need no reservation: save them with add_project or update_project. Call free_port first.",
                    changes: true, properties: ["port": ["type": "integer", "description": "The port to keep, usually from free_port."], "owner": ["type": "string", "description": "The project's folder name, or what uses it when every project shares it (MySQL)."],
                                                "note": ["type": "string", "description": "What runs there."],
                                                "shared": ["type": "boolean", "description": "True when it belongs to no single project."],
                                                "locked": ["type": "boolean", "description": "True when the port is written down somewhere else and must never change."]], required: ["port", "owner"]) { a in try reserve(a, env) },
            MCPTool("release_port", "Give back a port kept with reserve_port, so it can be given out again. A locked one is refused: the developer unlocks it in Devtop.",
                    changes: true, properties: ["port": ["type": "integer", "description": "The reserved port, as port_registry lists it."]], required: ["port"]) { a in try release(a, env) },
        ]
    }

    static func portList(_ project: String?, _ env: Env) -> String {
        guard let r = env.registry() else { return "There is no port list." }
        var all = r.all.sorted { $0.port < $1.port }
        if let p = project?.lowercased() { all = all.filter { $0.projects.contains { $0.lowercased() == p } } }
        var out = all.map { e in ":\(e.port) \(e.owner)\(e.service.isEmpty || e.service == e.owner ? "" : " · \(e.service)")\(r.locked.contains(e.port) ? " · locked" : "")" }
        if out.isEmpty { out = ["No ports\(project.map { " for \($0)" } ?? "") yet."] }
        if project == nil, !r.ranges.isEmpty { out += ["", "New ports come from:"] + r.ranges.map { "\($0.ports.lowerBound)-\($0.ports.upperBound) \($0.use)" } }
        return out.joined(separator: "\n")
    }

    private static func ownList(_ env: Env) throws -> PortRegistry {
        guard let r = env.registry(), r.own else { throw ToolFailure("The developer keeps the port list in a PORTS.md, which Devtop only reads. Add the row there.") }
        return r
    }
    static func reserve(_ a: [String: Any], _ env: Env) throws -> String {
        let r = try ownList(env)
        guard let port = a.int("port").flatMap(UInt16.init(exactly:)), port >= 1 else { throw ToolFailure("Give a port number.") }
        guard let owner = a.string("owner")?.trimmingCharacters(in: .whitespacesAndNewlines), !owner.isEmpty else { throw ToolFailure("Say whose port it is (owner).") }
        if let has = r.owner(port) { throw ToolFailure(":\(port) is \(has)'s already. Call free_port for one that is free.") }
        PortBookFile.update { $0.reserved.append(ReservedPort(port: port, owner: owner, projects: a.bool("shared") ? [] : [owner], note: a.string("note") ?? "", locked: a.bool("locked"))) }
        return "Reserved :\(port) for \(owner)."
    }
    static func release(_ a: [String: Any], _ env: Env) throws -> String {
        _ = try ownList(env)
        guard let port = a.int("port").flatMap(UInt16.init(exactly:)) else { throw ToolFailure("Give a port number.") }
        let have = PortBookFile.load().reserved.filter { $0.port == port }
        guard let e = have.first else { throw ToolFailure(":\(port) isn't reserved. A saved project's port is changed with update_project.") }
        guard !have.contains(where: \.isLocked) else { throw ToolFailure(":\(port) is locked. The developer can unlock it in Devtop, on Servers under Port registry.") }
        PortBookFile.update { $0.reserved.removeAll { $0.port == port } }
        return "Released :\(port), which was \(e.owner)'s."
    }
}
