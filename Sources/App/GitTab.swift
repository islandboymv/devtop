import AppKit
import Engine
import SwiftUI

/// A project's Git tab: the repository (or each of several), what changed and a box to commit it, pull and push,
/// branches, history, and work set aside.
struct GitTab: View {
    let project: String
    let model: Model
    @ObservedObject var stacks: StackStore
    @ObservedObject private var store = GitWorkStore.shared
    @ObservedObject private var ci = CIStore.shared
    @State private var chosen: String?
    @State private var view = Part.changes
    @State private var loaded = false
    @State private var allRepos = false
    @State private var startProblem: String?
    /// The app of a monorepo everything below keeps to; nil for the whole repository.
    @State private var app: String?
    enum Part: String, CaseIterable { case changes = "Changes", history = "History", branches = "Branches", builds = "CI/CD", saved = "Set Aside" }

    var body: some View {
        let states = store.states[project] ?? []
        VStack(alignment: .leading, spacing: Metrics.section) {
            if states.isEmpty {
                if loaded { notInGit } else { Loading(text: "Reading the repository…") }
            } else {
                let loose = store.shapes[project]?.loose ?? []
                if states.count > 1 || !loose.isEmpty { repositories(states, loose) }
                if let n = store.sweepNote, store.sweepProject == project {
                    HStack(alignment: .top) {
                        Notice(symbol: n.tone == .good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", tone: n.tone, title: n.title, text: n.text)
                        IconButton("xmark", "Close") { store.sweepNote = nil }
                    }.padding(Metrics.cardPadding).contentPanel(cornerRadius: Metrics.radius)
                }
                if let s = current(states) {
                    RepoHeader(s: s, project: project, model: model, stacks: stacks, several: states.count > 1)
                    if let n = store.notes[s.id] { NoteCard(s: s, project: project, note: n, model: model) { view = $0 } }
                    if store.after[s.id] != nil { AfterCard(s: s, project: project, model: model, stacks: stacks) }
                    if let o = s.operation { OperationCard(s: s, project: project, operation: o, model: model) }
                    else if s.branch == nil, s.head != nil { DetachedCard(s: s, project: project, model: model) }
                    Segments(options: Part.allCases, selection: $view, width: 96) { p, on in
                        HStack(spacing: 5) {
                            Text(p.rawValue).font(.callout.weight(on ? .semibold : .regular)).foregroundStyle(on ? Color.primary : .secondary)
                            let n = p == .changes ? s.apps.first { $0.folder == app }?.changed ?? s.files.count : p == .saved ? s.stashes : 0
                            if p == .builds, let c = ci.state(s), c != .passed { Circle().fill(Color(nsColor: CILook.tone(c).color)).frame(width: 6, height: 6) }
                            if n > 0 { Text("\(n)").font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary) }
                        }
                    }
                    if !s.apps.isEmpty, view == .changes || view == .history { AppsCard(s: s, app: $app) }
                    Group {
                        switch view {
                        case .changes: ChangesView(s: s, project: project, model: model, app: s.apps.contains { $0.folder == app } ? app : nil)
                        case .history: HistoryView(s: s, project: project, app: app ?? "")
                        case .branches: BranchesView(s: s, project: project, model: model)
                        case .builds: CIView(s: s, project: project, model: model)
                        case .saved: SetAsideView(s: s, project: project, model: model)
                        }
                    }
                    .id(s.id + view.rawValue + (app ?? ""))
                }
            }
        }
        .onChange(of: current(states)?.id) { app = nil }
        .onChange(of: states, initial: true) { _, s in model.git.set(project, s) }
        .task(id: project) {
            if let p = UserDefaults.standard.string(forKey: "demoGitPart").flatMap(Part.init(rawValue:)) { view = p }
            chosen = model.repoRequest; model.repoRequest = nil
            if model.buildsRequest { view = .builds; model.buildsRequest = false }
            await store.refresh(project); loaded = true
            // While the tab is open: files change in an editor, branches in a terminal.
            var took = 0.0
            while !Task.isCancelled {
                // The longer a project takes to read, the less often: at most a tenth of the time.
                try? await Task.sleep(for: .seconds(max(4, took * 10)))
                guard NSApp.isActive, !Task.isCancelled else { continue }
                let at = Date(); await store.refresh(project); took = -at.timeIntervalSinceNow
            }
        }
        .onReceive(model.$buildsRequest) { b in if b, loaded { view = .builds; DispatchQueue.main.async { model.buildsRequest = false } } }
        .onReceive(model.$repoRequest) { r in if let r, loaded { chosen = r; DispatchQueue.main.async { model.repoRequest = nil } } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await store.refresh(project) } }
    }
    private func current(_ l: [GitState]) -> GitState? { l.first { $0.id == chosen } ?? l.first(where: \.needsAttention) ?? l.first }

    private func start(_ folder: String) {
        guard !Demo.on else { startProblem = "Demo mode: nothing is changed."; return }
        let p = project
        Task {
            startProblem = await GitWorkStore.away { do { try GitWork.start(folder); return nil } catch { return error.localizedDescription } }
            await store.refresh(p)
        }
    }
    private var notInGit: some View {
        ProjectTabEmpty(symbol: "arrow.triangle.branch", title: "Not in git yet",
                        text: "Git keeps every version of your files, so you can go back and work with others. Starting adds a .git folder and, if there's none, a .gitignore that leaves out packages, builds and .env files. Nothing is committed or sent anywhere.") {
            VStack(spacing: 8) {
                Button("Start Using Git") { start(project) }.primaryAction()
                if let startProblem { Text(startProblem).font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color)) }
            }
        }
    }

    private func repositories(_ all: [GitState], _ loose: [String]) -> some View {
        let sorted = all.enumerated().sorted { (($0.element.needsAttention ? 0 : 1), $0.offset) < (($1.element.needsAttention ? 0 : 1), $1.offset) }.map(\.element)
        let shown = allRepos ? sorted : Array(sorted.prefix(6)), pull = all.filter(GitWorkStore.pullable).count, push = all.filter(GitWorkStore.pushable), waiting = all.filter(\.needsAttention).count
        return SectionCard(title: "Repositories", detail: "\(all.count) · " + (waiting == 0 ? "nothing waiting" : "\(waiting) with work to finish")) {
            HStack(spacing: 8) {
                if let w = store.sweep { ProgressView().controlSize(.small); Text("\(w.done) of \(w.of)").font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                if pull > 0 { Button("Pull \(pull)") { store.pullAll(all.map { (project, $0) }, of: project) }.secondaryAction().help("Brings in the remote's commits for the repositories with nothing changed here") }
                if !push.isEmpty {
                    Button("Push \(push.count)…") {
                        let a = NSAlert(); a.messageText = "Push \(push.count == 1 ? push[0].repo.name : "\(push.count) repositories")?"
                        a.informativeText = push.map { "\($0.repo.name): \($0.ahead) \($0.ahead == 1 ? "commit" : "commits") to \($0.upstream ?? "")" }.joined(separator: "\n")
                        a.addButton(withTitle: "Push"); a.addButton(withTitle: "Cancel")
                        if model.ask(a) { store.pushAll(push.map { (project, $0) }, of: project) }
                    }.secondaryAction().help("Pushes every repository that has commits for a branch already on its remote")
                }
                Button("Fetch All") { store.fetchAll(all.map { (project, $0) }, of: project) }.secondaryAction().help("Asks each remote what's new. Your files aren't changed.")
            }.controlSize(.small).disabled(store.sweep != nil)
        } content: {
            VStack(spacing: 0) {
                ForEach(shown) { s in
                    HoverRow(selected: s.id == current(all)?.id, last: s.id == shown.last?.id && sorted.count <= 6 && loose.isEmpty, action: { chosen = s.id }) {
                        Image(systemName: s.repo.kind == .submodule ? "shippingbox" : "folder").foregroundStyle(.secondary).frame(width: 18)
                            .help(s.repo.kind == .submodule ? "A submodule: a repository this project keeps at a chosen commit" : "")
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(s.repo.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                Text(s.place).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Text((s.apps.isEmpty ? "" : "Monorepo, \(s.apps.count) apps · ") + RepoTags.standing(s)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        SyncMark(id: s.id)
                        RepoTags(s: s)
                    }
                }
                if sorted.count > 6 { ShowAllButton(count: sorted.count, expanded: allRepos) { allRepos.toggle() }; if !loose.isEmpty { RowDivider() } }
                ForEach(loose, id: \.self) { f in
                    HoverRow(last: f == loose.last) {
                        Image(systemName: "folder.badge.questionmark").foregroundStyle(Color(nsColor: Tone.warning.color)).frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f).fontWeight(.medium).lineLimit(1)
                            Text(startProblem ?? "Not in git, unlike the others: its changes aren't kept or shared").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        Button("Start Using Git") { start(project + "/" + f) }.secondaryAction().controlSize(.small).help("Makes \(f) a repository of its own. Nothing is committed or sent anywhere.")
                    }
                }
            }
        }
    }
}

/// What a repository has waiting, as tags: changed files, commits to push and to pull, or "In sync".
struct RepoTags: View {
    let s: GitState
    @ObservedObject private var ci = CIStore.shared
    /// How it compares with its remote, and when that was last asked: "Same as origin/main · checked 5 minutes ago".
    static func standing(_ s: GitState) -> String {
        var p: [String] = []
        if s.remotes.isEmpty { p.append("Only on this Mac") }
        else if s.head == nil { p.append("No commits yet") }
        else if s.gone { p.append("Its branch on the remote was deleted") }
        else if s.upstream == nil, s.branch != nil { p.append("Not published yet") }
        else if s.ahead == 0, s.behind == 0, s.branch != nil { p.append("Same as \(s.upstream ?? "the remote")") }
        else if s.branch != nil { p.append([s.ahead > 0 ? "\(s.ahead) to push" : nil, s.behind > 0 ? "\(s.behind) to pull" : nil].compactMap { $0 }.joined(separator: ", ") + " · " + (s.upstream ?? "")) }
        if !s.remotes.isEmpty { p.append(s.fetched.map { "checked \($0.formatted(.relative(presentation: .named)))" } ?? (s.unreached ? "the last check didn't reach it" : "never checked")) }
        return p.joined(separator: " · ")
    }
    var body: some View {
        HStack(spacing: 6) {
            if let o = s.operation { StatusTag(o == .merge ? "Merging" : o.rawValue.capitalized, .critical) }
            if let c = ci.state(s), c != .cancelled { StatusTag(c == .failed ? "CI failed" : c == .passed ? "CI passed" : c == .waiting ? "CI waiting" : "CI running", CILook.tone(c)).help(ci.report(s)?.failing.joined(separator: ", ") ?? "") }
            if !s.files.isEmpty { StatusTag("\(s.files.count) changed", .warning) }
            if s.toPush > 0 { StatusTag(s.unpublishedBranch ? "\(s.toPush) not published" : "\(s.toPush) to push", .info) }
            if s.behind > 0 { StatusTag("\(s.behind) to pull", .info) }
            if !s.needsAttention { StatusTag(s.remotes.isEmpty ? "Only on this Mac" : s.unreached ? "Not checked" : "In sync", s.remotes.isEmpty || s.unreached ? .neutral : .good) }
        }.fixedSize()
    }
}

/// What the last fetch, pull or push did to a repository, on its row: a spinner, then a tick and the result.
struct SyncMark: View {
    let id: String
    @ObservedObject private var store = GitWorkStore.shared
    var body: some View {
        if let b = store.busy[id] { HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(b.label).font(.caption).foregroundStyle(.secondary) }.fixedSize() }
        else if let r = store.synced[id] {
            Label(r.text, systemImage: r.tone == .warning ? "exclamationmark.triangle.fill" : "checkmark").font(.caption.weight(.medium)).lineLimit(1)
                .foregroundStyle(Color(nsColor: r.tone.color)).help("\(r.text), \(r.at.formatted(date: .omitted, time: .shortened))")
        }
    }
}

