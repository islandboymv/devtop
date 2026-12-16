import AppKit
import Engine
import SwiftUI

/// Every project's repositories in one list: what isn't committed, pushed or pulled yet, across all of them.
struct GitScreen: View {
    @ObservedObject var model: Model
    @ObservedObject var stacks: StackStore
    @ObservedObject private var store = GitWorkStore.shared
    @ObservedObject private var ci = CIStore.shared
    @State private var projects: [String] = []
    @State private var loaded = false
    @State private var allQuiet = false
    @State private var picked = Pick.all
    @State private var unfolded: Set<String> = []
    /// The repository whose commit box is open.
    @State private var committing: String?
    enum Pick: String { case all, changed, push, pull }
    /// A project's repositories that match; `of` is how many it has.
    struct Family: Identifiable { let project: String, entries: [Entry], of: Int; var id: String { project }; var name: String { (project as NSString).lastPathComponent } }
    struct Entry: Identifiable { let project: String, state: GitState; var id: String { state.id } }

    var body: some View {
        let all = entries, q = model.query.lowercased()
        let hits = all.filter { e in
            (q.isEmpty || GitWorkStore.name(e.project, e.state).lowercased().contains(q) || e.state.place.lowercased().contains(q)) &&
            (picked == .all || picked == .changed && !e.state.files.isEmpty || picked == .push && e.state.toPush > 0 || picked == .pull && e.state.behind > 0)
        }
        // A folder of repositories is one line that opens; it's work to finish when any of them is.
        let groups = Dictionary(grouping: hits, by: \.project).map { k, v in Family(project: k, entries: v, of: all.filter { $0.project == k }.count) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let todo = { (g: Family) in g.entries.contains { $0.state.needsAttention || ci.state($0.state) == .failed } }
        let red = { (g: Family) in g.entries.contains { ci.state($0.state) == .failed } }
        let busy = groups.filter(red) + groups.filter { todo($0) && !red($0) }, quiet = groups.filter { !todo($0) }
        Group {
            if !loaded && all.isEmpty { Loading(text: "Reading your repositories…") }
            else if all.isEmpty { Empty(title: "No repositories yet", icon: "arrow.triangle.branch", text: "Projects kept in git show here: saved ones, running ones, and those in \((folder as NSString).abbreviatingWithTildeInPath).") }
            else {
                Screen {
                    summary(all)
                    if let n = store.sweepNote, store.sweepProject == nil {
                        HStack(alignment: .top) {
                            Notice(symbol: n.tone == .good ? "checkmark.circle.fill" : "info.circle.fill", tone: n.tone, title: n.title, text: n.text)
                            IconButton("xmark", "Close") { store.sweepNote = nil }
                        }.padding(Metrics.cardPadding).contentPanel(cornerRadius: Metrics.radius)
                    }
                    if let n = ci.sweepNote {
                        HStack(alignment: .top) {
                            Notice(symbol: n.tone == .good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", tone: n.tone, title: n.title, text: n.text)
                            IconButton("xmark", "Close") { ci.sweepNote = nil }
                        }.padding(Metrics.cardPadding).contentPanel(cornerRadius: Metrics.radius)
                    }
                    SectionCard(title: "Work to finish", detail: "\(busy.count)") { actions(all) } content: {
                        if busy.isEmpty {
                            Text(picked == .all && q.isEmpty ? "Everything is committed and pushed." : "Nothing matches.").foregroundStyle(.secondary).padding(Metrics.cardPadding)
                        } else { table(busy) }
                    }
                    if !quiet.isEmpty {
                        SectionCard("Nothing waiting", detail: "\(quiet.count)") {
                            VStack(spacing: 0) {
                                table(allQuiet || !q.isEmpty ? quiet : Array(quiet.prefix(5)))
                                if quiet.count > 5, q.isEmpty { RowDivider(); ShowAllButton(count: quiet.count, expanded: allQuiet) { allQuiet.toggle() } }
                            }
                        }
                    }
                }
            }
        }
        .task { if Demo.on, let r = UserDefaults.standard.string(forKey: "demoCommit") { try? await Task.sleep(for: .seconds(1.5)); committing = r } }
        .task {
            while !Task.isCancelled {
                let saved = stacks.stacks.map(\.root), running = model.digests.digest.projects.map(\.root), folder = folder
                let list = Demo.on ? Demo.git.keys.sorted() + [Demo.dev + "/docs"] : await GitWorkStore.away { Self.projects(saved: saved, running: running, folder: folder) }
                if list != projects { projects = list }
                await store.refresh(all: list)
                if !loaded, UserDefaults.standard.bool(forKey: "demoCheckCI") { ci.check(entries.map(\.state)) }
                loaded = true
                repeat { try? await Task.sleep(for: .seconds(30)) } while !NSApp.isActive && !Task.isCancelled
            }
        }
    }
    private var folder: String { model.registry?.scope ?? NSHomeDirectory() + "/dev" }
    /// Saved projects, what runs now, and the folders in the projects folder, each once.
    nonisolated static func projects(saved: [String], running: [String], folder: String) -> [String] {
        let fm = FileManager.default
        let found = ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }.sorted().map { folder + "/" + $0 }
        var seen = Set<String>()
        return (saved + running + found).filter { p in var d: ObjCBool = false; return seen.insert(p).inserted && fm.fileExists(atPath: p, isDirectory: &d) && d.boolValue }
    }
    /// A repository shows once, under the project that comes first: two apps of one monorepo share it.
    private var entries: [Entry] {
        var seen = Set<String>()
        return projects.flatMap { p in (store.states[p] ?? []).filter { seen.insert($0.id).inserted }.map { Entry(project: p, state: $0) } }
            .sorted { GitWorkStore.name($0.project, $0.state).localizedStandardCompare(GitWorkStore.name($1.project, $1.state)) == .orderedAscending }
    }

    private func summary(_ all: [Entry]) -> some View {
        let changed = all.filter { !$0.state.files.isEmpty }, push = all.filter { $0.state.toPush > 0 }, pull = all.filter { $0.state.behind > 0 }
        let oldest = all.filter { !$0.state.remotes.isEmpty }.map { $0.state.fetched ?? .distantPast }.min()
        return HStack(spacing: 0) {
            figure(.all, SummaryFigure(icon: "arrow.triangle.branch", title: "Repositories", value: "\(all.count)", "in \(Set(all.map(\.project)).count) projects", Theme.disk))
            figure(.changed, SummaryFigure(icon: "pencil.line", title: "Uncommitted", value: "\(changed.reduce(0) { $0 + $1.state.files.count })", changed.isEmpty ? "all committed" : "files in \(changed.count)", changed.isEmpty ? Theme.disk : Tone.warning.color))
            figure(.push, SummaryFigure(icon: "arrow.up", title: "To push", value: "\(push.reduce(0) { $0 + $1.state.toPush })", push.isEmpty ? "all pushed" : "commits in \(push.count)", Theme.disk))
            figure(.pull, SummaryFigure(icon: "arrow.down", title: "To pull", value: "\(pull.reduce(0) { $0 + $1.state.behind })",
                                        oldest.map { $0 == .distantPast ? "some never checked" : "checked \($0.formatted(.relative(presentation: .named)))" } ?? "no remotes", Theme.disk))
        }.card()
    }
    private func figure(_ p: Pick, _ f: SummaryFigure) -> some View {
        Button { picked = picked == p ? .all : p } label: {
            f.padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(Color.primary.opacity(picked == p && p != .all ? 0.08 : 0)))
                .overlay(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).strokeBorder(picked == p && p != .all ? Color.accentColor : .clear))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.horizontal, -8).padding(.vertical, -6).help(p == .all ? "Show every repository" : picked == p ? "Click to show every repository" : "Show only these")
    }
    private func actions(_ all: [Entry]) -> some View {
        let pull = all.filter { GitWorkStore.pullable($0.state) }.count, push = all.filter { GitWorkStore.pushable($0.state) }.count
        return HStack(spacing: 8) {
            if let w = store.sweep { ProgressView().controlSize(.small); Text("\(w.done) of \(w.of)").font(.caption).monospacedDigit().foregroundStyle(.secondary) }
            if pull > 0 { Button("Pull \(pull)") { store.pullAll(all.map { ($0.project, $0.state) }) }.secondaryAction().help("Brings in the remote's commits for the repositories with nothing changed here. The others are left for you.") }
            if push > 0 { Button("Push \(push)") { store.pushAll(all.map { ($0.project, $0.state) }, of: nil) }.secondaryAction().help("Pushes the commits of every repository that only has some to add. Nothing is force-pushed.") }
            if let w = ci.sweep { ProgressView().controlSize(.small); Text("\(w.done) of \(w.of)").font(.caption).monospacedDigit().foregroundStyle(.secondary) }
            Button("Check CI/CD") { ci.check(all.map(\.state)) }.secondaryAction().disabled(ci.sweep != nil).help("Asks GitHub how the latest runs went for the branch each repository is on")
            Button("Fetch All") { store.fetchAll(all.map { ($0.project, $0.state) }) }.secondaryAction().help("Asks every remote what's new. Your files aren't changed.")
        }.controlSize(.small).disabled(store.sweep != nil)
    }
    private func table(_ list: [Family]) -> some View {
        VStack(spacing: 0) {
            ForEach(list) { g in
                let last = g.id == list.last?.id
                if g.of == 1, let e = g.entries.first { row(e, last: last) }
                else {
                    let open = unfolded.contains(g.id) || !model.query.isEmpty
                    HoverRow(last: last && !open, action: { withAnimation(Motion.content) { if unfolded.remove(g.id) == nil { unfolded.insert(g.id) } } }) {
                        Image(systemName: "square.stack").foregroundStyle(.secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g.name).fontWeight(.medium).lineLimit(1)
                            Text(line(g)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        let l = g.entries.map(\.state), files = l.reduce(0) { $0 + $1.files.count }, push = l.reduce(0) { $0 + $1.toPush }, pull = l.reduce(0) { $0 + $1.behind }
                        if l.contains(where: { store.busy[$0.id] != nil }) { ProgressView().controlSize(.mini) }
                        let red = l.filter { ci.state($0) == .failed }.count
                        HStack(spacing: 6) {
                            if red > 0 { StatusTag("CI failed in \(red)", .critical) }
                            if files > 0 { StatusTag("\(files) changed", .warning) }
                            if push > 0 { StatusTag("\(push) to push", .info) }
                            if pull > 0 { StatusTag("\(pull) to pull", .info) }
                            if !l.contains(where: \.needsAttention) { StatusTag("All in sync", .good) }
                        }.fixedSize()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(open ? 90 : 0))
                    }
                    if open { ForEach(g.entries) { e in row(e, last: last && e.id == g.entries.last?.id, child: true) } }
                }
            }
        }
    }
    private func line(_ g: Family) -> String {
        let loose = store.shapes[g.project]?.loose ?? [], waiting = g.entries.filter(\.state.needsAttention).count
        return "\(g.of) repositories · " + (waiting == 0 ? "nothing waiting" : "\(waiting) with work to finish") + (loose.isEmpty ? "" : " · \(loose.joined(separator: ", ")) not in git")
    }
    private func row(_ e: Entry, last: Bool, child: Bool = false) -> some View {
        let s = e.state, loose = child ? [] : store.shapes[e.project]?.loose ?? []
        return HoverRow(last: last, action: { open(e) }) {
            Image(systemName: s.repo.kind == .submodule ? "shippingbox" : s.repo.kind == .worktree ? "arrow.triangle.branch" : !s.apps.isEmpty ? "square.grid.2x2" : "folder").foregroundStyle(.secondary).frame(width: 18)
                .padding(.leading, child ? 30 : 0)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(child && !s.repo.folder.isEmpty ? s.repo.folder : GitWorkStore.name(e.project, s)).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    if !s.apps.isEmpty { Chip("", "Monorepo · \(s.apps.count) \(s.apps.count == 1 ? "app" : "apps")", .neutral, help: s.apps.map { a in a.folder + (a.quiet ? "" : ": " + [a.changed > 0 ? "\(a.changed) changed" : nil, a.toPush > 0 ? "\(a.toPush) to push" : nil, a.toPull > 0 ? "\(a.toPull) to pull" : nil].compactMap { $0 }.joined(separator: ", ")) }.joined(separator: "\n")).fixedSize() }
                    if !loose.isEmpty { Chip("", "\(loose.joined(separator: ", ")) not in git", .warning, help: "Beside a repository but in none itself: its changes aren't kept or shared") }
                }
                Text(s.last.map { "\($0.subject) · \($0.date.formatted(.relative(presentation: .named)))" } ?? "No commits yet").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            SyncMark(id: s.id)
            Text(s.place).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 170, alignment: .trailing)
            RepoTags(s: s)
            quick(e)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
    }
    /// The next step for a repository, without opening it: commit what changed, else pull, else push.
    @ViewBuilder private func quick(_ e: Entry) -> some View {
        let s = e.state, files = store.ticked(s), free = store.busy[s.id] == nil && store.sweep == nil
        Group {
            if s.operation != nil || s.branch == nil { EmptyView() }
            else if !files.isEmpty {
                Button("Commit…") { committing = e.id }.secondaryAction().help("Write a message and commit from here")
                    .popover(isPresented: Binding(get: { committing == e.id }, set: { if !$0, committing == e.id { committing = nil } }), arrowEdge: .bottom) { QuickCommit(id: s.id, project: e.project, name: GitWorkStore.name(e.project, s)) { committing = nil } }
            }
            else if GitWorkStore.pullable(s) { Button("Pull \(s.behind)") { store.pull(s, e.project) }.secondaryAction().help("Brings in the remote's commits") }
            else if s.unpublishedBranch, s.toPush > 0, s.remotes.count == 1 { Button("Publish") { store.push(s, e.project) }.secondaryAction().help("Puts \(s.branch ?? "this branch") on \(s.remotes[0]) as a new branch") }
            else if GitWorkStore.pushable(s) { Button("Push \(s.ahead)") { store.push(s, e.project) }.primaryAction().help("Pushes to \(s.upstream ?? "the remote")") }
        }.controlSize(.small).disabled(!free).fixedSize()
    }
    private func open(_ e: Entry) { model.repoRequest = e.id; model.openProject(e.project, tab: .git) }
}

