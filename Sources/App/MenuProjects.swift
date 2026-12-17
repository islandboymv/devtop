import Engine
import SwiftUI

/// The menu bar panel's projects: each saved stack with its state and the four things people do most, without opening
/// the window. Pinned projects first, then running ones.
struct MenuProjects: View {
    let model: Model
    @ObservedObject var stacks: StackStore
    @ObservedObject var health: HealthStore
    let procs: [Proc]
    let openMain: () -> Void
    @AppStorage("pinnedProjects") private var pinnedText = ""

    var body: some View {
        let place = model.board.board.places()
        let pinned = Set(pinnedText.split(separator: "\n").map(String.init))
        let list = stacks.stacks.map { s in (s, s.parts.filter { if case .stopped = stacks.state($0, s.root, procs: procs) { false } else { true } }.count) }
            .sorted { a, b in
                // The order the developer dragged their projects into, after pinned and running ones.
                let pa = place?[a.0.root] ?? .max, pb = place?[b.0.root] ?? .max
                return pa != pb && pinned.contains(a.0.root) == pinned.contains(b.0.root) && (a.1 > 0) == (b.1 > 0) ? pa < pb : (pinned.contains(a.0.root) ? 0 : 1, a.1 > 0 ? 0 : 1, a.0.name.lowercased()) < (pinned.contains(b.0.root) ? 0 : 1, b.1 > 0 ? 0 : 1, b.0.name.lowercased()) }
            // Hidden ones come back while they run.
            .filter { s, up in up > 0 || !model.board.board.isHidden(s.root) }
        if !list.isEmpty {
            InspectorSection(title: "Projects") {
                ForEach(model.groups.groups) { g in groupRow(g) }
                ForEach(list.prefix(7), id: \.0.root) { stack, up in row(stack, up) }
                if list.count > 7 {
                    Button("All \(stacks.stacks.count) projects") { model.show(.projects); openMain() }.buttonStyle(.link).font(.caption)
                }
            }
        }
    }

    private func groupRow(_ g: StackGroup) -> some View {
        let members = g.roots.compactMap { r in stacks.stacks.first { $0.root == r } }
        let parts = members.flatMap { s in s.parts.map { (s, $0) } }
        let up = parts.filter { s, p in if case .stopped = stacks.state(p, s.root, procs: procs) { false } else { true } }.count
        return HStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up").font(.caption).foregroundStyle(.secondary).frame(width: 8)
            Text(g.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if up > 0 { Text("\(up)/\(parts.count)").font(.caption).monospacedDigit().foregroundStyle(.secondary) }
            if up > 0 { IconButton("stop.fill", "Stop everything in \(g.name)") { for s in members { stacks.stop(s, model: model) } } }
            if up < parts.count { IconButton("play.fill", "Start everything in \(g.name)") { for s in members { stacks.start(s, procs: procs) } }.foregroundStyle(Color(nsColor: Tone.good.color)) }
        }.font(.callout)
    }

    private func row(_ stack: Stack, _ up: Int) -> some View {
        let crashed = stack.parts.contains { stacks.crashes[stack.root + "|" + $0.name] != nil }
        let failing = stack.parts.compactMap { health.health(stack.root, $0.name) }.first { $0.confirmed }
        let main = stack.parts.first { $0.port != nil }
        return HStack(spacing: 8) {
            Dot(tone: crashed || failing != nil ? .critical : up == 0 ? .neutral : up < stack.parts.count ? .warning : .good)
            Button { model.openProject(stack.root); openMain() } label: {
                Text(stack.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open \(stack.name)'s page")
            if crashed { StatusTag("Crashed", .critical) }
            else if let failing { StatusTag(failing.label, .critical) }
            else if up > 0 { Text("\(up)/\(stack.parts.count)").font(.caption).monospacedDigit().foregroundStyle(.secondary) }
            if up > 0, let port = main?.port {
                IconButton("safari", "Open in browser") { open(stack, port) }
            }
            IconButton("chevron.left.forwardslash.chevron.right", "Open in \(Integrations.editor?.name ?? "editor")") { Integrations.open(stack.root, in: Integrations.editor) }
            IconButton("doc.text", "Logs") { model.showProjectLogs(stack.root); openMain() }
            if up > 0 {
                IconButton("stop.fill", "Stop \(stack.name)") { stacks.stop(stack, model: model) }
            } else {
                IconButton("play.fill", "Start \(stack.name) and open it when it's ready") { LaunchStore.shared.start(stack, model: model, open: true) }.foregroundStyle(Color(nsColor: Tone.good.color))
            }
        }.font(.callout)
    }
    /// By its Devtop domain over HTTPS when it has one, else localhost.
    private func open(_ stack: Stack, _ port: UInt16) {
        if Module.domains.isOn, let r = model.localDomains.routes.first(where: { $0.enabled && $0.localPort == port }), let u = URL(string: model.localDomains.url(r)) {
            NSWorkspace.shared.open(u)
        } else if let u = URL(string: "http://localhost:\(port)") { NSWorkspace.shared.open(u) }
    }
}
