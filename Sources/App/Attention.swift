import AppKit
import Engine
import SwiftUI

/// Saves a project's uncommitted work as a git checkpoint (see `Checkpoint`), and remembers when, so the reminder rests.
@MainActor final class CheckpointStore: ObservableObject {
    static let shared = CheckpointStore()
    @Published private(set) var saving: String?
    private var saved: [String: Double] { UserDefaults.standard.dictionary(forKey: "checkpointsSaved") as? [String: Double] ?? [:] }
    func last(_ root: String) -> Date? { saved[root].map(Date.init(timeIntervalSince1970:)) }

    func save(_ root: String, model: Model) {
        guard saving == nil else { return }
        saving = root
        Task {
            let r: Result<Checkpoint.Saved, Error> = Demo.on
                ? .success(Checkpoint.Saved(ref: Checkpoint.prefix + "main/demo", commit: "3f2a9c1d0b7e", date: Date(), files: 42))
                : await Task.detached { Result { try Checkpoint.save(root, message: "Checkpoint from Devtop") } }.value
            saving = nil
            let a = NSAlert()
            switch r {
            case .success(let s):
                var d = saved; d[root] = s.date.timeIntervalSince1970; UserDefaults.standard.set(d, forKey: "checkpointsSaved")
                a.messageText = "Saved a checkpoint of \(s.files) file\(s.files == 1 ? "" : "s")"
                a.informativeText = "Your files, the staging area and \(Git.branch(root) ?? "the branch") are unchanged; the copy stays on this Mac and is never pushed. To put these files back later, run this in \(ProjectName.short(root)):\n\n\(s.restoreCommand)"
                a.addButton(withTitle: "OK"); a.addButton(withTitle: "Copy Command")
                if a.runModal() == .alertSecondButtonReturn { Format.copy(s.restoreCommand) }
            case .failure(let e):
                a.messageText = "The checkpoint wasn't saved"; a.informativeText = e.localizedDescription
                a.runModal()
            }
            model.git.refresh([root])
        }
    }
}

/// Notes on Overview that come from projects rather than processes: ports two saved projects share, and a pile of
/// uncommitted work. Each comes with the action that settles it.
struct ProjectNote: Identifiable {
    let id: String, symbol: String, tone: Tone, title: String, help: String
    let action: (symbol: String, help: String, run: () -> Void)?
}

@MainActor enum ProjectNotes {
    static func all(_ model: Model) -> [ProjectNote] {
        let procs = model.live.snapshot?.procs ?? []
        var out: [ProjectNote] = []
        let stacks = model.stacks.stacks
        for c in SavedPorts.clashes(stacks) {
            let names = c.owners.map { ProjectName.short($0.root) }
            // Move the one that isn't running; with none running, the later one.
            let running = Set(procs.filter { $0.listeners.contains { $0.port == c.port } }.compactMap(\.projectRoot))
            let mover = c.owners.last { o in !running.contains { $0 == o.root || $0.hasPrefix(o.root + "/") } }
            let action = mover.flatMap { o -> (String, String, () -> Void)? in
                guard let st = stacks.first(where: { $0.root == o.root }), let part = st.parts.first(where: { $0.name == o.part }) else { return nil }
                return ("arrow.right.arrow.left", "Move \(ProjectName.short(o.root)) › \(o.part) to a free port",
                        { model.stacks.useAnotherPort(st, part, taken: model.takenPorts, registry: model.registry) })
            }
            out.append(ProjectNote(id: "clash:\(c.port)", symbol: "rectangle.2.swap", tone: .warning,
                                   title: "\(names.joined(separator: " and ")) both start on port \(c.port)",
                                   help: "They can't run at the same time: the second one to start finds the port taken.", action: action))
        }
        let roots = Set(procs.compactMap(\.projectRoot))
        for root in roots.sorted() {
            guard let g = model.git.info[root], g.own, Checkpoint.worthSaving(g, since: CheckpointStore.shared.last(root)) else { continue }
            let n = g.changed + g.untracked
            out.append(ProjectNote(id: "dirty:\(root)", symbol: "tray.and.arrow.down", tone: .info,
                                   title: "\(n) uncommitted changes in \(ProjectName.short(root)) on \(g.branch)",
                                   help: "A checkpoint keeps a copy of them in git without committing, staging or switching anything.",
                                   action: ("tray.and.arrow.down", "Save a checkpoint", { CheckpointStore.shared.save(root, model: model) })))
        }
        return out
    }
}