/// The apps of a monorepo, each with its share of the changes and commits. Picking one narrows the lists below to it.
private struct AppsCard: View {
    let s: GitState
    @Binding var app: String?
    @State private var all = false
    var body: some View {
        let sorted = s.apps.filter { !$0.quiet } + s.apps.filter(\.quiet), shown = all ? sorted : Array(sorted.prefix(8))
        let shared = s.files.filter { GitApp.of($0.path, s.apps.map(\.folder)) == nil }.count
        SectionCard(title: "Monorepo", detail: "\(s.apps.count) \(s.apps.count == 1 ? "app" : "apps"), one repository") {
            if app != nil { Button("Show Everything") { app = nil }.buttonStyle(.link) }
            Image(systemName: "info.circle").foregroundStyle(.tertiary).help("All of them share one branch, so pulling, pushing and switching are for all at once. Commits can be for one app: pick it, and Changes and History keep to it.")
        } content: {
            VStack(spacing: 0) {
                ForEach(shown) { a in
                    HoverRow(selected: app == a.folder, last: a.id == shown.last?.id && sorted.count <= 8 && shared == 0, action: { app = app == a.folder ? nil : a.folder }) {
                        logo(a.folder).frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.folder).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                            Text(a.last.map { "\(a.subject) · \($0.formatted(.relative(presentation: .named)))" } ?? "No commits yet").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        HStack(spacing: 6) {
                            if a.changed > 0 { StatusTag("\(a.changed) changed", .warning) }
                            if a.toPush > 0 { StatusTag("\(a.toPush) to push", .info) }
                            if a.toPull > 0 { StatusTag("\(a.toPull) to pull", .info) }
                            if a.quiet { StatusTag(s.remotes.isEmpty ? "Committed" : "In sync", .good) }
                        }.fixedSize()
                    }
                }
                if sorted.count > 8 { ShowAllButton(count: sorted.count, expanded: all) { all.toggle() } }
                if shared > 0 {
                    if sorted.count > 8 { RowDivider() }
                    HStack(spacing: 12) {
                        Image(systemName: "square.stack.3d.up").foregroundStyle(.secondary).frame(width: 22)
                        Text("Shared files").foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        StatusTag("\(shared) changed", .warning)
                    }.padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding)
                }
            }
        }
    }
    @ViewBuilder private func logo(_ f: String) -> some View {
        if let l = Frameworks.project(s.repo.root + "/" + f)?.logo.flatMap({ Icons.logoTile($0, side: 22) }) { Image(nsImage: l).resizable().interpolation(.high) }
        else { Image(systemName: "folder").foregroundStyle(.secondary) }
    }
}

// MARK: - The repository's header

