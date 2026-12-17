import AppKit
import Engine
import SwiftUI

/// Follows the requests Devtop's proxy handles: page timings for each project, and stacks that sleep when idle and
/// wake on the next request.
@MainActor final class TrafficStore: ObservableObject {
    /// The newest requests, oldest first, kept across the proxy's own smaller buffer.
    @Published private(set) var entries: [AccessEntry] = []
    /// Stacks put to sleep, by root, with the parts that were running.
    @Published private(set) var sleeping: [String: [String]] = [:]
    /// Last request per "root|part".
    private var lastSeen: [String: Date] = [:]
    private var startedAt: [String: Date] = [:]
    private var timer: Timer?
    private var reading = false
    private var lastRead = Date.distantPast
    private var lastSleepCheck = Date.distantPast
    weak var model: Model?

    func start() {
        guard timer == nil else { return }
        if Demo.on { entries = Self.demo(); return }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.poll() } }
    }

    private func poll() {
        guard let model, Module.domains.isOn, model.localDomains.running, !reading else { return }
        // With no window showing, only stacks that wake on a request need following closely.
        if !model.active, -lastRead.timeIntervalSinceNow < 15, !model.stacks.stacks.contains(where: { $0.sleepAfter != nil }) { return }
        lastRead = Date()
        reading = true
        let client = model.localDomains.client
        Task {
            let fresh = await Task.detached { (try? client.logs(limit: 400)) ?? [] }.value
            reading = false
            merge(fresh)
            if Date().timeIntervalSince(lastSleepCheck) > 30 { lastSleepCheck = Date(); sleepIdle() }
        }
    }

    private func merge(_ fresh: [AccessEntry]) {
        let newest = entries.last?.time ?? .distantPast
        let known = Set(entries.suffix(400).compactMap(\.id))
        let added = fresh.filter { $0.time > newest || ($0.time == newest && !known.contains($0.id ?? "")) }
        guard !added.isEmpty, let model else { return }
        entries.append(contentsOf: added)
        if entries.count > 8000 { entries.removeFirst(entries.count - 8000) }
        let routes = Dictionary(model.localDomains.routes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for e in added {
            guard let id = e.route, let r = routes[id], let root = r.project else { continue }
            lastSeen[root + "|" + (r.part ?? "")] = e.time
            // A request to a sleeping stack (or one that sleeps when idle and isn't running): start it.
            if e.error != nil, let st = model.stacks.stacks.first(where: { $0.root == root }), st.sleepAfter != nil { wake(st) }
        }
    }

    /// Requests to one project's domains.
    func entries(for root: String) -> [AccessEntry] {
        guard let model else { return [] }
        let ids = Set(model.localDomains.routes.filter { $0.project == root }.map(\.id))
        return entries.filter { $0.route.map(ids.contains) ?? false }
    }

    func wake(_ st: Stack) {
        guard let model else { return }
        let procs = model.live.snapshot?.procs ?? []
        let names = sleeping[st.root] ?? st.parts.map(\.name)
        let parts = st.parts.filter { p in names.contains(p.name) && { if case .stopped = model.stacks.state(p, st.root, procs: procs) { true } else { false } }() }
        sleeping[st.root] = nil
        guard !parts.isEmpty else { return }
        for p in parts { startedAt[st.root + "|" + p.name] = Date() }
        model.stacks.start(st, parts: parts, procs: procs)
    }

    /// Stops stacks whose domains have had no requests for their chosen time.
    private func sleepIdle() {
        guard let model else { return }
        let procs = model.live.snapshot?.procs ?? []
        for st in model.stacks.stacks {
            guard let minutes = st.sleepAfter, sleeping[st.root] == nil else { continue }
            let routed = Set(model.localDomains.routes.filter { $0.project == st.root }.compactMap(\.part))
            guard !routed.isEmpty else { continue }
            let running = st.parts.filter { if case .ours = model.stacks.state($0, st.root, procs: procs) { true } else { false } }
            guard !running.isEmpty else { continue }
            let last = running.compactMap { p in [lastSeen[st.root + "|" + p.name], startedAt[st.root + "|" + p.name]].compactMap { $0 }.max() }.max()
                ?? { startedAt[st.root] = startedAt[st.root] ?? Date(); return startedAt[st.root]! }()
            if Date().timeIntervalSince(last) >= Double(minutes) * 60 {
                sleeping[st.root] = running.map(\.name)
                model.stacks.stop(st, parts: running, model: model)
            }
        }
    }

    func setSleep(_ root: String, minutes: Int?) {
        guard let model, var st = model.stacks.stacks.first(where: { $0.root == root }) else { return }
        st.sleepAfter = minutes
        model.stacks.save(st)
        startedAt[root] = Date()
        if minutes == nil { sleeping[root] = nil }
    }

    static func demo() -> [AccessEntry] {
        let now = Date(), paths: [(String, String, Int)] = [("GET", "/products", 180), ("GET", "/products/42", 420), ("POST", "/api/cart", 95), ("GET", "/", 60), ("GET", "/checkout", 640), ("POST", "/api/orders", 310)]
        var out: [AccessEntry] = []
        for i in 0..<240 {
            let p = paths[i % paths.count]
            let jitter = (i * 37 % 50)
            out.append(AccessEntry(time: now.addingTimeInterval(Double(i - 240) * 15), domain: p.1.hasPrefix("/api/") ? "api.shop.test" : "shop.test", route: "demo-shop", method: p.0,
                                   path: p.1.replacingOccurrences(of: "42", with: "\(40 + i % 9)"), status: i % 57 == 0 ? 500 : 200,
                                   millis: p.2 + jitter + (p.1 == "/checkout" && i > 180 ? 500 : 0), error: nil, secure: true))
        }
        return out
    }
}

