import Engine
import Foundation

/// What is worth knowing about disk space a developer's tools use. Pure, so it is easy to test.
enum StorageAnalysis {
    typealias Note = ProjectAnalysis.Note
    private static let gb: UInt64 = 1_073_741_824

    static func notes(items: [StorageItem], cleanup: [CleanupItem]?, diskTotal: UInt64, diskFree: UInt64) -> [Note] {
        var out: [Note] = []
        if diskTotal > 0 {
            let share = Double(diskFree) / Double(diskTotal)
            if share < 0.1 {
                out.append(Note(tone: .critical, icon: "externaldrive.badge.exclamationmark", text: "Only \(Format.bytes(diskFree)) free (\(Int((share * 100).rounded()))%); builds and simulators can start failing"))
            } else if share < 0.2 {
                out.append(Note(tone: .warning, icon: "externaldrive", text: "\(Format.bytes(diskFree)) free (\(Int((share * 100).rounded()))%); worth clearing some space"))
            }
        }
        // "Safe to clean" has its own figure and list; it is a note only when space is short and that list is the answer.
        if let c = cleanup, !c.isEmpty, out.contains(where: { $0.tone == .critical || $0.tone == .warning }) {
            let total = c.compactMap(\.bytes).reduce(0, +)
            out.append(Note(tone: .info, icon: "sparkles", text: "\(total > 0 ? Format.bytes(total) : "Some space") can be freed safely: \(c.count) \(c.count == 1 ? "item" : "items") below"))
        }
        // The biggest cache, with the tool's own way to clear it.
        if let big = items.filter({ $0.kind == "Cache" }).max(by: { $0.bytes < $1.bytes }), big.bytes >= 5 * gb {
            out.append(Note(tone: .info, icon: "archivebox", text: "\(big.name): \(Format.bytes(big.bytes)). " + (big.hint.isEmpty ? "It is rebuilt when needed" : "Clear it with \(big.hint)"),
                            action: big.hint.isEmpty ? .reveal(big.path) : .copy(big.hint)))
        }
        // Dependencies installed in every project add up.
        let modules = items.filter { $0.kind == "Project" && $0.path.hasSuffix("/node_modules") }
        let modulesBytes = modules.reduce(0) { $0 + $1.bytes }
        if modules.count >= 3, modulesBytes >= 2 * gb {
            out.append(Note(tone: .neutral, icon: "shippingbox", text: "node_modules folders take \(Format.bytes(modulesBytes)) across \(modules.count) projects"))
        }
        if out.isEmpty { out.append(Note(tone: .good, icon: "checkmark.circle", text: "Plenty of space, and nothing large to clean")) }
        let rank: (Tone) -> Int = { [.critical: 0, .warning: 1][$0] ?? 2 }
        return out.enumerated().sorted { (rank($0.element.tone), $0.offset) < (rank($1.element.tone), $1.offset) }.map(\.element)
    }

    /// Paths a cleanup suggestion would move to the Bin, so the folder lists don't show them a second time.
    static func cleanupPaths(_ c: [CleanupItem]?) -> Set<String> {
        Set((c ?? []).compactMap { if case .trash(let p) = $0.action { return p } else { return nil } })
    }
}
