import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: Model
    @State private var tab = "general"
    var body: some View {
        TabView(selection: $tab) {
            General(model: model).settingsPage().tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            Form { ModuleList(store: model.modules) }.formStyle(.grouped).settingsPage().tabItem { Label("Modules", systemImage: "square.grid.2x2") }.tag("modules")
            Apps().settingsPage().tabItem { Label("Integrations", systemImage: "puzzlepiece.extension") }.tag("integrations")
            DataTab(model: model).settingsPage().tabItem { Label("Data", systemImage: "cylinder") }.tag("data")
        }
        // One size for every tab: each tab is a grouped form that scrolls inside it, under the toolbar's system tab bar.
        .frame(width: 560, height: 520)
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
                Picker("Appearance", selection: $appearance) { Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark") }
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
        var body: some View {
            Form {
                Text("History stays on this Mac: one row a minute for each project, kept for 30 days. Commands, files and environment variables are never saved.")
                Button(cleared ? "History Cleared" : "Clear History…") {
                    let a = NSAlert(); a.messageText = "Clear all history?"; a.informativeText = "This can't be undone."
                    a.addButton(withTitle: "Clear"); a.addButton(withTitle: "Cancel")
                    if model.ask(a) { model.history?.clear(); cleared = true }
                }.disabled(cleared)
            }.formStyle(.grouped)
        }
    }
}

@MainActor enum Appearance {
    static func apply() {
        switch UserDefaults.standard.string(forKey: "appearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}