private struct RepoHeader: View {
    let s: GitState, project: String, model: Model
    @ObservedObject var stacks: StackStore
    let several: Bool
    @ObservedObject private var store = GitWorkStore.shared
    @State private var addingRemote = false
    var body: some View {
        let busy = store.busy[s.id], locked = busy != nil || s.operation != nil
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.triangle.branch").font(.title3).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.place).font(.headline).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Text(line).font(.callout).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if let busy {
                    ProgressView().controlSize(.small)
                    Text(busy.label).font(.callout).foregroundStyle(.secondary).fixedSize()
                    if ["Fetching…", "Pulling…", "Pushing…", "Committing…"].contains(busy.label) { Button("Stop") { store.stop(s.id) }.secondaryAction().controlSize(.small) }
                } else { buttons(locked) }
            }
            if s.repo.kind == .enclosing {
                Text("\((project as NSString).lastPathComponent) is a folder of \((s.repo.root as NSString).lastPathComponent). Only its own files are listed and committed here\(s.elsewhere > 0 ? "; \(s.elsewhere) more changed elsewhere" : ""). Pulling, pushing and switching branch are for all of it.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Metrics.cardPadding).frame(maxWidth: .infinity, alignment: .leading).contentPanel(cornerRadius: Metrics.radius)
        .sheet(isPresented: $addingRemote) { RemoteSheet(s: s, project: project) }
    }
    private var line: String { (several ? s.repo.name + " · " : "") + RepoTags.standing(s) }
    @ViewBuilder private func buttons(_ locked: Bool) -> some View {
        HStack(spacing: 6) {
            if s.remotes.isEmpty {
                if s.head != nil { ActionButton("Add Remote…", symbol: "link") { addingRemote = true } }
            } else {
                ActionButton("Fetch", symbol: "arrow.clockwise") { store.fetch(s, project) }.help("Asks the remote what's new. Your files aren't changed.")
                if s.behind > 0 { ActionButton("Pull \(s.behind)", symbol: "arrow.down", role: s.ahead == 0 ? .primary : .normal) { GitAsk.pull(s, project, model) } }
                if s.branch != nil, s.head != nil, s.toPush > 0 || s.unpublishedBranch {
                    if s.unpublishedBranch, s.remotes.count > 1 {
                        // Several remotes and no link yet: you say which.
                        Menu { ForEach(s.remotes, id: \.self) { r in Button("To \(r)") { store.push(s, project, remote: r) } } } label: { ActionLabel(title: "Publish", symbol: "arrow.up") }.menuButton().fixedSize()
                    } else {
                        ActionButton(s.unpublishedBranch ? "Publish" : "Push \(s.ahead)", symbol: "arrow.up", role: s.behind == 0 ? .primary : .normal) { store.push(s, project) }
                            .help(s.unpublishedBranch ? "Pushes \(s.branch ?? "") to \(s.remotes.first ?? "the remote") as a new branch" : "Pushes to \(s.upstream ?? "the remote")")
                    }
                }
            }
            MoreMenu(help: "More") {
                if let w = s.web {
                    Button("Open Repository") { NSWorkspace.shared.open(w) }
                    if let b = s.branch, s.upstream != nil, !s.gone { Button("Open a Pull Request…") { if let u = GitLinks.compare(w, b) { NSWorkspace.shared.open(u) } } }
                    Divider()
                }
                if let t = Integrations.terminal { Button("Open in \(t.name)") { Integrations.open(s.repo.root, in: t) } }
                ForEach(Integrations.gitClients, id: \.bundle) { c in Button("Open in \(c.name)") { Integrations.open(s.repo.root, in: c) } }
                Button("Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: s.repo.root)) }
            }
        }.disabled(locked)
    }
}

/// Pages on the repository's web site, for GitHub, GitLab and Bitbucket.
enum GitLinks {
    static func commit(_ web: URL, _ hash: String) -> URL? {
        let h = web.host ?? ""
        return web.appendingPathComponent(h.contains("gitlab") ? "-/commit/\(hash)" : h.contains("bitbucket") ? "commits/\(hash)" : "commit/\(hash)")
    }
    static func compare(_ web: URL, _ branch: String) -> URL? {
        let h = web.host ?? ""
        var c = URLComponents(url: web, resolvingAgainstBaseURL: false)
        if h.contains("gitlab") { c?.path += "/-/merge_requests/new"; c?.queryItems = [.init(name: "merge_request[source_branch]", value: branch)] }
        else if h.contains("bitbucket") { c?.path += "/pull-requests/new"; c?.queryItems = [.init(name: "source", value: branch)] }
        else { c?.path += "/compare/" + branch; c?.queryItems = [.init(name: "expand", value: "1")] }
        return c?.url
    }
}

/// Questions asked before files change under something that is using them.
@MainActor enum GitAsk {
    private static func agent(_ project: String, _ model: Model) -> String? {
        model.digests.digest.agents.first { $0.working && ($0.projectRoot == project || $0.projectRoot?.hasPrefix(project + "/") == true) }?.tool
    }
    private static func go(_ model: Model, _ title: String, _ text: String, _ yes: String) -> Bool {
        let a = NSAlert(); a.messageText = title; a.informativeText = text; a.addButton(withTitle: yes); a.addButton(withTitle: "Cancel"); return model.ask(a)
    }
    static func pull(_ s: GitState, _ project: String, _ model: Model) {
        if let t = agent(project, model), !go(model, "\(t) is working in this project", "Pulling changes files it may be reading or editing.", "Pull Anyway") { return }
        GitWorkStore.shared.pull(s, project)
    }
    /// Goes to a branch; with changes in the way, asks whether they come along.
    static func move(_ s: GitState, _ project: String, _ model: Model, to name: String, _ body: @escaping @Sendable (Bool) throws -> GitWork.Pulled) {
        if let t = agent(project, model), !go(model, "\(t) is working in this project", "Switching branch changes files it may be reading or editing. A branch preview runs the other branch beside this one instead.", "Switch Anyway") { return }
        var leave = false
        if !s.files.isEmpty || s.elsewhere > 0, s.head != nil {
            let n = s.files.count + s.elsewhere, a = NSAlert()
            a.messageText = "Bring \(n == 1 ? "the changed file" : "the \(n) changed files") to \(name)?"
            a.informativeText = "Bring them to carry on with them there. Leave them and they're set aside on \(s.branch ?? "this commit"), out of your folder, until you bring them back from Set Aside."
            a.addButton(withTitle: "Bring Them"); a.addButton(withTitle: "Leave Them on \(s.branch ?? "This Commit")"); a.addButton(withTitle: "Cancel")
            a.window.initialFirstResponder = nil
            switch Demo.on ? .alertThirdButtonReturn : a.runModal() { case .alertFirstButtonReturn: break; case .alertSecondButtonReturn: leave = true; default: return }
        }
        let l = leave
        Task { _ = await GitWorkStore.shared.move(s, project, label: "Switching to \(name)…") { try body(l) } }
    }
    static func discard(_ s: GitState, _ project: String, _ files: [GitFile], _ model: Model) {
        let what = files.count == 1 ? (files[0].path as NSString).lastPathComponent : "\(files.count) files"
        guard go(model, "Discard the changes to \(what)?", "\(files.count == 1 ? "It goes" : "They go") back to how the last commit has \(files.count == 1 ? "it" : "them"); new files move to the Trash. A copy is kept under Set Aside first, so this can be undone.", "Discard") else { return }
        let repo = s.repo
        Task { _ = await GitWorkStore.shared.perform(s, project, label: "Discarding…", done: ("Discarded the changes to \(what)", "A copy is under Set Aside.")) { try GitWork.discard(repo, files: files) } }
    }
}

// MARK: - Messages

private struct NoteCard: View {
    let s: GitState, project: String, note: GitWorkStore.Note, model: Model
    let show: (GitTab.Part) -> Void
    @ObservedObject private var store = GitWorkStore.shared
    @State private var raw = false
    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Notice(symbol: note.tone == .good ? "checkmark.circle.fill" : note.tone == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill", tone: note.tone, title: note.title, text: note.text) {
                    if let p = note.problem {
                        HStack(spacing: 8) {
                            if p.kind == .diverged { Button("Merge Them") { store.pull(s, project, merge: true) }.help("Checks first that no file was changed on both sides, then joins the two with a merge commit") }
                            if p.kind == .behind { Button("Pull") { GitAsk.pull(s, project, model) } }
                            if p.kind == .identity { Button("Copy Commands") { Format.copy("git config --global user.name \"Your Name\"\ngit config --global user.email \"you@example.com\"") } }
                            if [.signIn, .conflicts, .identity, .hook].contains(p.kind), let t = Integrations.terminal { Button("Open in \(t.name)") { Integrations.open(s.repo.root, in: t) } }
                            if !p.files.isEmpty || !p.raw.isEmpty { Button(raw ? "Hide Details" : "Show Details") { raw.toggle() } }
                        }
                    }
                }
                if raw, let p = note.problem {
                    ScrollView { Text(p.raw.isEmpty ? p.files.joined(separator: "\n") : p.raw).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
                        .frame(maxHeight: 180).fixedSize(horizontal: false, vertical: p.raw.count < 900).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            IconButton("xmark", "Close") { store.dismiss(s.id) }
        }
        .padding(Metrics.cardPadding).contentPanel(cornerRadius: Metrics.radius)
    }
}

/// What the project needs after its code changed: each with its button, or all in order.
private struct AfterCard: View {
    let s: GitState, project: String, model: Model
    @ObservedObject var stacks: StackStore
    @ObservedObject private var store = GitWorkStore.shared
    @State private var restarted = false
    var body: some View {
        let items = store.after[s.id]?.items ?? [], running = parts
        if !items.isEmpty || !running.isEmpty {
            let left = items.filter { $0.what.command != nil && $0.state == .waiting }
            SectionCard(title: "The code changed", detail: "what it needs now") {
                HStack(spacing: 8) {
                    if left.count > 1 { Button("Do All") { Task { for i in left { await store.run(s.id, i) }; if !running.isEmpty { restart(running) } } }.secondaryAction().controlSize(.small).help("Runs each in order, then restarts what's running") }
                    IconButton("xmark", "Close") { store.dismissAfter(s.id) }
                }
            } content: {
                VStack(spacing: 0) {
                    ForEach(items) { i in
                        row(symbol(i.what.kind), i.what.title, i.what.command.map { "\(i.what.detail) · \($0)" } ?? i.what.detail, failed: { if case .failed(let m) = i.state { m } else { nil } }()) {
                            switch i.state {
                            case .working: ProgressView().controlSize(.small)
                            case .done: StatusTag("Done", .good)
                            default:
                                if i.what.command == nil { Button("Open Health") { model.openProject(project, tab: .health) }.secondaryAction() }
                                else { Button(i.what.kind == .migrations ? "Migrate" : i.what.kind == .submodules ? "Update" : "Install") { Task { await store.run(s.id, i) } }.secondaryAction()
                                    .help(i.what.kind == .migrations ? "Devtop saves a copy of the database first" : "Runs in \(i.what.detail)") }
                            }
                        }
                        if i.id != items.last?.id || !running.isEmpty { RowDivider() }
                    }
                    if !running.isEmpty {
                        row("arrow.clockwise", "\(running.map(\.name).joined(separator: ", ")) \(running.count == 1 ? "is" : "are") still running", "Restart if a change doesn't show up by itself", failed: nil) {
                            if restarted { StatusTag("Restarting", .info) } else { Button("Restart") { restart(running) }.secondaryAction() }
                        }
                    }
                }
            }
        }
    }
    /// The parts Devtop started whose code is in this repository.
    private var parts: [StackPart] {
        guard let st = stacks.stacks.first(where: { $0.root == project }) else { return [] }
        let procs = model.live.snapshot?.procs ?? []
        return st.parts.filter { p in
            let dir = p.folder.isEmpty ? project : project + "/" + p.folder
            guard dir == s.repo.root || dir.hasPrefix(s.repo.root + "/") else { return false }
            if case .ours = stacks.state(p, project, procs: procs) { return true }; return false
        }
    }
    private func restart(_ l: [StackPart]) {
        guard !Demo.on, let st = stacks.stacks.first(where: { $0.root == project }) else { return }
        restarted = true
        for p in l { stacks.restartRunning(st, p, model: model) }
    }
    private func symbol(_ k: GitFollowUp.Kind) -> String { switch k { case .packages: "shippingbox"; case .migrations: "cylinder.split.1x2"; case .settings: "slider.horizontal.3"; case .submodules: "square.stack.3d.up" } }
    private func row<B: View>(_ icon: String, _ title: String, _ text: String, failed: String?, @ViewBuilder _ button: () -> B) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(failed ?? text).font(.caption).foregroundStyle(failed == nil ? Color.secondary : Color(nsColor: Tone.critical.color)).lineLimit(failed == nil ? 1 : 4).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer(minLength: 8)
            button().controlSize(.small)
        }.padding(.horizontal, Metrics.cardPadding).padding(.vertical, 10)
    }
}

