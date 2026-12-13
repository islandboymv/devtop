import AppKit
import Engine
import SwiftUI

/// Agents and assistant apps that use Devtop's tools (`devtop mcp`): which are on this Mac, which are connected, and
/// one click to connect or disconnect each. Connecting adds Devtop to the app's own list of tool servers.
@MainActor final class AgentLinks: ObservableObject {
    static let shared = AgentLinks()
    struct Row: Identifiable, Equatable { let app: AssistantApp; var state: AssistantLink.State; var id: String { app.id } }
    @Published private(set) var rows: [Row] = []
    @Published private(set) var busy: Set<String> = []
    @Published var message: (id: String, text: String, failed: Bool)?

    /// The devtop inside this copy of the app, which is what connected apps run.
    var binary: String { Bundle.main.bundlePath + "/Contents/Helpers/devtop" }

    func refresh() {
        let bin = binary
        Task.detached {
            let rows = AssistantApp.all.map { Row(app: $0, state: AssistantLink.state($0, binary: bin)) }
            await MainActor.run { self.rows = rows }
        }
    }

    func connect(_ apps: [AssistantApp]) { change(apps, connecting: true) }
    func disconnect(_ app: AssistantApp) { change([app], connecting: false) }

    private func change(_ apps: [AssistantApp], connecting: Bool) {
        let bin = binary
        busy.formUnion(apps.map(\.id))
        Task.detached {
            var failures: [(String, String)] = []
            for app in apps {
                do {
                    if Demo.on { try await Task.sleep(for: .milliseconds(300)); continue }
                    if connecting { try AssistantLink.connect(app, binary: bin) } else { try AssistantLink.disconnect(app) }
                } catch { failures.append((app.id, error.localizedDescription)) }
            }
            let failed = failures
            await MainActor.run {
                self.busy.subtract(apps.map(\.id))
                if let f = failed.first { self.message = (f.0, f.1, true) }
                else if connecting, apps.count == 1, let r = apps[0].restart { self.message = (apps[0].id, r, false) }
                else { self.message = nil }
                if Demo.on {
                    for a in apps { if let i = self.rows.firstIndex(where: { $0.id == a.id }) { self.rows[i].state = connecting ? .connected : .available } }
                } else { self.refresh() }
            }
        }
    }
}

struct ConnectAgents: View {
    @ObservedObject var links = AgentLinks.shared
    /// Inside a sheet that already explains it (the welcome): the rows alone.
    var embedded = false
    var body: some View {
        let shown = links.rows.filter { $0.state != .notInstalled }
        let connected = shown.filter { $0.state == .connected }.count
        let waiting = shown.filter { $0.state != .connected }.map(\.app)
        Group {
            if embedded {
                VStack(alignment: .trailing, spacing: 10) {
                    rows(shown, intro: false).contentPanel(cornerRadius: 10)
                    if waiting.count > 1 {
                        ActionButton("Connect All", symbol: "link") { links.connect(waiting) }.controlSize(.small).disabled(!links.busy.isEmpty)
                    }
                }
            } else {
                SectionCard(title: "Let your agents run your projects", detail: shown.isEmpty ? nil : "\(connected) of \(shown.count) connected") {
                    if waiting.count > 1 {
                        ActionButton("Connect All", symbol: "link", role: .primary) { links.connect(waiting) }
                            .controlSize(.small).disabled(!links.busy.isEmpty)
                    }
                } content: { rows(shown, intro: true) }
            }
        }
        .onAppear { links.refresh() }
    }

    private func rows(_ shown: [AgentLinks.Row], intro: Bool) -> some View {
            VStack(spacing: 0) {
                if intro {
                HStack(spacing: 6) {
                    Text("Connected agents start and stop your projects, read their logs, pick free ports and read the mail they send, the way you set them up here.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "info.circle").foregroundStyle(.tertiary).help(Self.toolsHelp)
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 10)
                RowDivider()
                }
                ForEach(shown) { r in row(r) }
                HoverRow(last: true) {
                    AppMark(symbol: "plus.square.dashed")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Another app")
                        Text("Any app that takes MCP servers runs: devtop mcp").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    ActionButton("Copy Settings", symbol: "doc.on.doc") { Format.copy(AssistantLink.snippet(binary: links.binary)) }
                        .controlSize(.small)
                        .help("Copies Devtop's entry for an app's list of MCP servers: \(AssistantLink.snippet(binary: links.binary))")
                }
            }
    }

    @ViewBuilder private func row(_ r: AgentLinks.Row) -> some View {
        let busy = links.busy.contains(r.id)
        HoverRow {
            AppMark(symbol: r.app.symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.app.name)
                Group {
                    if let m = links.message, m.id == r.id {
                        Text(m.text).foregroundStyle(m.failed ? Color(nsColor: Tone.critical.color) : .secondary)
                    } else {
                        switch r.state {
                        case .connected: Label("Connected", systemImage: "checkmark").foregroundStyle(Color(nsColor: Tone.good.color))
                        case .elsewhere(let path): Text("Uses another copy of Devtop").foregroundStyle(Color(nsColor: Tone.warning.color)).help(path)
                        default: Text("Not connected").foregroundStyle(.secondary)
                        }
                    }
                }
                .font(.caption).lineLimit(2)
            }
            Spacer(minLength: 8)
            if busy { ProgressView().controlSize(.small) }
            else {
                switch r.state {
                case .connected:
                    MoreMenu {
                        Button("Disconnect \(r.app.name)") { links.disconnect(r.app) }
                        Button("Show Settings File") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: r.app.path(home: NSHomeDirectory()))]) }
                    }
                    .controlSize(.small)
                case .elsewhere:
                    ActionButton("Use This Copy", symbol: "arrow.triangle.2.circlepath") { links.connect([r.app]) }.controlSize(.small)
                default:
                    ActionButton("Connect", symbol: "link") { links.connect([r.app]) }.controlSize(.small)
                }
            }
        }
    }

    static let toolsHelp = """
    What connected agents can do:
    • See your projects, their parts, ports and domains
    • Start, stop and restart a project, or one part of it
    • Read a project's output and errors
    • Find problems: port clashes, crashed parts and why they failed
    • List ports, see who uses one, and pick a free port from your registry
    • Stop a server on a port, only inside your project folders
    • See recent requests through your local domains
    • Read mail your projects sent to Devtop, with its links
    • Save a git checkpoint before a risky change
    Agents ask you before anything that changes something.
    """
}

/// The square mark beside an app's name.
private struct AppMark: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
            .frame(width: 30, height: 30)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color(nsColor: Theme.controlBorder)))
    }
}