/// On a project's page: how fast its pages answer, what got slower since the last commit, and sleeping when idle.
struct TrafficCard: View {
    let root: String
    let model: Model
    @ObservedObject var traffic: TrafficStore
    @State private var commit: (date: Date, subject: String)?
    @State private var all = false
    @State private var picked: String? // one domain only; nil = all of them
    @State private var bypass: [TrafficBypass] = []
    var body: some View {
        let stack = model.stacks.stacks.first { $0.root == root }
        let routed = Module.domains.isOn && !model.localDomains.routes(for: root).isEmpty
        if routed || Demo.on {
            let everything = Demo.on ? traffic.entries : traffic.entries(for: root)
            let domains = TrafficStats.domains(everything)
            // With several domains, each row says which one it's on.
            let several = domains.count > 1 || model.localDomains.routes(for: root).count > 1
            let only = picked.flatMap { domains.contains($0) ? $0 : nil }
            let list = only.map { d in everything.filter { TrafficStats.domain($0) == d } } ?? everything
            let pages = TrafficStats.pages(list)
            let slower = commit.map { TrafficStats.slowdowns(list, after: $0.date) } ?? (Demo.on ? TrafficStats.slowdowns(list, after: Date().addingTimeInterval(-900)) : [])
            SectionCard(title: "Pages", detail: list.isEmpty ? "No requests seen yet" : "\(list.count) \(list.count == 1 ? "request" : "requests") through \(only ?? (several ? "its domains" : "its address")) this session", trailing: {
                if domains.count > 1 {
                    MenuPicker(options: [nil] + domains.map(Optional.some), selection: Binding(get: { only }, set: { picked = $0; all = false })) { $0 ?? "All domains" }
                        .fixedSize().controlSize(.small)
                }
            }) {
                VStack(alignment: .leading, spacing: 0) {
                    if (list.isEmpty && !Demo.on) || !slower.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            if list.isEmpty && !Demo.on { quiet }
                            ForEach(slower.prefix(2)) { p in
                                Label {
                                    Text("\(p.method) \(several ? p.domain : "")\(p.path) got slower since \(commit.map { "“\($0.subject.prefix(50))”" } ?? "the last commit"): \(p.slower!.before) → \(p.slower!.after) ms")
                                } icon: { Image(systemName: "tortoise.fill").foregroundStyle(Color(nsColor: Tone.warning.color)) }
                                .font(.callout)
                            }
                        }
                        .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 12)
                    }
                    if !pages.isEmpty {
                        ColumnHeader(columns: [ColumnSpec(title: "Page")] + (several ? [ColumnSpec(title: "Domain", width: 180)] : []) + [ColumnSpec(title: "Requests", width: 70, alignment: .trailing), ColumnSpec(title: "Typical", width: 70, alignment: .trailing),
                                               ColumnSpec(title: "Slowest 5%", width: 80, alignment: .trailing), ColumnSpec(title: "Errors", width: 56, alignment: .trailing)])
                        let shown = Array(pages.prefix(all ? 20 : 5))
                        ForEach(shown) { p in
                            HoverRow(last: p.id == shown.last?.id && pages.count <= 5 && stack == nil) {
                                HStack(spacing: 6) { Text(p.method).font(.caption.weight(.semibold)).foregroundStyle(.secondary); Text(p.path).lineLimit(1).truncationMode(.middle) }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if several { Text(p.domain).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).frame(width: 180, alignment: .leading).help(p.domain) }
                                Text("\(p.count)").frame(width: 70, alignment: .trailing)
                                Text("\(p.p50) ms").frame(width: 70, alignment: .trailing)
                                Text("\(p.p95) ms").foregroundStyle(p.p95 > 1000 ? Color(nsColor: Tone.critical.color) : p.p95 > 400 ? Color(nsColor: Tone.warning.color) : .primary).frame(width: 80, alignment: .trailing)
                                Text(p.errors == 0 ? "–" : "\(p.errors)").foregroundStyle(p.errors > 0 ? Color(nsColor: Tone.critical.color) : Color.secondary).frame(width: 56, alignment: .trailing)
                            }.font(.callout).monospacedDigit()
                        }
                        if pages.count > 5 {
                            ShowAllButton(count: min(pages.count, 20), expanded: all) { all.toggle() }
                        }
                    }
                    if let stack {
                        if !pages.isEmpty { RowDivider() }
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text("Sleep when idle").font(.callout)
                                MenuPicker(options: [0, 15, 30, 60], selection: Binding(get: { stack.sleepAfter ?? 0 }, set: { traffic.setSleep(root, minutes: $0 == 0 ? nil : $0) })) {
                                    [0: "Never", 15: "After 15 minutes", 30: "After 30 minutes", 60: "After an hour"][$0] ?? ""
                                }
                                if traffic.sleeping[root] != nil { StatusTag("Sleeping", .neutral) }
                                Spacer()
                            }
                            Text("Stops its servers when nobody has opened its address for a while, and starts them again on the next visit. The page waits for it.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 12)
                    }
                }
            }
            .task(id: root) {
                let r = root
                commit = Demo.on ? nil : await Task.detached { Git.lastCommit(r) }.value
                let ports = portDomains
                bypass = Demo.on ? [] : await Task.detached { TrafficBypass.find(root: r, domains: ports) }.value
            }
        }
    }

    /// Each local port with a domain: its name when the domain is on, nil when it is off.
    private var portDomains: [UInt16: String?] {
        var out: [UInt16: String?] = [:]
        for r in model.localDomains.routes(for: root) {
            guard let p = URL(string: r.target)?.port.flatMap({ UInt16(exactly: $0) }), ["127.0.0.1", "localhost"].contains(URL(string: r.target)?.host ?? "") else { continue }
            if r.enabled || out[p] == nil { out[p] = r.enabled ? r.domain : String?.none }
        }
        return out
    }

    /// Why nothing shows yet: only requests through a domain are counted, and what in the project goes around it.
    @ViewBuilder private var quiet: some View {
        // The address people open first, then the API's.
        let main = model.stacks.stacks.first { $0.root == root }?.mainPart?.port
        let on = model.localDomains.routes(for: root).filter(\.enabled).sorted { ($0.localPort == main ? 0 : 1) < ($1.localPort == main ? 0 : 1) }.map(\.domain)
        let off = model.localDomains.routes(for: root).filter { !$0.enabled }.map(\.domain)
        VStack(alignment: .leading, spacing: 8) {
            Text(on.isEmpty ? "This project's domains are turned off, so its requests can't be counted."
                 : "Requests are counted when they go through \(ListFormatter.localizedString(byJoining: on)). Opening the app at localhost and its port skips that.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(bypass) { b in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(b.key) in \(b.file) names :\(b.port), not the domain")
                        Text(b.domain.map { "Point it at \($0) to see those requests here." } ?? "The domain for :\(b.port) is turned off.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "arrow.uturn.right").foregroundStyle(Color(nsColor: Tone.warning.color)) }
                .font(.callout)
                .contextMenu { Button("Open \(b.file)") { Integrations.openFile(root + "/" + b.file, line: 1) } }
            }
            HStack(spacing: 8) {
                if let d = on.first { ActionButton("Open \(d)", symbol: "safari") { if let u = URL(string: "https://\(d)") { NSWorkspace.shared.open(u) } } }
                if let f = bypass.first?.file { ActionButton("Open \((f as NSString).lastPathComponent)", symbol: "doc.text") { Integrations.openFile(root + "/" + f, line: 1) } }
                if !off.isEmpty { ActionButton("Turn On in Domains", symbol: "link") { model.show(.domains) } }
            }
            .controlSize(.small)
        }
    }
}