/// A merge begun in a terminal can be finished or cancelled here; anything else is for where it was started.
private struct OperationCard: View {
    let s: GitState, project: String, operation: GitState.Operation, model: Model
    @ObservedObject private var store = GitWorkStore.shared
    var body: some View {
        let repo = s.repo, n = s.conflicts.count
        Notice(symbol: "arrow.triangle.merge", tone: .critical, title: operation == .merge ? "A merge isn't finished" : "A \(operation.rawValue) isn't finished",
               text: operation != .merge ? "Finish or cancel it where it was started. Until then, committing, pulling and switching are off here."
                : n > 0 ? "\(n == 1 ? "One file was" : "\(n) files were") changed on both sides. Open each one, keep the lines you want, then mark it as settled." : "Every file is settled. Finish it with a merge commit.") {
            HStack(spacing: 8) {
                if operation == .merge {
                    if n == 0 { Button("Finish Merge") { Task { _ = await store.perform(s, project, label: "Finishing…", done: ("Merge finished", "")) { try GitWork.finishMerge(repo) } } } }
                    Button("Cancel Merge…") {
                        let a = NSAlert(); a.messageText = "Cancel the merge?"; a.informativeText = "Your files go back to how they were before it started. A copy of them as they are now is kept under Set Aside."
                        a.addButton(withTitle: "Cancel the Merge"); a.addButton(withTitle: "Keep Merging")
                        guard model.ask(a) else { return }
                        Task { _ = await store.perform(s, project, label: "Cancelling the merge…", done: ("Merge cancelled", "")) { try GitWork.abortMerge(repo) } }
                    }
                }
                if let t = Integrations.terminal { Button("Open in \(t.name)") { Integrations.open(repo.root, in: t) } }
            }
        }
        .padding(Metrics.cardPadding).contentPanel(cornerRadius: Metrics.radius)
    }
}

