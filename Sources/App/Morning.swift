import AppKit
import Engine
import SwiftUI

/// What changed while you were away, one line each: branches behind their remote (as last fetched; Devtop never
/// fetches), certificates about to expire, failed jobs, a disk that filled up, and updates for the sharing tools.
/// Shown on Overview the first time each day there is something, until dismissed.
struct MorningItem: Identifiable, Equatable {
    enum Go: Equatable { case project(String), storage, domains, settings }
    let id: String, symbol: String, tone: Tone, text: String
    var go: Go?
}

enum Morning {
    /// Built from plain values so it can be checked without the app around it.
    static func items(behind: [(root: String, branch: String, count: Int)], certificates: [CertificateInfo], ours: (CertificateInfo) -> Bool,
                      failedJobs: [(root: String, count: Int)], diskFree: UInt64, diskFreeBefore: UInt64?,
                      updates: [(tool: String, from: String, to: String)], now: Date = Date()) -> [MorningItem] {
        var out: [MorningItem] = []
        for f in failedJobs where f.count > 0 {
            out.append(.init(id: "jobs:\(f.root)", symbol: "exclamationmark.octagon", tone: .critical,
                             text: "\(ProjectName.short(f.root)) has \(f.count) failed \(f.count == 1 ? "job" : "jobs")", go: .project(f.root)))
        }
        for c in certificates {
            let days = Int(c.notAfter.timeIntervalSince(now) / 86400)
            // Devtop renews its own certificates 30 days ahead; only an expired one of those is news.
            guard days < 0 || (!ours(c) && days < 14) else { continue }
            out.append(.init(id: "cert:\(c.domain)", symbol: "lock.trianglebadge.exclamationmark", tone: days < 0 ? .critical : .warning,
                             text: days < 0 ? "The certificate for \(c.domain) has expired" : "The certificate for \(c.domain) expires in \(days) \(days == 1 ? "day" : "days")",
                             go: .domains))
        }
        if let before = diskFreeBefore, before > diskFree, before - diskFree >= 5_000_000_000 {
            out.append(.init(id: "disk", symbol: "internaldrive", tone: .warning,
                             text: "\(Format.memory(before - diskFree)) less disk space than yesterday (\(Format.memory(diskFree)) free)", go: .storage))
        }
        for b in behind where b.count > 0 {
            out.append(.init(id: "behind:\(b.root)", symbol: "arrow.down.circle", tone: .info,
                             text: "\(ProjectName.short(b.root)): \(b.branch) is \(b.count) \(b.count == 1 ? "commit" : "commits") behind its remote", go: .project(b.root)))
        }
        for u in updates {
            out.append(.init(id: "update:\(u.tool):\(u.to)", symbol: "arrow.up.circle", tone: .info, text: "\(u.tool) \(u.to) is out (you have \(u.from))", go: .settings))
        }
        return out
    }

    static func day(_ d: Date = Date()) -> String { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d) }

    /// Free disk space at the first look of each day, the last few days, to compare with.
    @MainActor static func diskFreeBefore(now free: UInt64) -> UInt64? {
        var d = UserDefaults.standard.dictionary(forKey: "diskFreeByDay") as? [String: Double] ?? [:]
        let today = day()
        if d[today] == nil, free > 0 { d[today] = Double(free); d = d.filter { $0.key >= day(Date().addingTimeInterval(-4 * 86400)) }; UserDefaults.standard.set(d, forKey: "diskFreeByDay") }
        return d.filter { $0.key < today }.max { $0.key < $1.key }.map { UInt64($0.value) }
    }
}

/// Reads what changed every ten minutes while Overview is open.
@MainActor final class MorningStore: ObservableObject {
    static let shared = MorningStore()
    @Published private(set) var items: [MorningItem] = []
    func loop(_ model: Model) async {
        while !Task.isCancelled {
            if UserDefaults.standard.string(forKey: "morningDismissed") != Morning.day() { await load(model) }
            try? await Task.sleep(for: .seconds(600))
        }
    }

    private func load(_ model: Model) async {
        let procs = model.live.snapshot?.procs ?? []
        let roots = Set(model.stacks.stacks.map(\.root) + procs.compactMap(\.projectRoot))
        model.git.refresh(Array(roots))
        let behind = roots.sorted().compactMap { r in model.git.info[r].map { (root: r, branch: $0.branch, count: $0.behind) } }
        // Failed jobs need artisan, so only running Laravel projects are asked.
        var failed: [(root: String, count: Int)] = []
        for r in Set(procs.compactMap(\.projectRoot)).sorted() where await Task.detached(operation: { !LaravelJobs.folders(r).isEmpty }).value {
            let s = await JobsSummary.load(r, stack: model.stacks.stacks.first { $0.root == r }, stacks: model.stacks, procs: procs)
            failed.append((r, s.failed))
        }
        let free = model.live.stats.diskFree
        let updates = model.shares.toolStatus.compactMap { t, s in s.newer.map { (tool: t.name, from: s.version ?? "?", to: $0) } }.sorted { $0.tool < $1.tool }
        let new = Morning.items(behind: behind, certificates: model.localDomains.certificates, ours: { $0.issuer == LocalDomainsConfig.caName },
                                failedJobs: failed, diskFree: free, diskFreeBefore: Morning.diskFreeBefore(now: free), updates: updates)
        if new != items { items = new }
    }
}

/// The card itself: nothing at all (not even spacing) when there is no news or it was hidden today.
struct MorningCard: View {
    let model: Model
    @ObservedObject var store = MorningStore.shared
    @AppStorage("morningDismissed") private var dismissed = ""
    var body: some View {
        let items = store.items
        if dismissed != Morning.day(), !items.isEmpty {
            SectionCard(title: "Since yesterday", detail: "\(items.count)", trailing: {
                SquareIconButton("xmark", "Hide until tomorrow") { withAnimation { dismissed = Morning.day() } }.controlSize(.small)
            }) {
                VStack(spacing: 0) {
                    ForEach(items) { i in
                        HoverRow(last: i.id == items.last?.id, action: i.go.map { g in { open(g) } }) {
                            Image(systemName: i.symbol).foregroundStyle(Color(nsColor: i.tone.color)).frame(width: 18)
                            Text(i.text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            if i.go != nil { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
                        }
                    }
                }
            }
        }
    }

    private func open(_ g: MorningItem.Go) {
        switch g {
        case .project(let r): model.openProject(r)
        case .storage: model.show(.storage)
        case .domains: model.show(.domains)
        case .settings: NotificationCenter.default.post(name: Tour.open, object: "settings-sharing")
        }
    }
}
