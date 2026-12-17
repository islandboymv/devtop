import AppKit
import Engine
import SwiftUI

/// Every saved copy of a project's databases on one timeline: taken by hand, before migrations, on branch switches and
/// before restores. Restore any of them, or move old ones to the Bin.
struct SnapshotTimeline: View {
    let root: String
    let model: Model
    @Binding var takeRequest: Bool // set from the page's Add menu
    @State private var items: [(DBServer, DBTools.Backup)] = []
    @State private var working = false
    @State private var note: String?
    @State private var restoring: (DBServer, DBTools.Backup)?
    @State private var all = false

    var body: some View {
        Group {
            if !items.isEmpty || !uses.isEmpty {
                SectionCard("Database snapshots", detail: note ?? (items.isEmpty ? "None yet" : "\(items.count) · \(Format.memory(items.reduce(0) { $0 + $1.1.bytes }))")) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text("Saved before migrations, when you switch branches, and whenever you take one.").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if working { ProgressView().controlSize(.small) }
                            Button("Take Snapshot") { Task { await take() } }.controlSize(.small).secondaryAction().disabled(working)
                        }
                        .padding(.bottom, 8)
                        ForEach(Array(items.prefix(all ? 50 : 6).enumerated()), id: \.element.1.path) { i, item in
                            let (s, b) = item
                            HStack(spacing: 10) {
                                Image(systemName: icon(b)).foregroundStyle(.secondary).frame(width: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(title(b)).font(.callout)
                                    Text("\(b.database) · \(b.date.formatted(date: .abbreviated, time: .shortened)) · \(Format.memory(b.bytes))").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Restore…") { restoring = (s, b) }.controlSize(.small).secondaryAction().disabled(working)
                                MoreMenu {
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: b.path)]) }
                                    Button("Move to Bin") { trash(b) }
                                }
                            }
                            .padding(.vertical, 6)
                            if i < min(items.count, all ? 50 : 6) - 1 { Divider() }
                        }
                        if items.count > 6 { Button(all ? "Show Fewer" : "Show All \(items.count)") { withAnimation(Motion.content) { all.toggle() } }.buttonStyle(.link).padding(.top, 10).frame(maxWidth: .infinity) }
                    }
                    .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 12)
                }
                .confirmationDialog(restoring.map { "Replace everything in \($0.1.database) with the snapshot from \($0.1.date.formatted(date: .abbreviated, time: .shortened))?" } ?? "",
                                    isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }), presenting: restoring) { r in
                    Button("Restore", role: .destructive) { Task { await restore(r.0, r.1) } }
                } message: { _ in Text("A snapshot of what's there now is saved first, so this can be undone.") }
            }
        }
        .task(id: root) { await load() }
        .onChange(of: takeRequest, initial: true) { _, on in if on { takeRequest = false; Task { await take() } } }
    }

    private var uses: [ProjectDB] { Demo.on ? [ProjectDB(project: "shop", engine: "postgresql", port: 5432, database: "shop")] : ProjectDB.read(root).filter { $0.database != nil } }

    private func title(_ b: DBTools.Backup) -> String {
        guard let n = DBTools.note(of: b) else { return "Snapshot" }
        if n.hasPrefix("branch-") { return "When you left \(n.dropFirst(7))" }
        return ["before-migrate": "Before a migration", "before-restore": "Before a restore", "manual": "Taken by hand"][n] ?? n
    }
    private func icon(_ b: DBTools.Backup) -> String {
        let n = DBTools.note(of: b) ?? ""
        return n.hasPrefix("branch-") ? "arrow.triangle.branch" : n == "before-migrate" ? "arrow.up.square" : n == "before-restore" ? "arrow.uturn.backward" : "camera"
    }

    private func servers() async -> [DBServer] {
        let procs = model.live.snapshot?.procs ?? []
        return await Task.detached { DBControl.all(procs: procs).databases }.value
    }
    private func load() async {
        if Demo.on {
            let s = DBServer(id: "pg", name: "dev-postgres", type: "PostgreSQL", version: "17.0", port: 5432, running: true, managed: true)
            let notes = ["branch-main", "before-migrate", "manual", "branch-feature_cart"]
            items = notes.enumerated().map { i, n in (s, DBTools.Backup(path: "/demo/shop-2026-12-0\(8 - i)T10-00-00-\(n).dump", database: "shop", date: Date().addingTimeInterval(Double(-i) * 30_000), bytes: UInt64(400 - i * 5) << 20)) }
            return
        }
        let list = await servers(), uses = uses
        items = await Task.detached {
            uses.flatMap { u -> [(DBServer, DBTools.Backup)] in
                guard let s = list.first(where: { DatabaseAnalysis.uses(u, $0) }), let db = u.database else { return [] }
                return DBTools.backups(s, db).map { (s, $0) }
            }.sorted { $0.1.date > $1.1.date }
        }.value
    }
    private func take() async {
        if Demo.on { note = "Demo mode: nothing is saved."; return }
        working = true; defer { working = false }
        let list = await servers().filter(\.running), uses = uses
        let failed = await Task.detached {
            uses.compactMap { u -> String? in
                guard let s = list.first(where: { DatabaseAnalysis.uses(u, $0) }), let db = u.database else { return u.database }
                return (try? DBTools.backup(s, db, note: "manual")) == nil ? db : nil
            }
        }.value
        note = failed.isEmpty ? "Snapshot saved." : "Couldn't save \(failed.joined(separator: ", ")); is its server running?"
        await load()
    }
    private func restore(_ s: DBServer, _ b: DBTools.Backup) async {
        if Demo.on { note = "Demo mode: nothing is changed."; return }
        working = true; defer { working = false }
        let err: String? = await Task.detached { do { try DBTools.restore(s, b.database, from: b); return nil } catch { return "\(error)" } }.value
        note = err.map { "Restore didn't work: \($0.prefix(120))" } ?? "Restored \(b.database) from \(b.date.formatted(date: .abbreviated, time: .shortened))."
        await load()
    }
    private func trash(_ b: DBTools.Backup) {
        if Demo.on { note = "Demo mode: nothing is changed."; return }
        if (try? FileManager.default.trashItem(at: URL(fileURLWithPath: b.path), resultingItemURL: nil)) != nil { note = "Moved to the Bin." }
        Task { await load() }
    }
}