private struct DetachedCard: View {
    let s: GitState, project: String, model: Model
    @State private var naming = false
    var body: some View {
        Notice(symbol: "point.topleft.down.to.point.bottomright.curvepath", tone: s.repo.kind == .submodule ? .info : .warning, title: "No branch is checked out",
               text: s.repo.kind == .submodule ? "Normal for a submodule: it sits at the commit its project asks for. Make or switch to a branch before committing here." : "A commit made now would belong to no branch and could be lost. Make a branch here, or switch to one.") {
            Button("New Branch Here…") { naming = true }
        }
        .padding(Metrics.cardPadding).contentPanel(cornerRadius: Metrics.radius)
        .sheet(isPresented: $naming) { NewBranchSheet(s: s, project: project, model: model) }
    }
}

// MARK: - Changes

private struct ChangesView: View {
    let s: GitState, project: String, model: Model
    /// Keeps to one app of a monorepo.
    let app: String?
    @ObservedObject private var store = GitWorkStore.shared
    @State private var open: String?
    private var apps: [String] { s.apps.map(\.folder) }
    /// What is staged is committed as it is, whichever app is picked.
    private var only: String? { staged ? nil : app }
    private var files: [GitFile] { only == nil ? s.files : s.files.filter { GitApp.of($0.path, apps) == only } }
    /// Some files are staged piece by piece: commit exactly that, or whole files.
    @State private var asStaged = true
    @State private var all = false
    private var pieces: Bool { s.files.contains(where: \.partly) }
    private var staged: Bool { pieces && asStaged }
    private var ticked: [GitFile] { staged ? s.files.filter(\.staged) : store.ticked(s, app: app) }

    var body: some View {
        if files.isEmpty, !s.files.isEmpty, let only {
            ProjectTabEmpty(symbol: "checkmark.circle", title: "Nothing to commit in \(only)", text: "\(s.files.count) \(s.files.count == 1 ? "file" : "files") changed elsewhere in the monorepo.") { EmptyView() }
        } else if s.files.isEmpty {
            ProjectTabEmpty(symbol: "checkmark.circle", title: "Nothing to commit", text: s.repo.kind == .enclosing && s.elsewhere > 0 ? "Nothing changed in this project. \(s.elsewhere) \(s.elsewhere == 1 ? "file" : "files") changed elsewhere in the repository." : "Every file is as the last commit has it.") { EmptyView() }
        } else {
            let on = Set(ticked.map(\.path)), n = files.count, groups = grouped
            SectionCard(title: only.map { "Changed in \($0)" } ?? "Changed files", detail: "\(on.count) of \(n) ticked") {
                HStack(spacing: 8) {
                    if pieces { MenuPicker(options: [true, false], selection: $asStaged) { $0 ? "What's staged" : "Whole files" }.help("Some files are staged piece by piece. Commit just those pieces, or every change in the files you tick.") }
                    if !staged { Button(on.count == n ? "Untick All" : "Tick All") { store.tick(s, files, on.count != n) }.buttonStyle(.link) }
                    MoreMenu(help: "More") { Button("Discard Ticked…") { GitAsk.discard(s, project, ticked, model) }.disabled(on.isEmpty || staged || locked) }.controlSize(.small)
                }
            } content: {
                LazyVStack(spacing: 0) {
                    ForEach(groups, id: \.name) { g in
                        if groups.count > 1 || !apps.isEmpty && only == nil {
                            HStack(spacing: 8) {
                                Text(g.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                Text("\(g.files.count)").font(.caption).monospacedDigit().foregroundStyle(.tertiary)
                                Spacer()
                                if !staged {
                                    let whole = g.files.allSatisfy { on.contains($0.path) || $0.blocked != nil }
                                    Button(whole ? "Untick" : "Tick") { store.tick(s, g.files, !whole) }.buttonStyle(.link).font(.caption)
                                }
                            }
                            .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 7).background(Color.primary.opacity(0.03))
                            RowDivider()
                        }
                        ForEach(all ? g.files : Array(g.files.prefix(limit(groups)))) { f in
                            row(f, on.contains(f.path), strip: g.folder, last: f.id == groups.last?.files.last?.id && open != f.path).id(g.folder + "|" + f.path)
                            if open == f.path { DiffBox(s: s, file: f, side: staged ? .staged : .files); if f.id != groups.last?.files.last?.id { RowDivider() } }
                        }
                    }
                    if n > 200 { ShowAllButton(count: n, expanded: all) { all.toggle() } }
                }
            }
            if s.operation == nil { CommitBox(s: s, project: project, files: ticked, staged: staged, app: only) }
        }
    }
    private var locked: Bool { store.busy[s.id] != nil || s.operation != nil }
    private func limit(_ g: [Group]) -> Int { files.count > 200 ? max(20, 200 / g.count) : .max }

    struct Group { let name: String, folder: String; var files: [GitFile] }
    /// By app in a monorepo, so one app's work can be committed on its own.
    private var grouped: [Group] {
        guard !apps.isEmpty else { return [Group(name: "", folder: s.repo.scope, files: files)] }
        var by: [String: [GitFile]] = [:]
        for f in files { by[GitApp.of(f.path, apps) ?? "", default: []].append(f) }
        return by.sorted { ($0.key.isEmpty ? 1 : 0, $0.key) < ($1.key.isEmpty ? 1 : 0, $1.key) }.map { Group(name: $0.key.isEmpty ? "Shared files" : $0.key, folder: $0.key, files: $0.value) }
    }

    private func row(_ f: GitFile, _ on: Bool, strip: String, last: Bool) -> some View {
        let path = strip.isEmpty ? f.path : String(f.path.dropFirst(strip.count + 1)), can = f.blocked == nil && f.kind != .conflicted && !staged
        return HoverRow(selected: open == f.path, last: last, action: { open = open == f.path ? nil : f.path }) {
            Toggle(f.path, isOn: Binding(get: { on }, set: { store.tick(s, [f], $0) })).toggleStyle(.checkbox).labelsHidden().disabled(!can)
            Image(systemName: icon(f)).foregroundStyle(Color(nsColor: tone(f).color)).frame(width: 16).help(word(f))
            Text(path).font(.callout.monospaced()).lineLimit(1).truncationMode(.head).help(f.from.map { "\($0) → \(f.path)" } ?? f.path)
            if let b = f.blocked { Chip("lock", "Can't commit here", .neutral, help: b).fixedSize() }
            switch f.warning {
            case .secret(let n)?: Chip("eye.slash", n == (f.path as NSString).lastPathComponent ? "Looks private" : "Holds \(n)", .warning, help: "Anyone who can open the repository could read it, also after it's deleted. It isn't ticked unless you tick it; adding it to .gitignore keeps it out for good.").fixedSize()
            case .large(let b)?: Chip("externaldrive", Format.memory(UInt64(b)), .warning, help: "GitHub refuses files over 100 MB, and every clone carries this one for good.").fixedSize()
            case nil: EmptyView()
            }
            if f.partly { Chip("", "Partly staged", .info, help: "Only some of its changes are staged").fixedSize() }
            Spacer(minLength: 8)
            if let c = f.count { Text("\(c) \(c == 1 ? "file" : "files")").font(.caption).foregroundStyle(.secondary).fixedSize() }
            if let a = f.added, let r = f.removed { PlusMinus(added: a, removed: r) }
            if f.kind == .conflicted, s.operation == .merge {
                Button("Settled") { let repo = s.repo; Task { _ = await store.perform(s, project, label: "Checking…", done: nil) { try GitWork.markResolved(repo, f) } } }.secondaryAction().controlSize(.small).disabled(store.busy[s.id] != nil)
                    .help("Checks that no conflict markers are left, then marks it as settled")
            }
            Image(systemName: open == f.path ? "chevron.down" : "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .contextMenu {
            if let e = Integrations.editor { Button("Open in \(e.name)") { Integrations.open(s.repo.root + "/" + f.path, in: e) } }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: s.repo.root + "/" + f.path)]) }
            Button("Copy Path") { Format.copy(f.path) }
            Divider()
            Button("Discard Changes…") { GitAsk.discard(s, project, [f], model) }.disabled(locked || f.blocked != nil || f.submodule != nil || f.kind == .conflicted || !f.inner.isEmpty)
        }
    }
    private func icon(_ f: GitFile) -> String { FileMark.icon(f) }
    private func tone(_ f: GitFile) -> Tone { FileMark.tone(f) }
    private func word(_ f: GitFile) -> String { FileMark.word(f) }
}

