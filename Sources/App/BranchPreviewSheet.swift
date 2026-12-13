import AppKit
import Engine
import SwiftUI

/// Runs another branch of a project beside the one you're on: a worktree next to it, its own .env copy and ports,
/// and its own address, with packages installed and the servers started.
struct BranchPreviewSheet: View {
    let model: Model
    @ObservedObject var stacks: StackStore
    let root: String
    let stack: Stack?
    @Environment(\.dismiss) private var dismiss
    @State private var branches: [String] = []
    @State private var branch = ""
    @State private var newBranch = false
    @State private var source = 0 // 0 branch, 1 new branch, 2 pull request
    @State private var pulls: [BranchPreview.PullRequest]?
    @State private var pull: Int?
    @State private var copyDB = true
    @State private var dbs: [ProjectDB] = []
    @State private var steps: [NewProjectSheet.Step] = []
    @State private var problem: String?
    @State private var done: String?
    @State private var output = ""

    private var name: String { (root as NSString).lastPathComponent }
    private var baseDomain: String? { model.localDomains.routes(for: root).first?.domain }
    private var exists: Bool { !branch.isEmpty && FileManager.default.fileExists(atPath: BranchPreview.folder(root: root, branch: branch)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Preview a branch of \(name)").font(.title3.weight(.semibold))
            Text("Runs the branch beside the one you're on, in its own folder with its own ports, so you can compare them or check a pull request without stashing anything.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if steps.isEmpty { form } else { progress }
            HStack {
                if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color(nsColor: Tone.warning.color)).lineLimit(3) }
                Spacer()
                if done != nil {
                    Button("Open Its Page") { model.openProject(done!); dismiss() }.secondaryAction()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).primaryAction()
                } else {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction().disabled(!steps.isEmpty && problem == nil)
                    if steps.isEmpty { Button("Preview Branch") { Task { await run() } }.keyboardShortcut(.defaultAction).primaryAction().disabled(branch.isEmpty || exists) }
                }
            }
        }
        .padding(20).frame(width: 500)
        .task {
            let r = root
            branches = Demo.on ? ["feature/cart", "fix/login-redirect", "main"] : await Task.detached { BranchPreview.branches(r) }.value
            if branch.isEmpty { branch = branches.first ?? "" }
            dbs = Demo.on ? [ProjectDB(project: "shop", engine: "postgresql", port: 5432, database: "shop")] : ProjectDB.read(r).filter { $0.database != nil && ["postgresql", "mysql", "mariadb"].contains($0.engine) }
            pulls = Demo.on ? [.init(number: 128, title: "Faster checkout", headRefName: "feature/checkout", author: "sam")] : await Task.detached { BranchPreview.pullRequests(r) }.value
        }
    }

    @ViewBuilder private var form: some View {
        Segments(options: [0, 1, 2], selection: Binding(get: { source }, set: { source = $0; newBranch = $0 == 1; if $0 == 2 { branch = pull.map { "pr-\($0)" } ?? "" } else if $0 == 0 { branch = branches.first ?? "" } else { branch = "" } }), width: 130) { n, on in
            Text(["Branch", "New Branch", "Pull Request"][n]).font(.callout.weight(on ? .semibold : .regular))
        }
        if source == 2 {
            if let pulls {
                if pulls.isEmpty { Text("No open pull requests.").foregroundStyle(.secondary) }
                else {
                    LabeledContent("Pull request") {
                        MenuPicker(options: [Int?.none] + pulls.map { Int?.some($0.number) }, selection: Binding(get: { pull }, set: { pull = $0; branch = $0.map { "pr-\($0)" } ?? "" })) { n in
                            guard let n, let p = pulls.first(where: { $0.number == n }) else { return "Choose…" }
                            return "#\(p.number) \(p.title)\(p.author.map { " · " + $0.login } ?? "")"
                        }
                    }
                }
            } else {
                Text("Pull requests come from GitHub through the gh command. Install it with Homebrew and run “gh auth login” once.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } else if newBranch {
            TextField("Branch name", text: $branch).inputField()
        } else if branches.isEmpty {
            Text("No other branches yet. Make a new one.").foregroundStyle(.secondary)
        } else {
            LabeledContent("Branch") { MenuPicker(options: branches, selection: $branch) { $0 } }
        }
        if !branch.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label(BranchPreview.folder(root: root, branch: branch).replacingOccurrences(of: NSHomeDirectory(), with: "~"), systemImage: "folder")
                if let d = baseDomain { Label("https://" + BranchPreview.domain(d, branch: branch), systemImage: "link") }
                Label("Free ports for \((stack?.parts.filter { $0.port != nil }.map(\.name) ?? []).joined(separator: ", ").nonEmpty ?? "its server")", systemImage: "number")
            }
            .font(.callout).foregroundStyle(.secondary)
            if exists { Text("There's already a preview of this branch.").foregroundStyle(Color(nsColor: Tone.warning.color)) }
            if let db = dbs.first?.database {
                Toggle("Give it its own copy of the database (\(db)_\(BranchPreview.slug(branch).replacingOccurrences(of: "-", with: "_")))", isOn: $copyDB).toggleStyle(.checkbox)
                    .help("Its migrations and test data then never touch \(db).")
            }
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(steps) { s in
                HStack(spacing: 8) {
                    switch s.state {
                    case .working: ProgressView().controlSize(.small).frame(width: 16)
                    case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: Tone.good.color)).frame(width: 16)
                    case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(Color(nsColor: Tone.critical.color)).frame(width: 16)
                    case .skipped: Image(systemName: "minus.circle").foregroundStyle(.secondary).frame(width: 16)
                    case .waiting: Image(systemName: "circle").foregroundStyle(.tertiary).frame(width: 16)
                    }
                    Text(s.title)
                }
            }
            if !output.isEmpty {
                Text(output).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).lineLimit(4).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.card()
    }

    private func set(_ id: String, _ s: NewProjectSheet.Step.State) { if let i = steps.firstIndex(where: { $0.id == id }) { steps[i].state = s } }

    private func run() async {
        let b = branch.trimmingCharacters(in: .whitespaces), create = newBranch, root = root
        let pr = source == 2 ? pull : nil, copy = copyDB ? dbs.first : nil
        steps = [.init(id: "tree", title: pr.map { "Fetch pull request #\($0) and check it out next to \(name)" } ?? "Check out \(b) next to \(name)"), .init(id: "ports", title: "Give it its own ports")]
        if let copy, let db = copy.database { steps.append(.init(id: "db", title: "Copy \(db) for it")) }
        steps.append(.init(id: "install", title: "Install its packages"))
        if baseDomain != nil { steps.append(.init(id: "domain", title: "Add its address")) }
        if stack != nil { steps.append(.init(id: "start", title: "Start it")) }
        if Demo.on { for s in steps { set(s.id, .done) }; done = BranchPreview.folder(root: root, branch: b); return }

        set("tree", .working)
        let made: Result<String, Error> = await Task.detached { Result {
            if let pr { try BranchPreview.fetch(root, pr: pr) }
            return try BranchPreview.create(root: root, branch: b, create: create)
        } }.value
        guard case .success(let folder) = made else {
            if case .failure(let e) = made { problem = e.localizedDescription }
            set("tree", .failed); return
        }
        set("tree", .done)

        // Each server part moves to a free port, in the copied .env and scripts as well as the command.
        set("ports", .working)
        var taken = model.takenPorts.union(stacks.stacks.flatMap { $0.parts.compactMap(\.port) })
        var parts: [StackPart] = []
        for var p in stack?.parts ?? [] {
            if let old = p.port {
                let new = (4000...4999).first { !taken.contains($0) && model.registry?.entries[$0] == nil } ?? old
                taken.insert(new)
                let dir = folder + (p.folder.isEmpty ? "" : "/" + p.folder)
                try? PortMove.apply(PortMove.plan(folder: dir, from: old, to: new), folder: dir)
                p.command = p.command.replacingOccurrences(of: "(?<![0-9])\(old)(?![0-9])", with: "\(new)", options: .regularExpression)
                if let e = p.env { p.env = e.mapValues { $0 == "\(old)" ? "\(new)" : $0 } }
                p.port = new
            }
            parts.append(p)
        }
        set("ports", .done)

        if let copy, let from = copy.database {
            set("db", .working)
            let to = String((from + "_" + BranchPreview.slug(b).replacingOccurrences(of: "-", with: "_")).prefix(63))
            let procs = model.live.snapshot?.procs ?? []
            let err: String? = await Task.detached {
                let servers = DBControl.all(procs: procs).databases.filter(\.running)
                guard let s = servers.first(where: { DatabaseAnalysis.uses(copy, $0) }) else { return "Its database server isn't running." }
                if let e = DBTools.copy(s, from: from, to: to) { return e }
                do { try DBTools.renameInEnv(root: folder, from: from, to: to) } catch { return error.localizedDescription }
                return nil
            }.value
            set("db", err == nil ? .done : .failed)
            if let err { problem = "The database copy didn't work: \(err.prefix(160)). The preview uses \(from)." }
        }

        set("install", .working)
        let report = await Task.detached { EnvCheck.check(folder) { EnvCheck.installed($0, in: folder) } }.value
        let installs = ProjectHealth.files(folder, env: report).filter { !$0.ok && ["node", "composer", "python", "ruby"].contains($0.id) }
        var failed = false
        for c in installs {
            guard case .command(let cmd)? = c.fix else { continue }
            output = "$ " + cmd
            if let p = await Task.detached(operation: { HealthCard.shell(cmd, in: folder) }).value { failed = true; output = String(p.suffix(300)) }
        }
        set("install", installs.isEmpty ? .skipped : failed ? .failed : .done)
        if !failed { output = "" }

        let newStack = stack.map { _ in Stack(root: folder, parts: parts) }
        if let newStack { stacks.save(newStack) }

        if let d = baseDomain, let web = parts.first(where: { $0.port != nil }), let port = web.port {
            set("domain", .working)
            let host = BranchPreview.domain(d, branch: b)
            let err: String? = await withCheckedContinuation { c in model.localDomains.link(project: folder, part: web.name, port: port, domains: [host], https: true) { c.resume(returning: $0) } }
            set("domain", err == nil ? .done : .failed)
            if let err { problem = err }
        }
        if let newStack {
            set("start", .working)
            stacks.start(newStack, procs: model.live.snapshot?.procs ?? [])
            set("start", .done)
        }
        done = folder
    }
}

