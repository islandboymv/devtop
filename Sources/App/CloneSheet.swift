import SwiftUI
import Engine

/// A "Run with Devtop" link that arrived: the repository it names, or why it can't be used.
struct CloneRequest: Identifiable {
    let id = UUID()
    let result: Result<RepoLink.Repo, RepoLink.Problem>
}

/// Asks before cloning what a "Run with Devtop" button sent. Any web page can open the link, so nothing happens until
/// the person clicks Clone and Add; then the project is added the way Add Project adds a folder, and isn't started.
struct CloneSheet: View {
    @ObservedObject var model: Model
    let request: CloneRequest
    @Environment(\.dismiss) private var dismiss
    @State private var parent = ""
    @State private var working = false
    @State private var problem: String?
    @State private var cancel = GitCancel()

    private var repo: RepoLink.Repo? { if case .success(let r) = request.result { r } else { nil } }
    private var target: RepoLink.Target? { repo.map { RepoLink.target(for: $0, in: parent) } }
    private var folder: String? {
        switch target { case .new(let p), .existing(let p): p; case nil: nil }
    }
    private var reason: String { if case .failure(let p) = request.result { p.message } else { "" } }
    private var existing: Bool { if case .existing = target { true } else { false } }

    var body: some View {
        if let repo { ask(repo) } else { refused }
    }

    private func ask(_ repo: RepoLink.Repo) -> some View {
        SheetFrame(title: existing ? "Add \(repo.name)?" : "Clone and Add \(repo.name)?", symbol: "square.and.arrow.down.on.square",
                   subtitle: existing ? "This folder is already a clone of the repository, so Devtop uses it as it is." :
                       "A Run with Devtop link asked for this repository. Devtop clones it with your git, then shows the parts it found for you to check and save. Nothing runs until you press Start.") {
            VStack(alignment: .leading, spacing: 12) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text("Repository").foregroundStyle(.secondary)
                        Button(repo.display) { if let u = URL(string: repo.webURL) { NSWorkspace.shared.open(u) } }
                            .linkAction().help("Open the repository's page to look at it first")
                    }
                    GridRow {
                        Text("Folder").foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Text(((folder ?? "") as NSString).abbreviatingWithTildeInPath).font(.callout.monospaced())
                                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                            Button("Change…") { choose() }.linkAction().disabled(working)
                        }
                    }
                }
                if working {
                    HStack(spacing: 8) { Spinner(); Text("Cloning \(repo.display)…").foregroundStyle(.secondary) }
                }
                if let problem {
                    Notice(symbol: "exclamationmark.triangle.fill", tone: .critical, title: "It couldn't be cloned", text: problem)
                }
            }
            .frame(width: 460, alignment: .leading)
        } footer: {
            Button("Cancel") { cancel.cancel(); dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
            Button(existing ? "Add" : working ? "Cloning…" : "Clone and Add") { go(repo) }
                .primaryAction().keyboardShortcut(.defaultAction).disabled(working || folder == nil)
        }
        .onAppear { if parent.isEmpty { parent = model.registry?.scope ?? NSHomeDirectory() + "/dev" } }
    }

    private var refused: some View {
        SheetFrame(title: "This link can't be used", symbol: "exclamationmark.triangle") {
            Notice(symbol: "xmark.octagon.fill", tone: .critical, title: "Nothing was cloned",
                   text: reason)
                .frame(width: 460, alignment: .leading)
        } footer: {
            Button("OK") { dismiss() }.primaryAction().keyboardShortcut(.defaultAction)
        }
    }

    private func choose() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Choose"; p.message = "Choose the folder to clone into. The repository gets its own folder inside it."
        p.directoryURL = URL(fileURLWithPath: parent)
        if p.runModal() == .OK, let u = p.url { parent = u.standardizedFileURL.path; problem = nil }
    }

    private func go(_ repo: RepoLink.Repo) {
        guard let target else { return }
        switch target {
        case .existing(let root): add(root)
        case .new(let root):
            working = true; problem = nil
            let cancel = cancel
            Task.detached {
                let r = RepoLink.clone(repo, into: root, cancel: cancel)
                await MainActor.run {
                    working = false
                    if r.ok { add(root) } else if !cancel.cancelled { problem = r.message }
                }
            }
        }
    }

    /// Opens a saved project's page; otherwise the project editor, as Add Project does, to check before saving.
    private func add(_ root: String) {
        dismiss()
        if model.stacks.stacks.contains(where: { $0.root == root }) { model.openProject(root); return }
        let parts = StackSuggest.parts(root: root, registry: model.registry, taken: model.takenPorts)
        let stack = Stack(root: root, parts: parts.isEmpty ? [StackPart(name: "web", command: "")] : parts)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.show(.projects); model.stackRequest = stack }
    }
}