enum FileMark {
    static func icon(_ f: GitFile) -> String {
        if f.submodule != nil { return "shippingbox" }
        return switch f.kind { case .modified: "pencil"; case .added: "plus"; case .new: f.folder ? "folder.badge.plus" : "plus"; case .deleted: "minus"; case .renamed: "arrow.right"; case .conflicted: "exclamationmark.triangle.fill" }
    }
    static func tone(_ f: GitFile) -> Tone { switch f.kind { case .modified: .warning; case .added, .new: .good; case .deleted, .conflicted: .critical; case .renamed: .info } }
    static func word(_ f: GitFile) -> String {
        if f.submodule != nil { return "A submodule" }
        return switch f.kind { case .modified: "Changed"; case .added: "Added"; case .new: f.folder ? "New folder" : "New file"; case .deleted: "Deleted"; case .renamed: "Renamed or moved"; case .conflicted: "Changed on both sides" }
    }
}

private struct PlusMinus: View {
    let added: Int, removed: Int
    var body: some View {
        HStack(spacing: 6) {
            Text("+\(added)").foregroundStyle(Color(nsColor: Tone.good.color))
            Text("−\(removed)").foregroundStyle(Color(nsColor: Tone.critical.color))
        }.font(.caption.monospacedDigit()).fixedSize()
    }
}

private struct CommitBox: View {
    let s: GitState, project: String, files: [GitFile], staged: Bool, app: String?
    @ObservedObject private var store = GitWorkStore.shared
    var body: some View {
        let text = Binding(get: { store.drafts[s.id] ?? "" }, set: { store.drafts[s.id] = $0 }), first = text.wrappedValue.split(separator: "\n", omittingEmptySubsequences: false).first ?? ""
        let can = !files.isEmpty && !text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && store.busy[s.id] == nil && s.branch != nil
        VStack(alignment: .leading, spacing: 10) {
            TextField("What changed, and why", text: text, axis: .vertical).textFieldStyle(.plain).lineLimit(2...8).padding(9).modifier(ControlBox())
            HStack(spacing: 8) {
                if first.count > 72 { Text("The first line is long (\(first.count)). Put details below it.").font(.caption).foregroundStyle(.secondary) }
                else if let f = files.first(where: { $0.warning != nil }) { Label("\((f.path as NSString).lastPathComponent) is included", systemImage: "eye.slash").font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color)) }
                Spacer(minLength: 8)
                if !s.remotes.isEmpty, s.behind == 0, !(s.unpublishedBranch && s.remotes.count > 1) {
                    Button("Commit and Push") { store.commit(s, project, staged: staged, push: true, app: app) }.secondaryAction().disabled(!can)
                        .help(s.unpublishedBranch ? "Commits, then publishes \(s.branch ?? "") as a new branch" : "Commits, then pushes to \(s.upstream ?? "the remote")")
                }
                Button(files.isEmpty ? "Commit" : "Commit \(files.count) \(files.count == 1 ? "File" : "Files")") { store.commit(s, project, staged: staged, push: false, app: app) }.primaryAction().disabled(!can)
                    .keyboardShortcut(.return, modifiers: .command).help("To \(s.branch ?? "this branch")  ⌘↩")
            }
        }
        .padding(Metrics.cardPadding).contentPanel(cornerRadius: Metrics.radius)
    }
}

/// One file's change, line by line.
struct DiffBox: View {
    let s: GitState, file: GitFile, side: GitWork.Side
    @State private var diff: GitWork.Diff?
    var body: some View {
        let lines = diff?.lines ?? []
        Group {
            if diff == nil { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(14) }
            else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { l in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(l.new.map(String.init) ?? l.old.map(String.init) ?? "").foregroundStyle(.tertiary).monospacedDigit().frame(width: 38, alignment: .trailing)
                                Text(l.kind == .added ? "+" : l.kind == .removed ? "−" : " ").foregroundStyle(color(l.kind))
                                Text(l.text.isEmpty ? " " : l.text.replacingOccurrences(of: "\t", with: "    ")).foregroundStyle(l.kind == .hunk ? Color.secondary : Color.primary).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 1.5)
                            .background(l.kind == .added ? Color(nsColor: Tone.good.color).opacity(0.13) : l.kind == .removed ? Color(nsColor: Tone.critical.color).opacity(0.13) : l.kind == .hunk ? Color.primary.opacity(0.05) : .clear)
                        }
                        if let n = diff?.note { Text(n).font(.callout).foregroundStyle(.secondary).padding(12) }
                    }
                    .font(.system(size: 11.5, design: .monospaced))
                }
                .frame(height: min(380, CGFloat(lines.count) * 18 + (diff?.note == nil ? 0 : 42)))
            }
        }
        .background(Color.primary.opacity(0.02))
        .task(id: "\(file.added ?? 0)|\(file.removed ?? 0)|\(side)") {
            let r = s.repo, f = file, side = side
            diff = Demo.on ? GitDemo.diff : await GitWorkStore.away { GitWork.diff(r, f, side) }
        }
    }
    private func color(_ k: GitWork.Line.Kind) -> Color { Color(nsColor: (k == .added ? Tone.good : k == .removed ? .critical : .neutral).color) }
}

// MARK: - History

