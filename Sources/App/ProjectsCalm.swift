import Engine
import SwiftUI

// Projects, calm: every project is the same simple card, running or not. Its name, what it is and where it opens,
// its folder, one line of load or state, and a row of actions. Its stack, charts and notes are on its own page.

struct ProjectTile: View {
    let root: String
    let usage: ProjectUsage?
    let model: Model
    let git: GitInfo?
    @ObservedObject var stacks: StackStore
    let stack: Stack?          // saved, or suggested when `suggested`
    let suggested: Bool
    let procs: [Proc]
    let servers: [Server]
    let agents: [AgentSession]
    let open: () -> Void
    let edit: (Stack) -> Void
    @AppStorage("pinnedProjects") private var pinnedText = ""
    private var name: String { (root as NSString).lastPathComponent }
    private var isPinned: Bool { pinnedText.split(separator: "\n").contains { $0 == root } }
    /// The chips' texts in the order they're shown, for the "+n" chip's help.
    private var chipNames: [String] {
        var out: [String] = []
        if let usage {
            out.append("\(Format.memory(usage.memory)) · \(Format.cpu(usage.cpu))")
            if let e = stacks.errors(root) { out.append("\(e.count) \(e.count == 1 ? "error" : "errors")") }
        } else if let stack, !suggested { out.append("\(stack.parts.count) parts ready to start") }
        else if suggested { out.append("Suggested stack") }
        if let git, Module.git.isOn { out.append(git.summary) }
        if let a = agents.first { out.append(a.working ? "\(a.tool) working" : a.tool) }
        return out
    }

    var body: some View {
        let fw = ProjectCard.frameworks(root: root, servers: servers, usage: usage, stack: stack)
        let states = stack.map { s in s.parts.map { stacks.state($0, s.root, procs: procs) } } ?? []
        let up = states.filter { if case .ours = $0 { true } else if case .elsewhere = $0 { true } else { false } }.count
        let routes = Module.domains.isOn ? mainFirst(model.localDomains.routes.filter { $0.project == root && $0.enabled }) : []
        let url = routes.first.flatMap { URL(string: model.localDomains.url($0)) } ?? servers.lazy.compactMap(\.url).first
        VStack(alignment: .leading, spacing: 12) {
            // Who it is.
            HStack(alignment: .top, spacing: 12) {
                logo(fw)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(name).font(.headline).lineLimit(1)
                        if isPinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary).help("Pinned to the top") }
                    }
                    Text(subtitle(fw, routes: routes)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Text((root as NSString).abbreviatingWithTildeInPath).font(.caption.monospaced()).foregroundStyle(.tertiary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                status(up: up)
            }
            // One line of how it's doing: chips that don't fit are left out rather than squashed.
            ChipRow(spacing: 8) {
                if let p = stacks.preparing[root] {
                    Chip("hourglass", p, .info, help: "Its databases start first, then the project").fixedSize()
                } else if let why = stacks.blocked[root], usage == nil {
                    Chip("exclamationmark.triangle", why, .warning, help: why)
                }
                if let usage {
                    Chip("bolt", "\(Format.memory(usage.memory)) · \(Format.cpu(usage.cpu))", .neutral, help: "Memory and CPU · \(usage.procs.count) processes").fixedSize()
                    if let e = stacks.errors(root) {
                        Button { model.showProjectLogs(root); stacks.clearErrors(root) } label: {
                            Chip("exclamationmark.octagon", "\(e.count) \(e.count == 1 ? "error" : "errors")", .critical, help: e.last + "\n\nClick to open the logs").fixedSize()
                        }.buttonStyle(.plain)
                    }
                } else if let stack, !suggested, up == 0 {
                    Chip("moon", "\(stack.parts.count) \(stack.parts.count == 1 ? "part" : "parts") ready to start", .neutral)
                } else if suggested {
                    Chip("sparkles", "Suggested stack", .info, help: stack?.parts.map(\.command).joined(separator: "\n") ?? "")
                }
                if let git, Module.git.isOn {
                    Chip("arrow.triangle.branch", git.summary, git.dirty ? .warning : .neutral,
                         help: git.dirty ? "Uncommitted changes on \(git.branch)" : "On \(git.branch), nothing to commit")
                }
                if let a = agents.first { Chip("sparkles", a.working ? "\(a.tool) working" : a.tool, a.working ? .good : .neutral) }
                // "+n" when the last n chips don't fit, naming them on hover.
                let names = chipNames
                ForEach(1..<max(2, names.count + 1), id: \.self) { k in
                    Chip("", "+\(k)", .neutral, help: names.suffix(k).joined(separator: "\n")).fixedSize().layoutValue(key: ChipOverflow.self, value: k)
                }
            }
            .lineLimit(1)
            // What to do.
            HStack(spacing: 6) {
                if let stack, !stack.parts.isEmpty, !suggested {
                    let down = LaunchStore.crashed(stack, stacks)
                    if !down.isEmpty { SquareIconButton("arrow.clockwise", "Restart \(down.map(\.name).joined(separator: ", "))", tone: .good) { stacks.start(stack, parts: down, procs: procs) } }
                    if up > 0 { SquareIconButton("stop.fill", "Stop \(name)", tone: .critical) { stacks.stop(stack, model: model) } }
                    else if let usage, !servers.isEmpty { SquareIconButton("stop.fill", "Stop \(name)'s processes", tone: .critical) { model.stopProject(usage) } }
                    else { SquareIconButton("play.fill", "Start \(name) and open it when it's ready", tone: .good) { LaunchStore.shared.start(stack, model: model, open: true) } }
                } else if let usage {
                    SquareIconButton("stop.fill", "Stop \(name)'s processes", tone: .critical) { model.stopProject(usage) }
                }
                if let url { SquareIconButton("safari", "Open \(url.host ?? "in browser")") { NSWorkspace.shared.open(url) } }
                if let e = Integrations.editor { SquareIconButton("chevron.left.forwardslash.chevron.right", "Open in \(e.name)") { Integrations.open(root, in: e) } }
                if stack != nil, !suggested { SquareIconButton("doc.text", "Logs") { model.showProjectLogs(root) } }
                Spacer()
                if suggested, let stack { Button("Use Stack") { stacks.save(stack) }.secondaryAction().controlSize(.small) }
                more
            }
        }
        .padding(Metrics.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentPanel(cornerRadius: Metrics.radius)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .help("Open \(name)'s page")
    }

