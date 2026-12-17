import Foundation

/// Devtop's settings in one file, to move to another Mac or keep: projects' stacks, local domains, scheduled tasks and
/// preferences. Paths under the home folder are kept as ~/ so they fit another user's Mac. Left out on purpose: logs,
/// history, caught mail and dumps, agent fix runs (they hold .env copies), HTTPS keys, and anything tied to this Mac or
/// an account, such as a public tunnel's ID.
public struct SettingsBackup: Codable, Sendable {
    public var format = 1
    public var made: Date
    public var version: String
    public var stacks: [Stack]
    public var routes: [DomainRoute]
    public var tasks: [ScheduledTask]
    /// Reserved ports and ranges; nil in a backup made before Devtop kept them.
    public var ports: PortBook?
    /// Preferences as an XML property list.
    public var preferences: String

    public init(made: Date = Date(), version: String, stacks: [Stack], routes: [DomainRoute], tasks: [ScheduledTask], ports: PortBook? = nil, preferences: [String: Any]) {
        self.ports = ports
        self.made = made; self.version = version; self.stacks = stacks; self.routes = routes; self.tasks = tasks
        let kept = preferences.filter { Self.keeps($0.key) }
        self.preferences = (try? PropertyListSerialization.data(fromPropertyList: kept, format: .xml, options: 0)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// Preferences worth carrying: not the system's own (window sizes, update checks), not what describes this Mac's
    /// state or an account.
    public static func keeps(_ key: String) -> Bool {
        let skip = ["NS", "SU", "com_apple", "Apple", "WebKit", "demo", "gettingStarted"] // the Getting started card is about this Mac
        let exact: Set<String> = ["lastSession", "lastRunVersion", "diskFreeByDay", "cleanupRemindedAt", "askedNotify", "welcomed", "migratedFromAMP",
                                  "permanentTunnelID", "permanentDomain", "permanentLinks", "ngrokDomain", "section", "shareWarned"]
        return !skip.contains { key.hasPrefix($0) } && !exact.contains(key)
    }

    public var preferenceValues: [String: Any] {
        guard let d = preferences.data(using: .utf8), !d.isEmpty else { return [:] }
        return (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any] ?? [:]
    }

    /// The file's text: JSON with the home folder written as ~/.
    public func encoded(home: String = NSHomeDirectory()) throws -> Data {
        let e = JSONEncoder.devtop
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let text = String(decoding: try e.encode(self), as: UTF8.self)
        return Data(text.replacingOccurrences(of: home + "/", with: "~/").utf8)
    }
    public static func decode(_ data: Data, home: String = NSHomeDirectory()) throws -> SettingsBackup {
        let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "~/", with: home + "/")
        let b = try JSONDecoder.devtop.decode(SettingsBackup.self, from: Data(text.utf8))
        guard b.format <= 1 else { throw BackupError.newer }
        return b
    }
    public enum BackupError: LocalizedError {
        case newer
        public var errorDescription: String? { "This backup comes from a newer Devtop. Update Devtop, then restore it." }
    }

    /// What restoring would do, against what is here now.
    public struct Plan: Sendable {
        public var newStacks: [Stack], changedStacks: [Stack], missingFolders: [String]
        public var newRoutes: [DomainRoute], changedRoutes: [DomainRoute]
        public var newTasks: [ScheduledTask]
        public var preferences: Int
        public var isEmpty: Bool { newStacks.isEmpty && changedStacks.isEmpty && newRoutes.isEmpty && changedRoutes.isEmpty && newTasks.isEmpty && preferences == 0 }
    }
    public func plan(stacks have: [Stack], routes haveRoutes: [DomainRoute], tasks haveTasks: [ScheduledTask]) -> Plan {
        let byRoot = Dictionary(have.map { ($0.root, $0) }, uniquingKeysWith: { a, _ in a })
        let byDomain = Dictionary(haveRoutes.map { ($0.domain, $0) }, uniquingKeysWith: { a, _ in a })
        return Plan(
            newStacks: stacks.filter { byRoot[$0.root] == nil },
            changedStacks: stacks.filter { s in byRoot[s.root].map { $0.parts != s.parts } ?? false },
            missingFolders: stacks.map(\.root).filter { !FileManager.default.fileExists(atPath: $0) },
            newRoutes: routes.filter { byDomain[$0.domain] == nil },
            changedRoutes: routes.filter { r in byDomain[r.domain].map { $0.target != r.target || $0.paths != r.paths || $0.tls != r.tls || $0.enabled != r.enabled } ?? false },
            newTasks: tasks.filter { t in !haveTasks.contains { $0.id == t.id || ($0.root == t.root && $0.command == t.command) } },
            preferences: preferenceValues.count)
    }

    /// Where automatic copies go before a restore.
    public static var folder: String { Paths.support + "/Backups" }
    public static func fileName(_ d: Date = Date()) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HHmm"; f.locale = Locale(identifier: "en_US_POSIX")
        return "Devtop Settings \(f.string(from: d)).devtop"
    }
}
