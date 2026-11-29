import Sparkle
import SwiftUI

/// Software updates through Sparkle. Each update is signed with the project's private EdDSA key and checked
/// against the public key in Info.plist (`SUPublicEDKey`) before anything is installed.
/// The feed (`SUFeedURL`) lists only published GitHub releases.
@MainActor final class Updates: ObservableObject {
    static let shared = Updates()
    private let controller: SPUStandardUpdaterController?
    @Published var canCheck = false

    private init() {
        // Only the installed app updates itself: not `swift run`, demo mode or test runs.
        let env = ProcessInfo.processInfo.environment
        let bundled = Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
        if bundled, env["DEVTOP_E2E"] == nil, env["DEVTOP_SNAPSHOT"] == nil, !Demo.on {
            controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
            controller?.updater.publisher(for: \.canCheckForUpdates).receive(on: DispatchQueue.main).assign(to: &$canCheck)
        } else {
            controller = nil
        }
    }

    var available: Bool { controller != nil }
    func check() { controller?.checkForUpdates(nil) }
    var automatic: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue; objectWillChange.send() }
    }
    var automaticDownload: Bool {
        get { controller?.updater.automaticallyDownloadsUpdates ?? false }
        set { controller?.updater.automaticallyDownloadsUpdates = newValue; objectWillChange.send() }
    }
    var lastChecked: Date? { controller?.updater.lastUpdateCheckDate }
}

/// "Check for Updates…" in the app menu.
struct UpdateCommands: Commands {
    @ObservedObject var updates = Updates.shared
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { updates.check() }.disabled(!updates.canCheck)
        }
        CommandGroup(replacing: .help) {
            Link("Devtop Website", destination: Project.website)
            Link("Devtop on GitHub", destination: Project.repo)
            Divider()
            Link("Report an Issue…", destination: Project.newIssue)
            Link("Ideas and Questions…", destination: Project.discussions)
        }
    }
}

/// Where the project lives.
enum Project {
    static let repo = URL(string: "https://github.com/islandboymv/devtop")!
    static let website = URL(string: "https://devtop.islandboy.xyz/")!
    static let newIssue = URL(string: "https://github.com/islandboymv/devtop/issues/new/choose")!
    static let discussions = URL(string: "https://github.com/islandboymv/devtop/discussions")!
}

/// The last section of Settings › General: a way to star, report bugs and share ideas.
struct AboutSettings: View {
    var body: some View {
        SwiftUI.Section {
            LabeledContent("Devtop \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")") {
                Text("Free and open source").foregroundStyle(.secondary)
            }
            HStack {
                Link(destination: Project.repo) { Label("Star on GitHub", systemImage: "star") }
                Spacer()
                Link("Report an Issue", destination: Project.newIssue)
                Link("Share an Idea", destination: Project.discussions)
            }
        } footer: {
            Text("If Devtop saves you time, a star on GitHub helps other developers find it.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The Updates section in Settings › General.
struct UpdateSettings: View {
    @ObservedObject var updates = Updates.shared
    var body: some View {
        if updates.available {
            Toggle("Check for updates automatically", isOn: Binding(get: { updates.automatic }, set: { updates.automatic = $0 }))
            Toggle("Download and install updates automatically", isOn: Binding(get: { updates.automaticDownload }, set: { updates.automaticDownload = $0 }))
                .disabled(!updates.automatic)
            LabeledContent("Updates") {
                if let d = updates.lastChecked { Text("Checked \(d.formatted(.relative(presentation: .named)))").foregroundStyle(.secondary) }
                Button("Check Now") { updates.check() }.disabled(!updates.canCheck)
            }
        } else {
            LabeledContent("Updates", value: "Built from source: update with git pull and scripts/bundle.sh")
        }
    }
}