    private func logo(_ fw: [Framework]) -> some View {
        Group {
            if case let (main?, badge) = LogoStack.logos(fw, side: 40) {
                LogoStack(main: main, badge: badge, side: 40)
            } else {
                Image(systemName: "folder.fill").font(.system(size: 20)).foregroundStyle(.secondary)
                    .frame(width: 40, height: 40).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
            }
        }.frame(height: 40)
    }

    /// The address of the part people open comes first, not the API's.
    private func mainFirst(_ routes: [DomainRoute]) -> [DomainRoute] {
        guard let port = stack?.mainPart?.port else { return routes }
        return routes.filter { $0.localPort == port } + routes.filter { $0.localPort != port }
    }

    /// "Next.js · shop.test" or "Laravel · :8100".
    private func subtitle(_ fw: [Framework], routes: [DomainRoute]) -> String {
        let what = fw.prefix(2).map(\.name).joined(separator: " · ")
        let ports = servers.isEmpty ? [stack?.mainPart?.port].compactMap { $0 } : servers.map(\.port)
        let where_ = routes.first?.sampleHost ?? ports.first.map { ":" + String($0) }
        return [what.isEmpty ? nil : what, where_].compactMap { $0 }.joined(separator: " · ").ifEmpty("Project")
    }

    /// Running, Stopped, or what has gone wrong (the details are on the page).
    @ViewBuilder private func status(up: Int) -> some View {
        let crashed = stack?.parts.first { stacks.crashes[root + "|" + $0.name] != nil }
        let failing = stack?.parts.first { model.health.health(root, $0.name)?.confirmed == true }
        if let c = crashed { StatusTag("Crashed", .critical).help("\(c.name) stopped unexpectedly; open the page to restart it") }
        else if let f = failing { StatusTag("Not answering", .critical).help("\(f.name) is failing its health check") }
        else if usage != nil || up > 0 || !servers.isEmpty { StatusTag("Running", .good) }
        else if suggested { EmptyView() }
        else { StoppedTag(store: model.healthSummary, root: root) }
    }