private struct HistoryView: View {
    let s: GitState, project: String
    @State var app: String
    @ObservedObject private var store = GitWorkStore.shared
    @State private var commits: [GitWork.Commit]?
    @State private var limit = 50
    @State private var open: String?
    @State private var files: [GitFile] = []
    @State private var file: String?
    private var apps: [String] { s.apps.map(\.folder) }
    var body: some View {
        if let commits {
            if commits.isEmpty { ProjectTabEmpty(symbol: "clock", title: "No commits yet", text: app.isEmpty ? "Your first commit will be here." : "Nothing here has touched \(app).") { if !app.isEmpty { Button("Show Every Commit") { app = "" }.secondaryAction() } } }
            else {
                SectionCard(title: "Commits", detail: "newest first") {
                    if !apps.isEmpty { MenuPicker(options: [""] + apps, selection: $app) { $0.isEmpty ? "Everything" : $0 }.help("Only commits that touched one app") }
                } content: {
                    LazyVStack(spacing: 0) {
                        ForEach(commits) { c in
                            HoverRow(selected: open == c.id, last: c.id == commits.last?.id && commits.count < limit && open != c.id, action: { show(c) }) {
                                Image(systemName: c.parents > 1 ? "arrow.triangle.merge" : "circle.fill").font(.system(size: c.parents > 1 ? 11 : 7)).foregroundStyle(c.local ? Color.accentColor : Color.secondary).frame(width: 16)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.subject).lineLimit(1)
                                    Text("\(c.author) · \(c.date.formatted(.relative(presentation: .named))) · \(c.short)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                if c.local { StatusTag("Not pushed", .info) }
                                if c.id == commits.first?.id, c.parents == 1, c.local || s.remotes.isEmpty, app.isEmpty, s.repo.scope.isEmpty {
                                    Button("Take Back") { store.undoCommit(s, project) }.secondaryAction().controlSize(.small).disabled(store.busy[s.id] != nil || s.operation != nil).help("Undoes this commit and keeps its changes, to fix the message or add a file")
                                }
                            }
                            .contextMenu {
                                Button("Copy Commit ID") { Format.copy(c.hash) }
                                if let w = s.web, !c.local { Button("Open on \(w.host ?? "the Web")") { if let u = GitLinks.commit(w, c.hash) { NSWorkspace.shared.open(u) } } }
                            }
                            if open == c.id { detail(c); RowDivider() }
                        }
                        if commits.count >= limit { Button("Show Older") { limit += 100 }.buttonStyle(.link).padding(.vertical, 10) }
                    }
                }
            }
        } else { Loading(text: "Reading the history…") }
        Color.clear.frame(height: 0).task(id: "\(s.head ?? "")|\(s.toPush)|\(limit)|\(app)") {
            let r = s.repo, n = limit, a = app
            commits = Demo.on ? GitDemo.log : await GitWorkStore.away { GitWork.log(r, folder: a, limit: n) }
        }
    }
    private func show(_ c: GitWork.Commit) {
        file = nil; files = []
        open = open == c.id ? nil : c.id
        guard open != nil else { return }
        let r = s.repo, h = c.hash
        Task { let f = Demo.on ? GitDemo.states(Demo.shop)[0].files.dropLast() : ArraySlice(await GitWorkStore.away { GitWork.files(r, commit: h) }); if open == h { files = Array(f) } }
    }
    private func detail(_ c: GitWork.Commit) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !c.body.isEmpty { Text(c.body).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).padding(.horizontal, Metrics.cardPadding + 28).padding(.vertical, 10) }
            ForEach(files.prefix(100)) { f in
                Button { file = file == f.path ? nil : f.path } label: {
                    HStack(spacing: 10) {
                        Image(systemName: FileMark.icon(f)).font(.caption).foregroundStyle(Color(nsColor: FileMark.tone(f).color)).frame(width: 16)
                        Text(f.path).font(.caption.monospaced()).lineLimit(1).truncationMode(.head)
                        Spacer(minLength: 8)
                        if let a = f.added, let d = f.removed { PlusMinus(added: a, removed: d) }
                    }.padding(.leading, Metrics.cardPadding + 28).padding(.trailing, Metrics.cardPadding).padding(.vertical, 5).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if file == f.path { DiffBox(s: s, file: f, side: .commit(c.hash)) }
            }
            if files.count > 100 { Text("and \(files.count - 100) more files").font(.caption).foregroundStyle(.secondary).padding(.leading, Metrics.cardPadding + 54).padding(.vertical, 6) }
        }.padding(.vertical, 4).background(Color.primary.opacity(0.02))
    }
}

// MARK: - Branches

