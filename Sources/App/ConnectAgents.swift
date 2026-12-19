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
            // Apps connected before the skill existed get it once; one the developer took out stays out.
            for r in rows where r.state == .connected && DevtopSkill.folders[r.app.id] != nil && !UserDefaults.standard.bool(forKey: "skillOffered." + r.app.id) {
                if !Demo.on, ProcessInfo.processInfo.environment["DEVTOP_CHECK"] != "1" { DevtopSkill.install(r.app.id) }
                UserDefaults.standard.set(true, forKey: "skillOffered." + r.app.id)
            }
            if !Demo.on, ProcessInfo.processInfo.environment["DEVTOP_CHECK"] != "1" { DevtopSkill.refresh() }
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
    /// Inside a sheet that already explains it and has its own Connect All (the welcome): the rows alone.
    var embedded = false
    var body: some View {
        let shown = links.rows.filter { $0.state != .notInstalled }
        let connected = shown.filter { $0.state == .connected }.count
        let waiting = shown.filter { $0.state != .connected }.map(\.app)
        Group {
            if embedded {
                rows(shown, intro: false).contentPanel(cornerRadius: 10)
            } else {
                SectionCard(title: "Let your agents run your projects", detail: shown.isEmpty ? nil : "\(connected) of \(shown.count) connected") {
                    if waiting.count > 1 {
                        ActionButton("Connect All", symbol: "link", role: .primary) { links.connect(waiting) }
                            .disabled(!links.busy.isEmpty)
                    }
                    Button("How It Works") { Delegate.current?.model.showSetup(.agents) }.secondaryAction().help("Opens the setup guide on connecting agents with MCP")
                } content: { rows(shown, intro: true) }
            }
        }
        .onAppear { links.refresh() }
    }

    private func rows(_ shown: [AgentLinks.Row], intro: Bool) -> some View {
            VStack(spacing: 0) {
                if intro {
                HStack(spacing: 6) {
                    Text("Connected agents start and stop your projects, read their logs, pick free ports and read the mail they send, the way you set them up here. Claude Code and Codex also get a devtop skill, so they reach for Devtop before running a server themselves.")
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
                    SymbolMark("plus.square.dashed")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Another app")
                        Text("Any app that takes MCP servers runs: devtop mcp").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    MoreMenu { Button("Copy the devtop Skill") { Format.copy(DevtopSkill.text) }.help("For an agent that reads skills or instructions files: paste it into its skills folder as devtop/SKILL.md, or into its rules") }
                ActionButton("Copy Settings", symbol: "doc.on.doc") { Format.copy(AssistantLink.snippet(binary: links.binary)) }
                        
                        .help("Copies Devtop's entry for an app's list of MCP servers: \(AssistantLink.snippet(binary: links.binary))")
                }
            }
    }

    @ViewBuilder private func row(_ r: AgentLinks.Row) -> some View {
        let busy = links.busy.contains(r.id)
        HoverRow {
            SymbolMark(r.app.symbol)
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
            if busy { Spinner() }
            else {
                switch r.state {
                case .connected:
                    MoreMenu {
                        Button("Disconnect \(r.app.name)") { links.disconnect(r.app) }
                        Button("Show Settings File") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: r.app.path(home: NSHomeDirectory()))]) }
                    }
                    
                case .elsewhere:
                    ActionButton("Use This Copy", symbol: "arrow.triangle.2.circlepath") { links.connect([r.app]) }
                default:
                    ActionButton("Connect", symbol: "link") { links.connect([r.app]) }
                }
            }
        }
    }

    struct Ability { let symbol: String, name: String, text: String, tools: String }
    /// What Devtop's MCP tools are for. ConnectAgentsTests checks that every tool is in one.
    static let abilities: [Ability] = [
        .init(symbol: "play.fill", name: "Run projects", text: "Add a project, then start, stop and restart it or one of its parts", tools: "list_projects add_project update_project remove_project start_project stop_project restart_project review_projects add_missing_parts"),
        .init(symbol: "doc.text", name: "Logs and crashes", text: "Read output, find problems, hear at once when something breaks, and read PHP dumps", tools: "read_logs find_problems wait_for_problem read_dumps project_health"),
        .init(symbol: "number", name: "Ports", text: "List ports, see whose each one is, pick a free one, reserve one, and stop a server inside your project folders", tools: "list_ports port_owner port_registry free_port reserve_port release_port stop_port"),
        .init(symbol: "lock.fill", name: "Local domains", text: "Give a project a .test address, test it, and see the requests it served", tools: "list_domains add_domain remove_domain test_domain switch_to_domain recent_requests"),
        .init(symbol: "envelope.fill", name: "Mail", text: "Read and check the mail your projects sent to Devtop", tools: "read_mail check_mail wait_for_mail connect_mail"),
        .init(symbol: "cylinder.split.1x2", name: "Databases", text: "List your projects' databases and ask them read-only questions", tools: "list_databases query_database"),
        .init(symbol: "checkmark.seal", name: "Tests", text: "Run a project's tests and check that its pages answer", tools: "run_tests last_test_results set_smoke smoke_project"),
        .init(symbol: "slider.horizontal.3", name: "Settings and jobs", text: "Find settings missing from .env, see queue jobs, and retry failed ones", tools: "check_env fill_env_from_example list_jobs retry_failed_jobs"),
        .init(symbol: "arrow.triangle.branch", name: "Git and CI/CD", text: "See what changed and what isn't pushed, follow GitHub Actions, and read why a run failed", tools: "git_status ci_status read_ci_log"),
        .init(symbol: "clock.arrow.circlepath", name: "Checkpoints", text: "Save a copy of the code before a risky change", tools: "save_checkpoint"),
    ]
    static let toolsHelp = "What connected agents can do:\n" + abilities.map { "• \($0.name): \($0.text)" }.joined(separator: "\n") + "\nYour agent's own settings decide which of these it may do without asking you."
}