    private var more: some View {
        MoreMenu(help: "More actions") {
            Button("Open Page") { open() }
            if let t = Integrations.terminal { Button("Open in \(t.name)") { Integrations.open(root, in: t) } }
            Button("Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: root)) }
            Divider()
            if Module.stacks.isOn {
                if let stack, !suggested { Button("Edit Stack…") { edit(stack) } }
                else { Button(suggested ? "Edit Suggested Stack…" : "Set Up a Stack…") { edit(stack ?? Stack(root: root, parts: [StackPart(name: "web", command: "")])) } }
            }
            Button("Fix with Agent…") {
                model.fixRequest = FixRequest(context: .init(project: name, root: root, part: nil, folder: root, command: nil, port: nil, finding: nil, output: [], problem: nil))
            }
            Button(isPinned ? "Unpin" : "Pin to Top") {
                var l = pinnedText.split(separator: "\n").map(String.init)
                if let i = l.firstIndex(of: root) { l.remove(at: i) } else { l.append(root) }
                let pin = !isPinned
                pinnedText = l.joined(separator: "\n")
                if pin { model.board.change { $0.front(root) } }
            }
            CategoryMenu(root: root, model: model)
            let hid = model.board.board.isHidden(root)
            Button(hid ? "Unhide" : "Hide") { model.board.change { $0.hide([root], !hid) } }.help(hid ? "Show it on Projects again" : "Keep it out of sight; its category says how many are hidden")
            if let r = git?.remote { Button("Open Repository") { NSWorkspace.shared.open(r) } }
            if let stack, !suggested { Menu("Add to a Group") {
                    ForEach(model.groups.groups.filter { !$0.roots.contains(stack.root) }) { g in
                        Button(g.name) { var n = g; n.roots.append(stack.root); model.groups.save(n) }
                    }
                    Button("New Group…") { model.groupRequest = StackGroup(name: "", roots: [stack.root]) }
                } }
            Divider()
            if let usage { Button("Copy Report") { Format.copy(Integrations.report(name, usage.procs, git: git)) } }
            Button("Copy Path") { Format.copy(root) }
        }
        .controlSize(.small)
    }
}

/// "Stopped", or how many setup problems the project has while it's stopped.
struct StoppedTag: View {
    @ObservedObject var store: HealthSummaryStore
    let root: String
    var body: some View {
        Group {
            if let n = store.issues[root], n > 0 { StatusTag(n == 1 ? "1 thing to set up" : "\(n) things to set up", .warning).help("Open the page to fix them in one click") }
            else { StatusTag("Stopped", .neutral) }
        }
        .task(id: root) { store.check(root) }
    }
}

private extension String {
    func ifEmpty(_ s: String) -> String { isEmpty ? s : self }
}

/// After a restart: the parts that were running last time and aren't now, with one button to start them all.
struct ResumeBanner: View {
    let model: Model
    @ObservedObject var stacks: StackStore
    @ObservedObject var live: Live
    var body: some View {
        let list = stacks.resumable(live.snapshot?.procs ?? [])
        if !list.isEmpty {
            let count = list.reduce(0) { $0 + $1.1.count }
            HStack(spacing: 12) {
                Image(systemName: "arrow.clockwise.circle.fill").font(.title2).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Pick up where you left off").fontWeight(.semibold)
                    FactLine(list.prefix(4).map { (st, parts) in (st.name, parts.map(\.name).joined(separator: ", ")) })
                        .help(list.map { "\($0.0.name): \($0.1.map(\.name).joined(separator: ", "))" }.joined(separator: "\n"))
                }
                Spacer(minLength: 12)
                Button("Not Now") { withAnimation(Motion.content) { stacks.resumeDismissed = true } }.secondaryAction()
                Button("Start \(count == 1 ? "It" : "All \(count)")") {
                    let procs = live.snapshot?.procs ?? []
                    for (st, parts) in list { stacks.start(st, parts: parts, procs: procs) }
                    withAnimation(Motion.content) { stacks.resumeDismissed = true }
                }
                .primaryAction()
            }
            .controlSize(.small)
            .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 12)
            .contentPanel(cornerRadius: Metrics.radius)
            .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(Color.accentColor.opacity(0.45)))
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }
}

