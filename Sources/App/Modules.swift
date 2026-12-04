import AppKit
import Engine
import SwiftUI

/// Optional parts of Devtop. A module that is off has no screen, no menu entries and does no background work.
/// Processes, ports, projects, the overview and Diagnose are always on.
enum Module: String, CaseIterable, Identifiable {
    case stacks, registry, agents, docker, databases, brew, herd, models, network, history, alerts, storage, git
    var id: String { rawValue }

    var title: String {
        switch self {
        case .stacks: "Stacks"
        case .registry: "Port registry"
        case .agents: "Coding agents"
        case .docker: "Docker"
        case .databases: "Databases"
        case .brew: "Homebrew services"
        case .herd: "Laravel Herd"
        case .models: "Local model servers"
        case .network: "Network per process"
        case .history: "History"
        case .alerts: "Alerts"
        case .storage: "Storage and cleanup"
        case .git: "Git status"
        }
    }
    var summary: String {
        switch self {
        case .stacks: "Start and stop everything a project needs with one click, with output saved to log files."
        case .registry: "Reads a PORTS.md that says which project owns which port, warns about clashes and shows a live board."
        case .agents: "Terminal coding agents such as Codex, Gemini CLI and Aider: what each session started, a timeline, and anything left running."
        case .docker: "Containers by compose project, with usage, logs, start, stop and restart."
        case .databases: "PostgreSQL, MySQL and Redis servers, their sizes and which projects use them. Starts and stops DBngin servers."
        case .brew: "Services started with brew services, such as PostgreSQL, Redis and nginx, with start, stop, restart and logs. Runs brew only while the screen is open."
        case .models: "Models Ollama has loaded and the memory each holds, with a button to unload one. Asks Ollama only while it runs and Overview is open."
        case .herd: "Sites served by Laravel Herd, with HTTPS, PHP version and logs."
        case .network: "Traffic per process and who each process talks to. Runs nettop only while the screen is open."
        case .history: "CPU and memory per project for 30 days, build and test times, and response times for servers you watch."
        case .alerts: "Notices processes stuck at high CPU or with memory that keeps climbing."
        case .storage: "What developer caches and build folders use, and what is safe to clean."
        case .git: "Branch and changed files for each project, refreshed every 20 seconds while visible."
        }
    }
    var symbol: String {
        switch self {
        case .stacks: "play.rectangle.on.rectangle"
        case .registry: "checklist"
        case .agents: "sparkles"
        case .docker: "shippingbox"
        case .databases: "cylinder.split.1x2"
        case .brew: "mug"
        case .herd: "globe"
        case .models: "cpu"
        case .network: "arrow.up.arrow.down"
        case .history: "chart.xyaxis.line"
        case .alerts: "bell.badge"
        case .storage: "externaldrive"
        case .git: "arrow.triangle.branch"
        }
    }
    /// Screens this module adds to the sidebar.
    var sections: [Section] {
        switch self {
        case .stacks: [.stacks]
        case .registry: [.services]
        case .agents: [.agents]
        case .docker: [.docker]
        case .databases: [.databases]
        case .brew: [.brew]
        case .herd: [.sites]
        case .network: [.network]
        case .history: [.history]
        case .storage: [.storage]
        case .alerts, .git, .models: []
        }
    }
    /// Why it can't do anything on this Mac, if so.
    var unavailable: String? {
        let fm = FileManager.default, h = NSHomeDirectory()
        switch self {
        case .docker:
            let sockets = [h + "/.docker/run/docker.sock", h + "/.orbstack/run/docker.sock", h + "/.colima/default/docker.sock", "/var/run/docker.sock"]
            let apps = ["/Applications/Docker.app", "/Applications/OrbStack.app", h + "/Applications/OrbStack.app"]
            return (sockets + apps).contains(where: fm.fileExists) ? nil : "Docker, OrbStack or Colima isn't installed."
        case .herd: return Herd.installed ? nil : "Laravel Herd isn't installed."
        case .brew: return Brew.installed ? nil : "Homebrew isn't installed."
        case .models: return Ollama.installed ? nil : "Ollama isn't installed."
        case .registry: return Paths.defaultRegistry != nil || !(UserDefaults.standard.string(forKey: "portsRegistry") ?? "").isEmpty ? nil : "No PORTS.md found. Choose one in Settings › Integrations."
        default: return nil
        }
    }
    var defaultOn: Bool { unavailable == nil }

    private var key: String { "module." + rawValue }
    /// Safe to call from any thread: background work checks this before doing anything.
    var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? defaultOn }
    func set(_ on: Bool) { UserDefaults.standard.set(on, forKey: key) }
}

/// Publishes module changes so the sidebar and screens update straight away.
@MainActor final class ModuleStore: ObservableObject {
    @Published private(set) var on: Set<Module> = Set(Module.allCases.filter(\.isOn))
    func isOn(_ m: Module) -> Bool { on.contains(m) }
    func set(_ m: Module, _ value: Bool) {
        m.set(value)
        on = Set(Module.allCases.filter(\.isOn))
    }
    func binding(_ m: Module) -> Binding<Bool> { Binding(get: { self.isOn(m) }, set: { self.set(m, $0) }) }
}

/// The module list with switches, used in Settings and on first launch.
struct ModuleList: View {
    @ObservedObject var store: ModuleStore
    var body: some View {
        ForEach(Module.allCases) { m in
            Toggle(isOn: store.binding(m)) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: m.symbol).foregroundStyle(Color.accentColor).frame(width: Metrics.icon)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.title)
                        Text(m.unavailable ?? m.summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading) // every switch lines up on the right
            }
            .toggleStyle(.switch)
        }
    }
}

/// Shown once, on first launch: pick the parts you want. Everything can be changed later in Settings.
struct WelcomeSheet: View {
    @ObservedObject var store: ModuleStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SheetFrame(title: "Welcome to Devtop", symbol: "sparkles",
                   subtitle: "Processes, ports, projects and the overview are always on. Choose the extras you want; the rest stay off and do no work. You can change this any time in Settings › Modules.") {
            ScrollView { VStack(alignment: .leading, spacing: 14) { ModuleList(store: store) }.card() }.frame(height: 420)
        } footer: {
            Button("Start Using Devtop") { UserDefaults.standard.set(true, forKey: "welcomed"); dismiss() }.keyboardShortcut(.defaultAction).primaryAction()
        }
        .frame(width: 560)
        .interactiveDismissDisabled()
    }
}