/// The project's other worktrees on its page, each with open and remove.
struct BranchPreviewsRow: View {
    let model: Model
    @ObservedObject var stacks: StackStore
    let root: String
    @State private var previews: [BranchPreview.Preview] = []
    @State private var working: String?
    var body: some View {
        Group {
            if !previews.isEmpty {
                VStack(alignment: .leading, spacing: Metrics.inner) {
                    Heading(title: "Branch previews", count: previews.count)
                    VStack(spacing: 0) {
                        ForEach(previews) { p in
                            HStack(spacing: 10) {
                                Image(systemName: "arrow.triangle.branch").foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.branch).font(.callout.weight(.semibold))
                                    Text(p.folder.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                                if working == p.id { ProgressView().controlSize(.small) }
                                Button("Open") { model.openProject(p.folder) }.controlSize(.small).secondaryAction()
                                Button("Remove…") { remove(p) }.controlSize(.small).destructiveAction()
                            }
                            .padding(.vertical, 8)
                            if p.id != previews.last?.id { Divider() }
                        }
                    }.card()
                }
            }
        }
        .task(id: root) { await load() }
    }
    private func load() async {
        previews = Demo.on ? [.init(folder: (root as NSString).deletingLastPathComponent + "/shop-feature-cart", branch: "feature/cart")]
                           : await Task.detached { [root] in BranchPreview.previews(root) }.value
    }
    private func remove(_ p: BranchPreview.Preview) {
        // Its own database copy, if it has one (a name different from the main checkout's).
        let mainDBs = Set(ProjectDB.read(root).compactMap(\.database))
        let own = ProjectDB.read(p.folder).filter { u in u.database.map { !mainDBs.contains($0) } ?? false }
        let a = NSAlert()
        a.messageText = "Remove the preview of \(p.branch)?"
        a.informativeText = "Its servers stop and the folder \((p.folder as NSString).lastPathComponent) is deleted, including anything not committed there."
            + (own.isEmpty ? "" : " Its database \(own.compactMap(\.database).joined(separator: ", ")) is deleted too.") + " The branch itself stays."
        a.addButton(withTitle: "Remove"); a.addButton(withTitle: "Cancel")
        guard model.ask(a), !Demo.on else { return }
        working = p.id
        if let s = stacks.stacks.first(where: { $0.root == p.folder }) { stacks.stop(s, model: model); stacks.remove(s) }
        for r in model.localDomains.routes(for: p.folder) { model.localDomains.remove(r) }
        Task {
            let root = root
            let procs = model.live.snapshot?.procs ?? []
            _ = await Task.detached {
                if !own.isEmpty {
                    let servers = DBControl.all(procs: procs).databases.filter(\.running)
                    for u in own { if let s = servers.first(where: { DatabaseAnalysis.uses(u, $0) }), let n = u.database { _ = DBTools.drop(s, n) } }
                }
                try? BranchPreview.remove(root: root, folder: p.folder)
            }.value
            working = nil
            await load()
        }
    }
}

extension String { var nonEmpty: String? { isEmpty ? nil : self } }