/// Before moving a project to another port: every line in its .env and scripts that names the old port, old and new,
/// each with a tick, so nothing in the project changes without being seen.
struct PortMoveSheet: View {
    let move: StackStore.PendingMove
    @ObservedObject var stacks: StackStore
    let refresh: () -> Void
    @State private var skipped: Set<String> = []
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let name = (move.stack.root as NSString).lastPathComponent
        SheetFrame(title: "Move \(name) · \(move.part.name) to port \(String(move.port))", symbol: "arrow.right.circle",
                   subtitle: "Port \(String(move.part.port ?? 0)) is taken. These lines name it too, so the app and its links keep working.") {
            VStack(spacing: 0) {
                ForEach(Array(move.changes.enumerated()), id: \.element.id) { i, c in
                    HoverRow(selected: !skipped.contains(c.id), last: i == move.changes.count - 1, action: { if skipped.remove(c.id) == nil { skipped.insert(c.id) } }) {
                        Toggle("", isOn: Binding(get: { !skipped.contains(c.id) }, set: { on in if on { skipped.remove(c.id) } else { skipped.insert(c.id) } }))
                            .toggleStyle(.checkbox).labelsHidden()
                        VStack(alignment: .leading, spacing: 3) {
                            FactLine([("", c.file), ("line", "\(c.line)")])
                            Text(c.before.trimmingCharacters(in: .whitespaces)).strikethrough().foregroundStyle(Color(nsColor: Tone.critical.color))
                            Text(c.after.trimmingCharacters(in: .whitespaces)).foregroundStyle(Color(nsColor: Tone.good.color))
                        }
                        .font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                }
            }
            .contentPanel(cornerRadius: 10)
            FactLine([("Also", "Devtop's start command for \(move.part.name)")])
            if let problem { Text(problem).font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)) }
        } footer: {
            Spacer()
            Button("Cancel") { stacks.pendingMove = nil; dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
            Button("Move and Start") {
                do { try stacks.confirm(move, edits: move.changes.filter { !skipped.contains($0.id) }); refresh(); dismiss() }
                catch { problem = "A file changed since Devtop read it. Nothing was edited; try again." }
            }
            .keyboardShortcut(.defaultAction).primaryAction()
        }
        .frame(width: 560)
    }
}

/// Shows PortMoveSheet whenever a move is waiting, from any screen.
struct PortMoveHost: ViewModifier {
    @ObservedObject var stacks: StackStore
    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { stacks.pendingMove }, set: { if $0 == nil { stacks.pendingMove = nil } })) { m in
            PortMoveSheet(move: m, stacks: stacks, refresh: {})
        }
    }
}

/// New errors in a project's output: the latest line, with Show Logs and Clear.
struct ErrorStrip: View {
    let found: LogErrors.Found
    let open: () -> Void, clear: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(Color(nsColor: Tone.critical.color))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(found.count) new \(found.count == 1 ? "error" : "errors") in the logs").fontWeight(.semibold)
                Text(found.last).font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail).help(found.last)
            }
            Spacer(minLength: 8)
            Button("Clear", action: clear).secondaryAction()
            Button("Show Logs", action: open).primaryAction()
        }
        .controlSize(.small)
        .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 12)
        .contentPanel(cornerRadius: Metrics.radius)
        .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(Color(nsColor: Tone.critical.color).opacity(0.5)))
    }
}
