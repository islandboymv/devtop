import Engine
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: Model
    @State private var tab = "general"
    static let tabs: [(id: String, name: String, icon: String)] = [
        ("general", "General", "gearshape"), ("modules", "Modules", "square.grid.2x2"),
        ("integrations", "Integrations", "puzzlepiece.extension"), ("sharing", "Sharing", "globe"), ("data", "Data", "cylinder"),
    ]
    var body: some View {
        // Devtop's own tab bar: the same sliding, draggable glass as the sidebar, in place of the system toolbar tabs.
        VStack(spacing: 0) {
            Segments(options: Self.tabs.map(\.id), selection: $tab, width: 100, tall: 40) { t, on in
                let info = Self.tabs.first { $0.id == t }!
                VStack(spacing: 2) {
                    Image(systemName: info.icon).font(.system(size: 14)).frame(height: 18)
                    Text(info.name).font(.caption.weight(on ? .semibold : .regular))
                }
                .foregroundStyle(on ? Color.primary : .secondary)   // the sidebar's colours: readable on the tinted glass
            }
            .padding(.top, 4).padding(.bottom, 10)
            Group {
                switch tab {
                case "modules": Form { ModuleList(store: model.modules) }.formStyle(.grouped).settingsPage()
                case "integrations": Apps(model: model).settingsPage()
                case "sharing": SharingSettings(shares: model.shares).settingsPage()
                case "data": DataTab(model: model).settingsPage()
                default: General(model: model).settingsPage()
                }
            }
            .id(tab)
            .transition(.opacity)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .animation(Motion.screen, value: tab)
        .windowBackdrop()   // one backdrop behind the whole window, title bar included
        .settingsTitleBar()
        .navigationTitle(Self.tabs.first { $0.id == tab }?.name ?? "Settings")
        // One size for every tab: each tab is a grouped form that scrolls inside it.
        .frame(width: 560, height: 580)
        .onAppear { if Demo.on, let t = UserDefaults.standard.string(forKey: "demoOpen"), t.hasPrefix("settings-") { tab = String(t.dropFirst(9)) } }
        .onReceive(NotificationCenter.default.publisher(for: Tour.open)) { n in
            if let t = n.object as? String, t.hasPrefix("settings-") { tab = String(t.dropFirst(9)) }
        }
    }
    struct General: View {
        let model: Model
        @AppStorage("interval") private var interval = 2.0
        @AppStorage("menuBar") private var menuBar = true
        @AppStorage("notify") private var notify = false
        @AppStorage("notifyCrashes") private var notifyCrashes = true
        @AppStorage("notifyAgents") private var notifyAgents = true
        @AppStorage("backupBeforeMigrate") private var backupBeforeMigrate = true
        @AppStorage("snapshotOnBranchSwitch") private var snapshotOnBranchSwitch = true
        @AppStorage("notifyMail") private var notifyMail = true
        @AppStorage("notifyLaunches") private var notifyLaunches = true
        @AppStorage("notifyTests") private var notifyTests = true
        @AppStorage("notifyBuilds") private var notifyBuilds = true
        @AppStorage("ciOnPages") private var ciOnPages = true
        @AppStorage("cleanupReminder") private var cleanupReminder = true
        @AppStorage("notifyHealth") private var notifyHealth = true
        @AppStorage("hotKey") private var hotKey = true
        @AppStorage(DockIcon.key) private var dockIcon = true
        @AppStorage("appearance") private var appearance = "system"
        @AppStorage("compactLayout") private var compact = false
        @State private var login = SMAppService.mainApp.status == .enabled
        @State private var problem = ""
        @AppStorage(Starters.key) private var startersRaw = ""
        @State private var choosingStarters = false
        var body: some View {
            Form {
                SwiftUI.Section("General") {
                    // Light, dark or follow the Mac: also in View › Appearance. The widgets follow it unless set apart below.
                    LabeledContent("Appearance") {
                        Segments(options: Appearance.options, selection: $appearance, width: 84) { o, on in
                            Label(Appearance.title(o), systemImage: Appearance.symbol(o)).font(.callout.weight(on ? .semibold : .regular))
                                .foregroundStyle(on ? Color.primary : .secondary)
                        }
                    }
                    .onChange(of: appearance) { Appearance.apply() }
                    Toggle("Compact layout", isOn: $compact).help("Tighter cards and table rows, for more on screen. Also View › Compact (⌥⌘0).")
                    LabeledContent("Refresh every") { MenuPicker(options: [1.0, 2.0, 5.0], selection: $interval) { $0 == 1 ? "1 second" : "\(Int($0)) seconds" } }
                    if Module.git.isOn { Toggle("Check CI/CD for my projects", isOn: $ciOnPages).help("Asks GitHub (through gh) about runs while a project's page is open, and every 15 minutes for saved projects, so a failed build shows in the menu bar and widgets. Off, CI/CD is asked only when you open its tab or press Check.") }
                    Toggle("Show in menu bar", isOn: $menuBar).disabled(!dockIcon)
                        .help(dockIcon ? "Your Mac's figures and projects, a click away" : "With no Dock icon, the menu bar is how you reach Devtop. Show it in the Dock first.")
                    Toggle("Show in Dock", isOn: $dockIcon).disabled(!menuBar)
                        .help(menuBar ? "Off: Devtop lives in the menu bar. Open its window from there\(hotKey ? " or with ⌃⌥Space" : ""); closing it leaves Devtop running." : "Show Devtop in the menu bar first, so there is still a way to reach it.")
                    Toggle("Open commands from anywhere with ⌃⌥Space", isOn: $hotKey)
                    Toggle("Open at login", isOn: Binding(get: { login }, set: { on in
                        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; problem = "" } catch { problem = "macOS did not allow this: \(error.localizedDescription)" }
                        login = SMAppService.mainApp.status == .enabled
                    }))
                }
                Later { SwiftUI.Section {
                    Toggle("Port conflicts, runaway processes, leaks and leftovers", isOn: Binding(get: { notify }, set: { on in
                        if !on { notify = false } else { Notifier.enable { ok in notify = ok; problem = ok ? "" : "Allow notifications in System Settings first." } }
                    }))
                    Toggle("A project's server crashes", isOn: $notifyCrashes)
                    Toggle("A project you started is ready, or didn't start", isOn: Binding(get: { notifyLaunches }, set: { on in notifyLaunches = on; if on { Notifier.enable { _ in } } }))
                    Toggle("Tests finish", isOn: Binding(get: { notifyTests }, set: { on in notifyTests = on; if on { Notifier.enable { _ in } } }))
                    Toggle("A running server stops answering", isOn: $notifyHealth)
                    Toggle("A coding agent finishes its work", isOn: Binding(get: { notifyAgents }, set: { on in
                        notifyAgents = on; if on { Notifier.enable { _ in } }
                    }))
                    if Module.git.isOn {
                        Toggle("CI/CD finishes after you push", isOn: Binding(get: { notifyBuilds }, set: { on in notifyBuilds = on; if on { Notifier.enable { _ in } } }))
                    }
                    if Module.mail.isOn {
                        Toggle("A project sends an email", isOn: Binding(get: { notifyMail }, set: { on in notifyMail = on; if on { Notifier.enable { _ in } } }))
                    }
                    if Module.storage.isOn {
                        Toggle("Once a month, when over 1 GB is safe to clean", isOn: $cleanupReminder)
                            .help("Only a notification. Nothing is removed without asking.")
                    }
                    if !problem.isEmpty { Text(problem).font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)) }
                } header: { Text("Notifications") } footer: {
                    Text("While Devtop is in front, these show as cards in its window. When it isn't, as macOS notifications.").font(.caption).foregroundStyle(.secondary)
                } }
                Later {
                SwiftUI.Section("New Project") {
                    LabeledContent("Starters shown first") {
                        HStack {
                            Text(Starters.parse(startersRaw).map { ids in ids.isEmpty ? "None" : ProjectTemplate.all.filter { ids.contains($0.id) }.map(\.name).joined(separator: ", ") }
                                 ?? "From your projects").lineLimit(1).truncationMode(.tail).foregroundStyle(.secondary)
                            Button("Choose…") { choosingStarters = true }
                        }
                    }
                }
                SwiftUI.Section("Databases") {
                    Toggle("Back up before a migration runs", isOn: $backupBeforeMigrate)
                        .help("Devtop pauses the migration for a moment, saves the databases its .env names, then lets it continue. Backups are in Services.")
                    Toggle("Save a copy when the git branch changes", isOn: $snapshotOnBranchSwitch)
                        .help("Each branch keeps its own copy of the data. Switch back and the notification offers to restore it.")
                }
                }
                Later { WidgetSettings(); UpdateSettings(); AboutSettings() }
            }.formStyle(.grouped)
            .sheet(isPresented: $choosingStarters) { StarterChooserSheet(model: model) }
        }
    }
    struct Apps: View {
        let model: Model
        @AppStorage("editor") private var editor = ""
        @AppStorage("terminal") private var terminal = ""
        @AppStorage("portsRegistry") private var registry = ""
        @State private var takingPorts = false
        var body: some View {
            Form {
                LabeledContent("Editor") {
                    MenuPicker(options: Integrations.editors.map(\.bundle), selection: Binding(get: { Integrations.editor?.bundle ?? "" }, set: { editor = $0 })) { b in Integrations.editors.first { $0.bundle == b }?.name ?? b }
                }
                LabeledContent("Terminal") {
                    MenuPicker(options: Integrations.terminals.map(\.bundle), selection: Binding(get: { Integrations.terminal?.bundle ?? "" }, set: { terminal = $0 })) { b in Integrations.terminals.first { $0.bundle == b }?.name ?? b }
                }
                LabeledContent("Also found", value: (Integrations.gitClients + Integrations.database + Integrations.others).map(\.name).joined(separator: ", "))
                LabeledContent("Port registry") {
                    // A PORTS.md is optional: without one, Devtop keeps the list from your projects.
                    let file = Model.registryPath.hasPrefix("/") && FileManager.default.fileExists(atPath: Model.registryPath)
                    HStack(spacing: 10) {
                        Text(file ? (Model.registryPath as NSString).abbreviatingWithTildeInPath : "Kept by Devtop")
                            .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                            .frame(maxWidth: 240, alignment: .trailing).help(file ? Model.registryPath : "Your projects' ports and the ones you reserved, on Servers. Choose a PORTS.md to use your own file instead.")
                        Button("Choose…") { let p = NSOpenPanel(); p.showsHiddenFiles = true; p.allowedContentTypes = [.init(filenameExtension: "md")!]; if p.runModal() == .OK, let u = p.url { registry = u.path } }
                        if file, !Demo.on { Button("Keep in Devtop…") { takingPorts = true }.help("Bring the file's ports into Devtop, so there is one list to keep") }
                        if !file {
                            Button("Export…") {
                                let p = NSSavePanel(); p.nameFieldStringValue = "PORTS.md"
                                if p.runModal() == .OK, let u = p.url {
                                    try? PortRegistry.markdown(StackFile.load(), book: PortBookFile.load()).write(to: u, atomically: true, encoding: .utf8)
                                }
                            }.help("Save Devtop's port list as a PORTS.md you can share or keep in your projects folder")
                        }
                    }
                }
                LabeledContent("Command line tool") {
                    Button("Copy Install Command") { Format.copy("sudo ln -sf '\(Bundle.main.bundlePath)/Contents/Helpers/devtop' /usr/local/bin/devtop") }
                }
            }.formStyle(.grouped)
            .sheet(isPresented: $takingPorts) { TakeOverPortsSheet(path: Model.registryPath, model: model) }
        }
    }
    struct DataTab: View {
        let model: Model
        @State private var cleared = false
        @State private var sizes: [String: UInt64] = [:]
        private func place(_ title: String, _ detail: String, _ path: String) -> some View {
            LabeledContent {
                HStack(spacing: 10) {
                    Text(sizes[path].map { $0 == 0 ? "Empty" : ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "Not created yet")
                        .monospacedDigit().foregroundStyle(.secondary)
                    IconButton("magnifyingglass", "Show in Finder") {
                        let u = URL(fileURLWithPath: path)
                        if FileManager.default.fileExists(atPath: path) { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                        else { NSWorkspace.shared.open(u.deletingLastPathComponent()) }
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 1) { Text(title); Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            .help((path as NSString).abbreviatingWithTildeInPath)
        }
        /// Sizes of files, and of folders with everything in them; missing ones are left out.
        nonisolated static func measure(_ paths: [String]) -> [String: UInt64] {
            var out: [String: UInt64] = [:]
            let fm = FileManager.default
            for p in paths {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: p, isDirectory: &isDir) else { continue }
                if !isDir.boolValue { out[p] = (try? fm.attributesOfItem(atPath: p)[.size] as? UInt64) ?? 0; continue }
                var total: UInt64 = 0
                for f in (fm.enumerator(atPath: p)?.allObjects as? [String]) ?? [] {
                    total += (try? fm.attributesOfItem(atPath: p + "/" + f)[.size] as? UInt64) ?? 0
                }
                out[p] = total
            }
            return out
        }
        var body: some View {
            Form {
                SwiftUI.Section {
                    Text("Everything stays on this Mac. History keeps one row a minute for each project for 30 days; commands, files and environment variables are never saved.")
                        .foregroundStyle(.secondary)
                }
                // Where each kind of data lives and how much room it takes, so nothing is hidden.
                SwiftUI.Section("Stored on this Mac") {
                    place("History", "CPU, memory, builds and response times", Paths.support + "/history.sqlite")
                    place("Coding agent sessions", "What each session started and when it worked", Paths.support + "/agents.json")
                    place("Stacks", "Your saved stacks", Paths.support + "/stacks.json")
                    place("Scheduled tasks", "Your tasks and their last 20 runs", Paths.support + "/task-runs.json")
                    place("Agent fixes", "Each fix's changes, with .env files, readable only by you", Paths.support + "/fixes.json")
                    place("Stack output", "Logs of the parts Devtop started and of task runs", Paths.logs)
                    HStack {
                        Spacer()
                        Button(cleared ? "History Cleared" : "Clear History…") {
                            let a = NSAlert(); a.messageText = "Clear all history?"; a.informativeText = "This can't be undone."
                            a.addButton(withTitle: "Clear"); a.addButton(withTitle: "Cancel")
                            if model.ask(a) { model.history?.clear(); cleared = true; sizes = [:] }
                        }.disabled(cleared)
                    }
                }
                BackupSection(model: model)
            }
            .formStyle(.grouped)
            .task { sizes = await Task.detached { Self.measure([Paths.support + "/history.sqlite", Paths.support + "/agents.json", Paths.support + "/stacks.json",
                                                                Paths.support + "/task-runs.json", Paths.support + "/fixes.json", Paths.logs]) }.value }
        }
    }
}

@MainActor enum Appearance {
    static let options = ["system", "light", "dark"]
    static func title(_ o: String) -> String { o == "light" ? "Light" : o == "dark" ? "Dark" : "System" }
    static func symbol(_ o: String) -> String { o == "light" ? "sun.max" : o == "dark" ? "moon" : "circle.lefthalf.filled" }
    static func apply() {
        WidgetFeed.refresh() // the widgets follow the app's appearance
        // DEVTOP_APPEARANCE (checks and screenshots) wins over the saved choice, which it leaves alone.
        switch ProcessInfo.processInfo.environment["DEVTOP_APPEARANCE"] ?? UserDefaults.standard.string(forKey: "appearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}

/// Settings › General › Widgets: the widgets match Devtop's look, or have their own background and appearance.
struct WidgetSettings: View {
    @AppStorage(WidgetLook.matchKey) private var match = true
    @AppStorage(WidgetLook.backdropKey) private var backdrop = "solid"
    @AppStorage(WidgetLook.appearanceKey) private var appearance = "system"
    var body: some View {
        SwiftUI.Section {
            LabeledContent("Background") {
                MenuPicker(options: ["solid", "colourful", "neutral"], selection: $backdrop) { ["solid": "Solid", "colourful": "Devtop colourful", "neutral": "Devtop neutral"][$0] ?? $0 }
            }
            Toggle("Same light or dark as Devtop", isOn: $match)
            if !match {
                LabeledContent("Appearance") { MenuPicker(options: Appearance.options, selection: $appearance) { Appearance.title($0) } }
            }
        } header: { Text("Widgets") } footer: {
            Text("Add them from the desktop: right-click it and choose Edit Widgets. There are nine: Devtop, Projects, Servers, Worth a Look, Mail, Builds, Uncommitted Work, Public Links and Agents. They show what Devtop last saw, while it runs. Solid stays clearest when macOS dims the desktop.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: match) { WidgetFeed.refresh() }
        .onChange(of: backdrop) { WidgetFeed.refresh() }
        .onChange(of: appearance) { WidgetFeed.refresh() }
    }
}
