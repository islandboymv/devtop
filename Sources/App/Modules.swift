import AppKit
import Engine
import SwiftUI

/// Optional parts of Devtop. A module that is off has no screen, no menu entries and does no background work.
/// Overview, Projects, Servers, Processes and Diagnose are always on.
enum Module: String, CaseIterable, Identifiable {
    case stacks, registry, agents, domains, docker, databases, brew, herd, models, network, history, alerts, storage, git, mail, ssh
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
        case .network: "Network per process"
        case .history: "History"
        case .alerts: "Alerts"
        case .storage: "Storage and cleanup"
        case .mail: "Mail inbox"
        case .ssh: "SSH servers"
        case .git: "Git status"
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
        case .herd: "Sites served by Laravel Herd, on Servers, with HTTPS, PHP version and logs."
        case .network: "Traffic per process and who each process talks to. Runs nettop only while Network is open."
        case .history: "CPU and memory per project for 30 days, build and test times, and response times for servers you watch."
        case .alerts: "Notices processes stuck at high CPU or with memory that keeps climbing."
        case .storage: "What developer caches and build folders use, and what is safe to clean."
        case .mail: "Catches the email your projects send on 127.0.0.1, port 8135, so you can read it in Devtop and nothing reaches real inboxes."
        case .ssh: "The servers in your ~/.ssh/config: whether each answers, one click into a terminal, and tunnels to their databases that start and stop with your projects. Reads only the config and public keys."
        case .git: "Branch and changed files for each project, refreshed every 20 seconds while visible."
        }
    }
    /// One line for the list; the full summary is the row's tooltip.
    var short: String {
        switch self {
        case .stacks: "Start a project's whole stack in one click"
        case .registry: "Give each project its own ports"
        case .agents: "Sessions, timeline and anything left running"
        case .git: "Branch and changed files on each project"
        case .domains: "shop.test with trusted HTTPS for any project"
        case .docker: "Containers by compose project"
        case .herd: "Herd sites with HTTPS and PHP version"
        case .databases: "Database servers, sizes and who uses them"
        case .brew: "brew services: start, stop and logs"
        case .models: "Loaded Ollama models and their memory"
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
        ("Running", [.domains, .docker, .herd, .databases, .brew, .models, .mail, .ssh]),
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
        ForEach(Module.groups, id: \.0) { group in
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

/// Shown once, on first launch: what this Mac is used for (cards ticked from what Devtop found, which pick the parts of
/// Devtop to switch on), the projects to keep (Herd's and Valet's sites included), .test addresses for them, and the
/// coding agents to connect. Every step can be skipped and changed later.
struct WelcomeSheet: View {
    let model: Model
    @ObservedObject var store: ModuleStore
    @Environment(\.dismiss) private var dismiss
    @State private var step = Demo.on ? UserDefaults.standard.integer(forKey: "demoWelcomeStep") : 0 // demo: -demoWelcomeStep 1 for stills
    @State private var folder = WelcomeSheet.guessFolder()
    @State private var found: [Stack]?           // nil while looking
    @State private var picked: Set<String> = []  // project roots
    @State private var domains = true
    @State private var used: [String: Int] = [:]
    @State private var kinds: [LineupKind] = []
    @State private var ticked: Set<String> = []
    @State private var imported: [(root: String, from: String)] = []
    @State private var customize = false

    /// The first usual projects folder that exists, or ~/dev.
    static func guessFolder() -> String {
        let home = NSHomeDirectory()
        let names = ["dev", "Developer", "Projects", "projects", "code", "Code", "src", "Sites", "workspace", "repos", "GitHub"]
        return names.map { home + "/" + $0 }.first { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: $0, isDirectory: &d) && d.boolValue } ?? home + "/dev"
    }
    private var chosen: [Stack] { (found ?? []).filter { picked.contains($0.root) } }
    /// The part a project's address points at: its web part, else the first with a port.
    static func webPart(_ s: Stack) -> StackPart? {
        s.parts.first { ["web", "frontend", "app", "site", "client"].contains($0.name.lowercased()) && $0.port != nil } ?? s.parts.first { $0.port != nil }
    }

    var body: some View {
        Group {
            switch step {
            case 0: lineup
            case 1: projects
            case 2: addresses
            case 3: agents
            default: done
            }
        }
        .frame(width: 640)
        .interactiveDismissDisabled()
        .task(id: folder) { await look() }
    }

    private var agentApps: Bool { AssistantApp.all.contains { $0.isInstalled(home: NSHomeDirectory()) } }
    private func after(_ s: Int) -> Int {
        switch s {
        case 0: return 1
        case 1: return chosen.isEmpty ? (agentApps ? 3 : 4) : 2
        case 2: return agentApps ? 3 : 4
        default: return 4
        }
    }

    // Step 0: what this Mac is used for
    private var lineup: some View {
        SheetFrame(title: "Welcome to Devtop", symbol: nil,
                   subtitle: "Here is what Devtop found on this Mac. Ticked cards switch on what helps with them; untick anything you don't use.") {
            VStack(alignment: .leading, spacing: 12) {
                if kinds.isEmpty { ProgressView().frame(maxWidth: .infinity, minHeight: 300) }
                else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(kinds) { k in
                            LineupCard(kind: k, on: Binding(get: { ticked.contains(k.id) }, set: { if $0 { ticked.insert(k.id) } else { ticked.remove(k.id) } }))
                        }
                    }
                }
                if !Brew.installed && !kinds.isEmpty && !Demo.on {
                    // Devtop needs nothing else, but Homebrew is how it installs servers and tools.
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "mug").foregroundStyle(.secondary).frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Homebrew isn't installed").font(.callout.weight(.semibold))
                            Text("Devtop works without it. With it, Devtop can also set up database servers, Redis and Xdebug for you.").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("Install in Terminal") { Integrations.run(HomebrewSetup.command, in: Integrations.terminal, name: "install-homebrew") }.secondaryAction().controlSize(.small)
                            .help("Runs Homebrew's own installer, from brew.sh, in a Terminal window: it asks for your password")
                    }
                    .padding(10).background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: Theme.controlBorder)))
                }
                HStack(spacing: 6) {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text("Projects in \((folder as NSString).abbreviatingWithTildeInPath)").foregroundStyle(.secondary)
                    Button("Change…") { choose() }.buttonStyle(.link)
                    Spacer()
                    if !imported.isEmpty {
                        Label("\(imported.count) more from \(Set(imported.map(\.from)).sorted().joined(separator: " and "))", systemImage: "arrow.down.circle")
                            .foregroundStyle(.secondary).help(imported.map { ($0.root as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n"))
                    }
                }.font(.callout)
            }
        } footer: {
            Button("Skip Setup") { finish() }.secondaryAction()
            Button("Continue") { step = after(0) }.keyboardShortcut(.defaultAction).primaryAction()
        }
        .task {
            let folder = folder
            used = Starters.used(roots: Starters.roots(model, folder: folder))
            let counts = used
            let (k, more) = await Task.detached { (Lineup.kinds(used: counts, folder: folder), Lineup.elsewhere()) }.value
            kinds = k
            ticked = Set(k.filter { $0.evidence != nil }.map(\.id))
            imported = more.filter { r in !r.root.hasPrefix(folder + "/") && !model.stacks.stacks.contains { $0.root == r.root } }
        }
    }

    // Step 3: coding agents
    private var agents: some View {
        SheetFrame(title: "Let your agents run your projects", symbol: nil,
                   subtitle: "Connected coding agents start and stop your projects, read their logs and pick free ports, the way you set them up here. They ask you before changing anything.") {
            ConnectAgents(embedded: true)
        } footer: {
            Button("Back") { step = chosen.isEmpty ? 1 : 2 }.secondaryAction()
            Button("Continue") { step = 4 }.keyboardShortcut(.defaultAction).primaryAction()
        }
    }

    // Step 4: ready
    private var done: some View {
        let on = Set(kinds.filter { ticked.contains($0.id) }.flatMap(\.modules)).union(chosen.isEmpty ? [] : [.stacks]).union(domains && !chosen.isEmpty ? [.domains] : [])
        return SheetFrame(title: "Devtop is ready", symbol: nil,
                          subtitle: chosen.isEmpty ? "Add projects any time from Projects." : "\(chosen.count) \(chosen.count == 1 ? "project is" : "projects are") on Projects, each with its own ports\(domains ? " and a .test address" : "").") {
            VStack(alignment: .leading, spacing: 12) {
                if !on.isEmpty {
                    FlowChips {
                        ForEach(Module.allCases.filter(on.contains)) { m in Chip(m.symbol, m.title, .good) }
                    }
                }
                if ticked.contains("db"), kinds.first(where: { $0.id == "db" })?.evidence == nil, Brew.installed || Demo.on {
                    HStack(spacing: 10) {
                        if let logo = DatabaseCard.logo("postgresql", side: 26) { Image(nsImage: logo).resizable().frame(width: 26, height: 26) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text("No database server yet").font(.callout.weight(.semibold))
                            Text("Make one now: any version of PostgreSQL, MySQL, MariaDB or Redis, on its own port.").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("New Database Server…") { finish(); model.section = .databases; model.newDBServer = true }.secondaryAction().controlSize(.small)
                    }
                    .padding(10).background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: Theme.controlBorder)))
                }
                DisclosureGroup("Everything Devtop can do", isExpanded: $customize) {
                    Form { ModuleList(store: store) }.formStyle(.grouped).scrollContentBackground(.hidden).frame(height: 300)
                }
                .font(.callout)
            }
        } footer: {
            Button("Back") { step = agentApps ? 3 : (chosen.isEmpty ? 1 : 2) }.secondaryAction()
            Button("Start Using Devtop") { finish() }.keyboardShortcut(.defaultAction).primaryAction()
        }
        .onAppear { applyLineup() }
    }

    /// Switches modules to match the ticked cards: on for ticked ones, off for those left unticked.
    private func applyLineup() {
        guard !Demo.on else { return }
        let want = Set(kinds.filter { ticked.contains($0.id) }.flatMap(\.modules))
        let unwanted = Set(kinds.filter { !ticked.contains($0.id) }.flatMap(\.modules)).subtracting(want)
        for m in want where m.unavailable == nil { store.set(m, true) }
        for m in unwanted { store.set(m, false) }
    }

    // Step 1: projects
    private var projects: some View {
        SheetFrame(title: "Your projects", symbol: nil,
                   subtitle: "Devtop looked for projects you can run. Tick the ones to keep on Projects: each gets its own free ports, so they can all run at once.") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text((folder as NSString).abbreviatingWithTildeInPath).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose Folder…") { choose() }.secondaryAction()
                }
                Group {
                    if let found {
                        if found.isEmpty {
                            VStack(spacing: 6) {
                                Image(systemName: "folder.badge.questionmark").font(.title).foregroundStyle(.secondary)
                                Text("No projects found here").font(.headline)
                                Text("Choose the folder you keep your projects in, or add them later from Projects › Add Project.")
                                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            }.frame(maxWidth: .infinity, maxHeight: .infinity).padding()
                        } else {
                            ScrollView {
                                VStack(spacing: 0) {
                                    ForEach(found, id: \.root) { s in row(s); if s.root != found.last?.root { Divider() } }
                                }
                            }
                        }
                    } else {
                        ProgressView("Looking for projects…").frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(height: 320)
                .contentPanel(cornerRadius: 10)
                if let found, !found.isEmpty {
                    HStack {
                        Button(picked.count == found.count ? "Untick All" : "Tick All") {
                            picked = picked.count == found.count ? [] : Set(found.map(\.root))
                        }.buttonStyle(.link)
                        Spacer()
                        Text("\(picked.count) of \(found.count) ticked").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } footer: {
            Button("Back") { step = 0 }.secondaryAction()
            Spacer()
            Button("Skip") { picked = []; step = after(1) }.secondaryAction()
            Button(chosen.isEmpty ? "Continue" : "Add \(chosen.count) \(chosen.count == 1 ? "Project" : "Projects")") { step = after(1) }
                .keyboardShortcut(.defaultAction).primaryAction()
        }
    }

    private func row(_ s: Stack) -> some View {
        Toggle(isOn: Binding(get: { picked.contains(s.root) }, set: { if $0 { picked.insert(s.root) } else { picked.remove(s.root) } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).font(.body.weight(.medium))
                Text(s.parts.map { p in p.port.map { "\(p.name) :\(String($0))" } ?? p.name }.joined(separator: " · "))
                    .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.checkbox)
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    // Step 2: addresses
    private var addresses: some View {
        SheetFrame(title: "Give them addresses?", symbol: "lock.fill",
                   subtitle: "Open your projects at a name such as https://\(chosen.first.map { DomainName.suggestion($0.name) } ?? "shop.test"), with HTTPS your browser trusts, instead of localhost and a port. It works beside Herd, Valet and Caddy.") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Give each project a .test address", isOn: $domains).toggleStyle(.switch)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(chosen.prefix(6), id: \.root) { s in
                        addressRow(s)
                    }
                    if chosen.count > 6 { Text("and \(chosen.count - 6) more").font(.caption).foregroundStyle(.secondary) }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .contentPanel(cornerRadius: 10)
                Label("macOS asks for your password twice: once to install Devtop's small network helper, once to trust its certificates. You can remove both from Domains › Setup.", systemImage: "key")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            Button("Back") { step = 1 }.secondaryAction()
            Button("Continue") { step = after(2) }.keyboardShortcut(.defaultAction).primaryAction()
        }
    }

    // (Frameworks for New Project now follow from the projects found: see finish().)
    private func addressRow(_ s: Stack) -> some View {
        let address = "https://" + DomainName.suggestion(s.name)
        let target = Self.webPart(s).map { p in p.name + " :" + String(p.port ?? 0) } ?? "no port"
        return HStack(spacing: 8) {
            Text(address).font(.callout.monospaced()).foregroundStyle(domains ? Color.accentColor : Color.secondary)
            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
            Text(target).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func look() async {
        found = nil
        if Demo.on { found = Demo.suggestions; picked = Set(Demo.suggestions.map(\.root)); return }
        let saved = Set(model.stacks.stacks.map(\.root)), registry = model.registry, taken = model.takenPorts, folder = folder
        let list = await Task.detached { () -> [Stack] in
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }
                .sorted { $0.lowercased() < $1.lowercased() }
            var used = taken
            // Sites Herd and Valet serve from elsewhere come along too.
            let more = Lineup.elsewhere().map(\.root).filter { !$0.hasPrefix(folder + "/") }
            return (names.map { folder + "/" + $0 } + more).filter { !saved.contains($0) }.compactMap { root in
                let p = StackSuggest.parts(root: root, registry: registry, taken: used)
                used.formUnion(p.compactMap(\.port))
                return p.isEmpty ? nil : Stack(root: root, parts: p)
            }
        }.value
        found = list; picked = Set(list.map(\.root))
    }

    private func choose() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "Look Here"
        p.directoryURL = URL(fileURLWithPath: folder)
        if p.runModal() == .OK, let u = p.url { folder = u.path }
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: "welcomed")
        applyLineup()
        // New Project offers the frameworks the developer's projects use first.
        if !Demo.on { Starters.save(Set(ProjectTemplate.preferred(chosen: nil, used: used).map(\.id))) }
        let add = chosen
        if !add.isEmpty, !Demo.on {
            store.set(.stacks, true)
            for s in add { model.stacks.save(s) }
            if domains {
                store.set(.domains, true)
                let local = model.localDomains
                local.setUp()
                // Link each project's address once devtopd is up (the password prompts can take a while).
                Task { @MainActor in
                    for _ in 0..<240 where !local.running { try? await Task.sleep(for: .milliseconds(500)) }
                    guard local.running else { return }
                    for s in add { if let p = Self.webPart(s), let port = p.port {
                        local.link(project: s.root, part: p.name, port: port, domains: [DomainName.suggestion(s.name)], https: true)
                    } }
                }
            }
            model.section = .projects
        }
        dismiss()
    }
}
