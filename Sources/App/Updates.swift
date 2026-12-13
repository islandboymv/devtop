import Sparkle
import SwiftUI

/// Software updates through Sparkle. Each update is signed with the project's private EdDSA key and checked
/// against the public key in Info.plist (`SUPublicEDKey`) before anything is installed.
/// The feed (`SUFeedURL`) lists only published GitHub releases.
@MainActor final class Updates: ObservableObject {
    static let shared = Updates()
    /// Sparkle's updater, shown through Devtop's own windows (UpdateDriver) instead of Sparkle's standard ones.
    private let updater: SPUUpdater?
    private let driver: UpdateDriver?
    let flow = UpdateFlow()
    @Published var canCheck = false

    private init() {
        // Only the installed app updates itself: not `swift run`, demo mode or test runs.
        let env = ProcessInfo.processInfo.environment
        let bundled = Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
        if bundled, env["DEVTOP_E2E"] == nil, env["DEVTOP_SNAPSHOT"] == nil, !Demo.on {
            let d = UpdateDriver(flow: flow)
            let u = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: d, delegate: nil)
            do { try u.start(); updater = u; driver = d } catch { updater = nil; driver = nil }
            updater?.publisher(for: \.canCheckForUpdates).receive(on: DispatchQueue.main).assign(to: &$canCheck)
        } else {
            updater = nil; driver = nil
        }
    }

    var available: Bool { updater != nil }
    func check() { updater?.checkForUpdates() }
    var automatic: Bool {
        get { updater?.automaticallyChecksForUpdates ?? false }
        set { updater?.automaticallyChecksForUpdates = newValue; objectWillChange.send() }
    }
    var automaticDownload: Bool {
        get { updater?.automaticallyDownloadsUpdates ?? false }
        set { updater?.automaticallyDownloadsUpdates = newValue; objectWillChange.send() }
    }
    var lastChecked: Date? { updater?.lastUpdateCheckDate }
}

/// "Check for Updates…" in the app menu.
struct UpdateCommands: Commands {
    @ObservedObject var updates = Updates.shared
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Devtop") { AboutView.show() } // Devtop's own window, not the plain system panel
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
    static func release(_ version: String) -> URL { repo.appendingPathComponent("releases/tag/v\(version)") }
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

/// A one-time note at the top of Overview after Devtop updates itself: what changed, and a way to star the project.
/// A first install only records the version, so the note never greets a new user. Demo and test runs leave it alone.
struct UpdatedNote: View {
    @AppStorage("lastRunVersion") private var last = ""
    private static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    private static let skip = Demo.on || ProcessInfo.processInfo.environment["DEVTOP_E2E"] != nil
    /// DEVTOP_UPDATED_NOTE=1 with demo data shows the note without reading or saving the real setting.
    private static let demoShow = Demo.on && ProcessInfo.processInfo.environment["DEVTOP_UPDATED_NOTE"] != nil
    @State private var demoDismissed = false
    /// Called when Overview appears: a first run records the version, so only a later update shows the note.
    static func firstRun() {
        guard !skip, !current.isEmpty, UserDefaults.standard.string(forKey: "lastRunVersion") == nil else { return }
        UserDefaults.standard.set(current, forKey: "lastRunVersion")
    }
    private var shown: Bool {
        if Self.demoShow { return !demoDismissed }
        return !Self.skip && !last.isEmpty && last != Self.current && !Self.current.isEmpty
    }
    var body: some View {
        Group {
            if shown {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").foregroundStyle(Color.accentColor).accessibilityHidden(true)
                    Text("Devtop updated to \(Self.current)").fontWeight(.medium)
                    Text("A star on GitHub helps other developers find it.").foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 8)
                    Link("What's New", destination: Project.release(Self.current))
                    Link(destination: Project.repo) { Label("Star on GitHub", systemImage: "star") }
                    IconButton("xmark", "Dismiss") {
                        withAnimation(Motion.content) { if Self.demoShow { demoDismissed = true } else { last = Self.current } }
                    }
                }
                .font(.callout)
                .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentPanel(cornerRadius: Metrics.radius)
                .transition(.opacity)
            }
        }
    }
}
