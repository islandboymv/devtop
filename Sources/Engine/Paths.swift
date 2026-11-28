import Foundation

/// Where Devtop keeps its files. Everything stays on this Mac.
public enum Paths {
    public static let name = "Devtop"
    public static var support = NSHomeDirectory() + "/Library/Application Support/Devtop"
    public static var logs = NSHomeDirectory() + "/Library/Logs/Devtop"
    /// The default port registry locations, tried in order when none is chosen in Settings.
    public static var registryCandidates: [String] {
        let h = NSHomeDirectory()
        return [h + "/.config/devtop/PORTS.md", h + "/dev/PORTS.md", h + "/Developer/PORTS.md", h + "/Projects/PORTS.md"]
    }
    public static var defaultRegistry: String? { registryCandidates.first { FileManager.default.fileExists(atPath: $0) } }

    /// Moves data from the app's earlier name, once.
    public static func migrate() {
        let fm = FileManager.default, h = NSHomeDirectory()
        for (old, new) in [(h + "/Library/Application Support/ActivityMonitorPlus", support), (h + "/Library/Logs/ActivityMonitorPlus", logs)]
        where fm.fileExists(atPath: old) && !fm.fileExists(atPath: new) {
            try? fm.moveItem(atPath: old, toPath: new)
        }
    }
}