private struct BranchesView: View {
    let s: GitState, project: String, model: Model
    @ObservedObject private var store = GitWorkStore.shared
    @State private var list: [GitWork.Branch]?
    @State private var find = ""
    @State private var naming = false
    @State private var all = false
    var body: some View {
        if let list {
            let hits = list.filter { find.isEmpty || $0.name.localizedCaseInsensitiveContains(find) }, shown = all || !find.isEmpty ? hits : Array(hits.prefix(12))
            SectionCard(title: "Branches", detail: "\(list.count)") {
                HStack(spacing: 8) {
                    if list.count > 8 { SearchInput("Find a branch", text: $find).frame(maxWidth: 180) }
                    Button("New Branch…") { naming = true }.secondaryAction().controlSize(.small).disabled(locked || s.head == nil)
                }
            } content: {
                VStack(spacing: 0) {
                    ForEach(shown) { b in row(b, last: b.id == shown.last?.id && shown.count == hits.count) }
                    if find.isEmpty, hits.count > 12 { ShowAllButton(count: hits.count, expanded: all) { all.toggle() } }
                    if hits.isEmpty { Text(list.isEmpty ? "The first commit makes the first branch." : "No branch matches.").foregroundStyle(.secondary).padding(Metrics.cardPadding) }
                }
            }
            .sheet(isPresented: $naming) { NewBranchSheet(s: s, project: project, model: model) }
        } else { Loading(text: "Reading the branches…") }
        Color.clear.frame(height: 0).task(id: "\(s.head ?? "")|\(s.branch ?? "")|\(s.upstream ?? "")|\(s.fetched?.timeIntervalSince1970 ?? 0)|\(s.ahead)|\(store.busy[s.id] == nil)") {
            let r = s.repo; list = Demo.on ? GitDemo.branches : await GitWorkStore.away { GitWork.branches(r) }
        }
    }
    private var locked: Bool { store.busy[s.id] != nil || s.operation != nil }
    private func row(_ b: GitWork.Branch, last: Bool) -> some View {
        HoverRow(selected: b.current, last: last) {
            Image(systemName: b.current ? "checkmark.circle.fill" : b.remote != nil ? "cloud" : "arrow.triangle.branch").foregroundStyle(b.current ? Color(nsColor: Tone.good.color) : .secondary).frame(width: 18)
                .help(b.current ? "The branch you're on" : b.remote.map { "Only on \($0); switching makes a copy here" } ?? "On this Mac")
            VStack(alignment: .leading, spacing: 2) {
                Text(b.name).fontWeight(b.current ? .semibold : .medium).lineLimit(1).truncationMode(.middle)
                Text("\(b.subject) · \(b.date.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if b.ahead > 0 { Chip("arrow.up", "\(b.ahead)", .info, help: "Commits to push").fixedSize() }
            if b.behind > 0 { Chip("arrow.down", "\(b.behind)", .info, help: "Commits to pull").fixedSize() }
            if b.gone { Chip("", "Deleted on the remote", .neutral).fixedSize() }
            if let f = b.folder {
                Button("Open") { model.openProject(f) }.secondaryAction().controlSize(.small).help("Checked out in \((f as NSString).abbreviatingWithTildeInPath); a branch can only be open in one folder")
            } else if !b.current {
                Button("Switch") { switchTo(b) }.secondaryAction().controlSize(.small).disabled(locked)
            }
            MoreMenu(help: "More") {
                Button("Copy Name") { Format.copy(b.name) }
                if let w = s.web, b.remote != nil || b.upstream != nil, !b.gone { Button("Open a Pull Request…") { if let u = GitLinks.compare(w, b.name) { NSWorkspace.shared.open(u) } } }
                if !b.current, b.remote == nil, b.folder == nil {
                    Divider()
                    Button("Delete…") { delete(b) }.disabled(locked)
                }
            }.controlSize(.small)
        }
    }
    private func switchTo(_ b: GitWork.Branch) {
        let r = s.repo
        GitAsk.move(s, project, model, to: b.name) { try GitWork.switchTo(r, b, leave: $0) }
    }
    private func delete(_ b: GitWork.Branch) {
        let a = NSAlert(), r = s.repo
        a.messageText = "Delete \(b.name) from this Mac?"; a.informativeText = "Only if all its commits are in another branch; otherwise it's kept. A copy on the remote stays there."
        a.addButton(withTitle: "Delete"); a.addButton(withTitle: "Cancel")
        guard model.ask(a) else { return }
        Task { _ = await store.perform(s, project, label: "Deleting \(b.name)…", done: ("Deleted \(b.name)", "")) { try GitWork.delete(r, b) } }
    }
}

struct NewBranchSheet: View {
    let s: GitState, project: String, model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var base = ""
    @State private var bases: [String] = []
    var body: some View {
        SheetFrame(title: "New Branch", symbol: "arrow.triangle.branch", subtitle: "A branch keeps new work apart until it's ready. It stays on this Mac until you publish it.") {
            TextField("Name, such as feature/gift-cards", text: Binding(get: { name }, set: { name = GitWork.tidy($0) })).inputField().onSubmit(make)
            LabeledContent("Start from") { MenuPicker(options: [""] + bases, selection: $base) { $0.isEmpty ? "\(s.place), where you are" : $0 } }
        } footer: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
            Button("Create and Switch") { make() }.keyboardShortcut(.defaultAction).primaryAction().disabled(name.isEmpty)
        }
        .frame(width: 460)
        .task {
            let r = s.repo, here = s.branch
            let l = Demo.on ? GitDemo.branches : await GitWorkStore.away { GitWork.branches(r) }
            // A remote's main is often newer than the one here.
bases = l.filter { $0.name != here }.prefix(30).map { b in (b.remote.map { $0 + "/" } ?? "") + b.name }
        }
    }
    private func make() {
        let r = s.repo, n = name, b = base
        guard !n.isEmpty else { return }
        dismiss()
        if b.isEmpty { // the same commit, so the files stay as they are and nothing needs asking
            Task { _ = await GitWorkStore.shared.perform(s, project, label: "Making \(n)…", done: ("Now on \(n)", "Publish it when you want it on the remote.")) { _ = try GitWork.create(r, n) } }
        } else { GitAsk.move(s, project, model, to: n) { try GitWork.create(r, n, from: b, leave: $0) } }
    }
}

private struct RemoteSheet: View {
    let s: GitState, project: String
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var problem: String?
    var body: some View {
        SheetFrame(title: "Add a Remote", symbol: "link", subtitle: "Make an empty repository on GitHub, GitLab or wherever you keep code, then paste its address. Nothing is sent until you press Publish.") {
            TextField("https://github.com/you/project.git", text: $url).inputField()
            if let problem { Text(problem).font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color)) }
        } footer: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
            Button("Add") {
                guard !Demo.on else { dismiss(); return }
                let r = s.repo, u = url
                Task {
                    if let p = await GitWorkStore.away({ () -> String? in do { try GitWork.addRemote(r, url: u); return nil } catch { return error.localizedDescription } }) { problem = p }
                    else { await GitWorkStore.shared.refresh(project); dismiss() }
                }
            }.keyboardShortcut(.defaultAction).primaryAction().disabled(url.isEmpty)
        }.frame(width: 480)
    }
}

// MARK: - Set aside

/// Changes left on a branch (git's stash) and the copies Devtop saved before something risky.
private struct SetAsideView: View {
    let s: GitState, project: String, model: Model
    @ObservedObject private var store = GitWorkStore.shared
    @State private var stashes: [GitWork.Stash]?
    @State private var copies: [Checkpoint.Saved] = []
    var body: some View {
        if let stashes {
            if stashes.isEmpty, copies.isEmpty {
                ProjectTabEmpty(symbol: "tray", title: "Nothing set aside", text: "Changes you leave on a branch when switching wait here, and so do the copies saved before you discard something.") { EmptyView() }
            }
            if !stashes.isEmpty {
                SectionCard("Changes left on a branch", detail: "\(stashes.count)") {
                    VStack(spacing: 0) {
                        ForEach(stashes) { x in
                            HoverRow(last: x.id == stashes.last?.id) {
                                Image(systemName: "tray.full").foregroundStyle(.secondary).frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(x.left ? "Left on \(x.branch ?? "a branch")" : x.message.isEmpty ? "Stashed on \(x.branch ?? "a branch")" : x.message).lineLimit(1)
                                    Text("\(x.files) \(x.files == 1 ? "file" : "files") · \(x.branch ?? "no branch") · \(x.date.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Button("Bring Back") { let r = s.repo; Task { _ = await store.perform(s, project, label: "Bringing them back…", done: ("Your changes are back", "")) { try GitWork.bringBack(r, x) } } }
                                    .secondaryAction().controlSize(.small).disabled(locked).help(x.branch != nil && x.branch != s.branch ? "Puts them into \(s.place). They were left on \(x.branch!)." : "Puts them back into your files")
                            }
                        }
                    }
                }
            }
            if !copies.isEmpty {
                SectionCard("Saved copies", detail: "only on this Mac") {
                    VStack(spacing: 0) {
                        ForEach(copies.prefix(15)) { c in
                            HoverRow(last: c.id == copies.prefix(15).last?.id) {
                                Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary).frame(width: 18)
                                Text(c.date.formatted(date: .abbreviated, time: .shortened))
                                Text(String(c.ref.dropFirst(Checkpoint.prefix.count)).components(separatedBy: "/").first ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 8)
                                Button("Restore…") { restore(c) }.secondaryAction().controlSize(.small).disabled(locked)
                            }
                        }
                    }
                }
            }
        } else { Loading(text: "Looking…") }
        Color.clear.frame(height: 0).task(id: "\(s.stashes)|\(s.files.count)|\(store.busy[s.id] == nil)") {
            let r = s.repo
            let x = Demo.on ? ([.init(commit: "a1", branch: "main", date: Date().addingTimeInterval(-86400), message: "", left: true, files: 3)], []) : await GitWorkStore.away { (GitWork.stashes(r), Checkpoint.list(r.root)) }
            stashes = x.0; copies = x.1
        }
    }
    private var locked: Bool { store.busy[s.id] != nil || s.operation != nil }
    private func restore(_ c: Checkpoint.Saved) {
        let a = NSAlert(), r = s.repo
        a.messageText = "Put back the files as they were on \(c.date.formatted(date: .abbreviated, time: .shortened))?"
        a.informativeText = "They replace the files in your folder; files added since stay. How it is now is saved as another copy first."
        a.addButton(withTitle: "Restore"); a.addButton(withTitle: "Cancel")
        guard model.ask(a) else { return }
        Task { _ = await store.perform(s, project, label: "Restoring…", done: ("Files restored", "How they were a moment ago is the newest saved copy.")) { try GitWork.restore(r, c) } }
    }
}
