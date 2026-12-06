import Engine
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: Model
    @State private var tab = "general"
    static let tabs: [(id: String, name: String, icon: String)] = [
        ("general", "General", "gearshape"), ("modules", "Modules", "square.grid.2x2"),
        ("integrations", "Integrations", "puzzlepiece.extension"), ("data", "Data", "cylinder"),
    ]
    var body: some View {
        // Devtop's own tab bar: the same sliding, draggable glass as the sidebar, in place of the system toolbar tabs.
        VStack(spacing: 0) {
            GlassSegments(options: Self.tabs.map(\.id), selection: $tab, width: 104, height: 50) { t, on in
                let info = Self.tabs.first { $0.id == t }!
                VStack(spacing: 3) {
                    Image(systemName: info.icon).font(.system(size: 17))
                    Text(info.name).font(.caption.weight(on ? .semibold : .regular))
                }
                .foregroundStyle(on ? Color.primary : .secondary)   // the sidebar's colours: readable on the tinted glass
            }
            .padding(.top, 4).padding(.bottom, 10)
            Group {
                switch tab {
                case "modules": Form { ModuleList(store: model.modules) }.formStyle(.grouped).settingsPage()
                case "integrations": Apps().settingsPage()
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
        .onReceive(NotificationCenter.default.publisher(for: Tour.open)) { n in
            if let t = n.object as? String, t.hasPrefix("settings-") { tab = String(t.dropFirst(9)) }
        }
    }
    struct General: View {
        let model: Model
        @AppStorage("interval") private var interval = 2.0
        @AppStorage("menuBar") private var menuBar = true
        @AppStorage("notify") private var notify = false
        @AppStorage("hotKey") private var hotKey = true
        @AppStorage("appearance") private var appearance = "system"
        @State private var login = SMAppService.mainApp.status == .enabled
        @State private var problem = ""
        var body: some View {
            Form {
                // Light, dark or follow the Mac: also in View › Appearance. The widgets follow it unless set apart below.
                LabeledContent("Appearance") {
                    GlassSegments(options: Appearance.options, selection: $appearance, width: 84) { o, on in
                        Label(Appearance.title(o), systemImage: Appearance.symbol(o)).font(.callout.weight(on ? .semibold : .regular))
                            .foregroundStyle(on ? Color.primary : .secondary)
                    }
                }
                .onChange(of: appearance) { Appearance.apply() }
                Picker("Refresh every", selection: $interval) { Text("1 second").tag(1.0); Text("2 seconds").tag(2.0); Text("5 seconds").tag(5.0) }
                Toggle("Show in menu bar", isOn: $menuBar)
                Toggle("Open commands from anywhere with ⌃⌥Space", isOn: $hotKey)
                Toggle("Open at login", isOn: Binding(get: { login }, set: { on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; problem = "" } catch { problem = "macOS did not allow this: \(error.localizedDescription)" }
                    login = SMAppService.mainApp.status == .enabled
                }))
                Toggle("Notify me about port conflicts, runaway processes, leaks and leftovers", isOn: Binding(get: { notify }, set: { on in
                    if !on { notify = false } else { Notifier.enable { ok in notify = ok; problem = ok ? "" : "Allow notifications in System Settings first." } }
                }))
                if !problem.isEmpty { Text(problem).font(.caption).foregroundStyle(.red) }
                GlassSetting()
                WidgetSettings()
                UpdateSettings()
                AboutSettings()
            }.formStyle(.grouped)
        }
    }
    struct Apps: View {
        @AppStorage("editor") private var editor = ""
        @AppStorage("terminal") private var terminal = ""
        @AppStorage("portsRegistry") private var registry = ""
        var body: some View {
            Form {
                Picker("Editor", selection: Binding(get: { Integrations.editor?.bundle ?? "" }, set: { editor = $0 })) { ForEach(Integrations.editors) { Text($0.name).tag($0.bundle) } }
                Picker("Terminal", selection: Binding(get: { Integrations.terminal?.bundle ?? "" }, set: { terminal = $0 })) { ForEach(Integrations.terminals) { Text($0.name).tag($0.bundle) } }
                LabeledContent("Also found", value: (Integrations.gitClients + Integrations.database + Integrations.others).map(\.name).joined(separator: ", "))
                LabeledContent("Port registry") {
                    Text((Model.registryPath as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                    Button("Choose…") { let p = NSOpenPanel(); p.showsHiddenFiles = true; if p.runModal() == .OK, let u = p.url { registry = u.path } }
                }
                LabeledContent("Command line tool") {
                    Button("Copy Install Command") { Format.copy("sudo ln -sf '\(Bundle.main.bundlePath)/Contents/Helpers/devtop' /usr/local/bin/devtop") }
                }
            }.formStyle(.grouped)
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
                    place("Stack output", "Logs of the parts Devtop started", Paths.logs)
                }
                SwiftUI.Section {
                    Button(cleared ? "History Cleared" : "Clear History…") {
                        let a = NSAlert(); a.messageText = "Clear all history?"; a.informativeText = "This can't be undone."
                        a.addButton(withTitle: "Clear"); a.addButton(withTitle: "Cancel")
                        if model.ask(a) { model.history?.clear(); cleared = true; sizes = [:] }
                    }.disabled(cleared)
                }
            }
            .formStyle(.grouped)
            .task { sizes = await Task.detached { Self.measure([Paths.support + "/history.sqlite", Paths.support + "/agents.json", Paths.support + "/stacks.json", Paths.logs]) }.value }
        }
    }
}

@MainActor enum Appearance {
    static let options = ["system", "light", "dark"]
    static func title(_ o: String) -> String { o == "light" ? "Light" : o == "dark" ? "Dark" : "System" }
    static func symbol(_ o: String) -> String { o == "light" ? "sun.max" : o == "dark" ? "moon" : "circle.lefthalf.filled" }
    static func apply() {
        WidgetFeed.refresh() // the widgets follow the app's appearance
        switch UserDefaults.standard.string(forKey: "appearance") {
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
            Picker("Background", selection: $backdrop) {
                Text("Solid").tag("solid"); Text("Devtop colourful").tag("colourful"); Text("Devtop neutral").tag("neutral")
            }
            Toggle("Same light or dark as Devtop", isOn: $match)
            if !match {
                Picker("Appearance", selection: $appearance) { ForEach(Appearance.options, id: \.self) { Text(Appearance.title($0)).tag($0) } }
            }
        } header: { Text("Widgets") } footer: {
            Text("Add them from the desktop: right-click it and choose Edit Widgets. They show what Devtop last saw and refresh every few minutes, more often while Devtop is open. Solid stays clearest when macOS dims the desktop.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: match) { WidgetFeed.refresh() }
        .onChange(of: backdrop) { WidgetFeed.refresh() }
        .onChange(of: appearance) { WidgetFeed.refresh() }
    }
}
