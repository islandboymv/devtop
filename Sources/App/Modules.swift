import AppKit
import Engine
import SwiftUI

/// Optional parts of Devtop. A module that is off has no screen, no menu entries and does no background work.
/// Overview, Projects, Servers, Processes and Diagnose are always on.
enum Module: String, CaseIterable, Identifiable {
    case stacks, registry, agents, domains, docker, databases, brew, herd, models, simulators, network, history, alerts, storage, git, mail, ssh
    var id: String { rawValue }

    var title: String {
        switch self {
        case .stacks: "Stacks"
        case .registry: "Port registry"
        case .agents: "Coding agents"
        case .domains: "Local domains and HTTPS"
        case .docker: "Docker"
        case .databases: "Databases"
        case .brew: "Homebrew services"
        case .herd: "Laravel Herd"
        case .models: "Local model servers"
        case .simulators: "Simulators"
        case .network: "Network per process"
        case .history: "History"
        case .alerts: "Alerts"
        case .storage: "Storage and cleanup"
        case .mail: "Mail inbox"
        case .ssh: "SSH servers"
        case .git: "Git"
        }
    }
    var summary: String {
        switch self {
        case .stacks: "Start and stop everything a project needs with one click, from its card on Projects, with output saved to log files."
        case .registry: "Gives each project its own ports so they can all run at once, warns about clashes, and checks them against what is running on Servers. Uses your PORTS.md if you keep one; otherwise Devtop keeps the list from your projects."
        case .agents: "Terminal coding agents such as Codex, Gemini CLI and Aider: what each session started, a timeline, and anything left running."
        case .domains: "Names such as shop.test for your projects, with HTTPS that browsers trust, served by Devtop on this Mac. Works beside Herd, Valet and Caddy. Setting it up asks for your password once."
        case .docker: "Containers on Servers, by compose project, with usage, logs, start, stop and restart."
        case .databases: "Database servers on Services: new ones of any PostgreSQL, MySQL, MariaDB or Redis version, and those from DBngin, Homebrew or started by hand, with their sizes, which projects use them, start and stop."
        case .brew: "Services started with brew services, such as PostgreSQL, Redis and nginx, on Services with start, stop, restart and logs. Runs brew only while Services is open."
        case .models: "Models Ollama has loaded and the memory each holds, with a button to unload one. Asks Ollama only while it runs and Overview is open."
        case .simulators: "Booted iOS, watchOS and visionOS simulators on Overview, with the memory each uses and Shut Down. Asks Xcode's simctl only while one is running and Overview is open."
        case .herd: "Sites served by Laravel Herd, on Servers, with HTTPS, PHP version and logs."
        case .network: "Traffic per process and who each process talks to. Runs nettop only while Network is open."
        case .history: "CPU and memory per project for 30 days, build and test times, and response times for servers you watch."
        case .alerts: "Notices processes stuck at high CPU or with memory that keeps climbing."
        case .storage: "What developer caches and build folders use, and what is safe to clean."
        case .mail: "Catches the email your projects send on 127.0.0.1, port 8135, so you can read it in Devtop and nothing reaches real inboxes."
        case .ssh: "Your servers: how each is doing, what is wrong when one doesn't answer, one click into a terminal, and tunnels to their databases. Finds the ones you have used before. Never reads a private key, and signs in only when you open a server or press Check."
        case .git: "Commit, pull, push and switch branches from a project's Git tab, also when it holds several repositories, and see every project with unsaved or unpushed work on Git. Runs git on this Mac with the sign-in it already has. CI/CD shows GitHub Actions runs and their logs, read with GitHub's gh."
        }
    }
    /// One line for the list; the full summary is the row's tooltip.
    var short: String {
        switch self {
        case .stacks: "Start a project's whole stack in one click"
        case .registry: "Give each project its own ports"
        case .agents: "Sessions, timeline and anything left running"
        case .git: "Commit, pull, push, branches and CI/CD for every project"
        case .domains: "shop.test with trusted HTTPS for any project"
        case .docker: "Containers by compose project"
        case .herd: "Herd sites with HTTPS and PHP version"
        case .databases: "Database servers, sizes and who uses them"
        case .brew: "brew services: start, stop and logs"
        case .models: "Loaded Ollama models and their memory"
        case .simulators: "Booted simulators and the memory they use"
        case .network: "Traffic per process and who it talks to"
        case .history: "30 days of usage, build and test times"
        case .storage: "Developer caches and what is safe to clean"
        case .mail: "Email your projects send while you work"
        case .ssh: "Your servers, and tunnels to their databases"
        case .alerts: "Runaway CPU and memory that keeps climbing"
        }
    }
    /// Groups in the module list, in the sidebar's order.
    static let groups: [(String, [Module])] = [
        ("Work", [.stacks, .agents, .git, .registry]),
        ("Running", [.domains, .docker, .herd, .databases, .brew, .models, .simulators, .mail, .ssh]),
        ("This Mac", [.network, .history, .storage, .alerts]),
    ]

    var symbol: String {
        switch self {
        case .stacks: "play.rectangle.on.rectangle"
        case .registry: "checklist"
        case .agents: "sparkles"
        case .domains: "link"
        case .docker: "shippingbox"
        case .databases: "cylinder.split.1x2"
        case .brew: "mug"
        case .herd: "globe"
        case .models: "cpu"
        case .simulators: "iphone"
        case .network: "arrow.up.arrow.down"
        case .history: "chart.xyaxis.line"
        case .alerts: "bell.badge"
        case .storage: "externaldrive"
        case .mail: "envelope"
        case .ssh: "server.rack"
        case .git: "arrow.triangle.branch"
        }
    }
    /// Screens this module adds to the sidebar.
    var sections: [Section] {
        switch self {
        case .stacks: [.stacks]
        case .registry: [.services]
        case .agents: [.agents]
        case .domains: [.domains]
        case .docker: [.docker]
        case .databases: [.databases]
        case .brew: [.brew]
        case .herd: [.sites]
        case .network: [.network]
        case .history: [.history]
        case .storage: [.storage]
        case .mail: [.mail]
        case .ssh: [.ssh]
        case .git: [.git]
        case .alerts, .models, .simulators: []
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
        case .simulators: return Simulators.installed ? nil : "Xcode's simulators aren't installed."
        case .ssh: return fm.fileExists(atPath: SSHConfig.path) ? nil : "No ~/.ssh/config on this Mac."
        case .registry: return nil // works without a PORTS.md: Devtop keeps the list from your projects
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
        groups(Module.groups.prefix(1))
        Later { groups(Module.groups.dropFirst()) }
    }
    private func groups(_ list: ArraySlice<(String, [Module])>) -> some View {
        ForEach(list, id: \.0) { group in
            SwiftUI.Section(group.0) {
                ForEach(group.1) { m in
                    HStack(spacing: 10) {
                        Image(systemName: m.symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .opacity(m.unavailable == nil ? 1 : 0.5)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.title)
                            if let why = m.unavailable {
                                Label(why, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color)).lineLimit(1)
                            } else {
                                Text(m.short).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 12)
                        Toggle(m.title, isOn: store.binding(m)).toggleStyle(.switch).labelsHidden()   // centred beside both lines
                    }
                    .help(m.summary)
                }
            }
        }
    }
}