/// Committing from the list: the files that go in, a message, and Commit or Commit and Push. It closes once that worked.
struct QuickCommit: View {
    let id: String, project: String, name: String, done: () -> Void
    @ObservedObject private var store = GitWorkStore.shared
    @State private var head: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let s = store.state(id) {
                // Staged piece by piece: exactly that is committed, as on the project's page.
                let staged = s.files.contains(where: \.partly), files = staged ? s.files.filter(\.staged) : store.ticked(s)
                HStack(spacing: 8) { Text(name).fontWeight(.semibold); Text(s.place).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(files.prefix(6), id: \.path) { f in
                        HStack(spacing: 8) {
                            Text(f.path).font(.caption.monospaced()).lineLimit(1).truncationMode(.head)
                            Spacer(minLength: 8)
                            Text("+\(f.added ?? 0)").foregroundStyle(Color(nsColor: Tone.good.color)); Text("−\(f.removed ?? 0)").foregroundStyle(Color(nsColor: Tone.critical.color))
                        }.font(.caption.monospacedDigit())
                    }
                    if files.count > 6 { Text("and \(files.count - 6) more").font(.caption).foregroundStyle(.secondary) }
                    let left = s.files.count - files.count
                    if left > 0 { Text(staged ? "Only what you staged goes in." : "\(left) left out. Open the project to choose.").font(.caption).foregroundStyle(.secondary) }
                }
                CommitBox(s: s, project: project, files: files, staged: staged, app: nil)
                if let n = store.notes[id], n.tone != .good { Text(n.title).font(.caption).foregroundStyle(Color(nsColor: n.tone.color)) }
            }
        }
        .padding(14).frame(width: 440).background(Color(nsColor: Theme.card))
        .onAppear { head = store.state(id)?.head }
        .onChange(of: store.state(id)?.head) { _, now in if now != head { done() } }
    }
}
