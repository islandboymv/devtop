import Engine
import Foundation

/// Carries data and settings over from the app's earlier name ("Activity Monitor Plus"), once.
enum Migration {
    static let oldDomain = "local.activity-monitor-plus"
    static func run() {
        Paths.migrate()
        let d = UserDefaults.standard
        guard !d.bool(forKey: "migratedFromAMP"), let old = d.persistentDomain(forName: oldDomain) else { return }
        for k in ["interval", "menuBar", "notify", "appearance", "editor", "terminal", "portsRegistry", "dismissed", "watched", "section", "hotKey"]
        where d.object(forKey: k) == nil { if let v = old[k] { d.set(v, forKey: k) } }
        d.set(true, forKey: "migratedFromAMP")
    }
}
