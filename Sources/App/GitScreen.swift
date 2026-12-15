import AppKit
import Engine
import SwiftUI

/// Every project's repositories in one list: what isn't committed, pushed or pulled yet, across all of them.
struct GitScreen: View {
    @ObservedObject var model: Model
    @ObservedObject var stacks: StackStore
    @ObservedObject private var store = GitWorkStore.shared
    @State private var projects: [String] = []
    @State private var loaded = false
    @State private var allQuiet = false
    @State private var picked = Pick.all
    enum Pick: String { case all, changed, push, pull }
    struct Entry: Identifiable { let project: String, state: GitState; var id: String { state.id } }

    var body: some View {
        let all = entries, q = model.query.lowercased()
        let hits = all.filter { e in
            (q.isEmpty || GitWorkStore.name(e.project, e.state).lowercased().contains(q) || e.state.place.lowercased().contains(q)) &&
            (picked == .all || picked == .changed && !e.state.files.isEmpty || picked == .push && e.state.toPush > 0 || picked == .pull && e.state.behind > 0)
        }
        let busy = hits.filter(\.state.needsAttention), quiet = hits.filter { !$0.state.needsAttention }
        Group {
            if !loaded && all.isEmpty { Loading(text: "Reading your repositories…") }
            else if all.isEmpty { Empty(title: "No repositories yet", icon: "arrow.triangle.branch", text: "Projects kept in git show here: saved ones, running ones, and those in \((folder as NSString).abbreviatingWithTildeInPath).") }
            else {
                Screen {
                    summary(all)
                    if let n = store.sweepNote {
                        HStack(alignment: .top) {
                            Notice(symbol: n.tone == .good ? "checkmark.circle.fill" : "info.circle.fill", tone: n.tone, title: n.title, text: n.text)
                            IconButton("xmark", "Close") { store.sweepNote = nil }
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
        .task {
            while !Task.isCancelled {
                let saved = stacks.stacks.map(\.root), running = model.digests.digest.projects.map(\.root), folder = folder
                let list = Demo.on ? Demo.git.keys.sorted() + [Demo.dev + "/docs"] : await GitWorkStore.away { Self.projects(saved: saved, running: running, folder: folder) }
                if list != projects { projects = list }
                await store.refresh(all: list); loaded = true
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
        let pull = all.filter { GitWorkStore.pullable($0.state) }.count
        return HStack(spacing: 8) {
            if let w = store.sweep { ProgressView().controlSize(.small); Text("\(w.done) of \(w.of)").font(.caption).monospacedDigit().foregroundStyle(.secondary) }
            if pull > 0 { Button("Pull \(pull)") { store.pullAll(all.map { ($0.project, $0.state) }) }.secondaryAction().help("Brings in the remote's commits for the repositories with nothing changed here. The others are left for you.") }
            Button("Fetch All") { store.fetchAll(all.map { ($0.project, $0.state) }) }.secondaryAction().help("Asks every remote what's new. Your files aren't changed.")
        }.controlSize(.small).disabled(store.sweep != nil)
    }
    private func table(_ list: [Entry]) -> some View {
        VStack(spacing: 0) {
            ForEach(list) { e in
                let s = e.state
                HoverRow(last: e.id == list.last?.id, action: { open(e) }) {
                    Image(systemName: s.repo.kind == .submodule ? "shippingbox" : s.repo.kind == .worktree ? "arrow.triangle.branch" : "folder").foregroundStyle(.secondary).frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(GitWorkStore.name(e.project, s)).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Text(s.last.map { "\($0.subject) · \($0.date.formatted(.relative(presentation: .named)))" } ?? "No commits yet").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(s.place).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 190, alignment: .trailing)
                    if store.busy[s.id] != nil { ProgressView().controlSize(.mini) }
                    RepoTags(s: s)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
        }
    }
    private func open(_ e: Entry) { model.repoRequest = e.id; model.openProject(e.project, tab: .git) }
}
