import Engine
import Foundation

/// What is worth knowing about network traffic right now. Pure, so it is easy to test.
enum NetworkAnalysis {
    typealias Note = ProjectAnalysis.Note

    /// - Parameter label: the name to show for a process (Devtop's own label, since nettop cuts names short).
    static func notes(_ rates: [NetRate], label: (NetRate) -> String) -> [Note] {
        var out: [Note] = []
        let mb = 1_048_576.0
        // A big upload is the one most worth noticing: a sync, a backup, or something sending more than expected.
        for r in rates.filter({ $0.up >= mb }).sorted(by: { $0.up > $1.up }).prefix(2) {
            out.append(Note(tone: .warning, icon: "arrow.up.circle", text: "\(label(r)) is uploading \(Format.rate(r.up))"))
        }
        if let d = rates.max(by: { $0.down < $1.down }), d.down >= 512 * 1024 {
            out.append(Note(tone: .info, icon: "arrow.down.circle", text: "\(label(d)) is downloading \(Format.rate(d.down))"))
        }
        if out.isEmpty {
            let total = rates.reduce(0) { $0 + $1.down + $1.up }
            out.append(Note(tone: .good, icon: "checkmark.circle", text: total < 100 * 1024 ? "Quiet: nothing is moving more than 100 KB/s" : "Nothing unusual: no big uploads or downloads"))
        }
        return out
    }
}
