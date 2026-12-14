import AppKit
import SwiftUI

// What's New: the highlights of each release, bundled in the app. After an update Devtop shows those of every version
// since the one last run, newest first; Help › What's New in Devtop shows them any time. A first install never sees
// it (the welcome covers the same ground), and demo and test runs leave the real settings alone.
//
// Every release needs an entry here: WhatsNewTests fails when the version in VERSION has none.

/// One thing worth knowing about a release.
struct WhatsNewHighlight: Identifiable {
    let symbol: String
    let tint: NSColor
    let title: String
    /// One or two plain sentences.
    let text: String
    /// The screen that shows it, if any; its button is hidden while that screen's feature is switched off.
    var screen: Section? = nil
    var id: String { title }
}

/// A release's highlights.
struct WhatsNewEntry: Identifiable {
    let version: String
    /// yyyy-mm-dd, as in CHANGELOG.md.
    let date: String
    let highlights: [WhatsNewHighlight]
    var id: String { version }
}

/// The What's New sheet's contents: the releases to show, newest first.
struct WhatsNewRequest: Identifiable {
    let id = UUID()
    let entries: [WhatsNewEntry]
}

enum WhatsNew {
    /// Newest first.
    static let entries: [WhatsNewEntry] = [
        WhatsNewEntry(version: "1.0.0", date: "2026-12-07", highlights: [
            WhatsNewHighlight(symbol: "terminal.fill", tint: Theme.network, title: "Coding agents run your projects",
                              text: "Claude Code, Codex, Cursor and other coding agents can add, start and stop your projects through Devtop, read their logs and pick free ports. Connect one from Agents.",
                              screen: .agents),
            WhatsNewHighlight(symbol: "bell.badge.fill", tint: Tone.warning.color, title: "Agents hear when something breaks",
                              text: "When a part crashes or prints a new error, a waiting agent is told what happened and the likely cause. Fix with Agent hands a crash over with its log."),
            WhatsNewHighlight(symbol: "lock.fill", tint: Theme.cpu, title: "Local addresses with HTTPS",
                              text: "Open any project at a name such as https://bakery.test, with certificates your browser trusts, served by Devtop beside Herd, Valet and Caddy.",
                              screen: .domains),
            WhatsNewHighlight(symbol: "checkmark.seal.fill", tint: Tone.good.color, title: "Tests on a project's page",
                              text: "The Tests tab finds how each app runs its tests, with PHPUnit, Pest, Vitest, Jest, pytest and more, and shows failures as they happen.",
                              screen: .projects),
            WhatsNewHighlight(symbol: "cylinder.split.1x2.fill", tint: Theme.disk, title: "Database servers of your own",
                              text: "Set up any version of PostgreSQL, MySQL, MariaDB or Redis, look inside its tables, and upgrade it in place with a backup taken first.",
                              screen: .databases),
            WhatsNewHighlight(symbol: "envelope.fill", tint: Theme.memory, title: "A mail catcher",
                              text: "Email your projects send lands in Devtop instead of real inboxes, with settings to copy for Laravel, Node, Rails and Django.",
                              screen: .mail),
            WhatsNewHighlight(symbol: "point.3.connected.trianglepath.dotted", tint: Theme.cpu2, title: "Request flow",
                              text: "Overview draws each project's parts, which part calls which and the databases they use, and parts can start in order, after another project if need be."),
            WhatsNewHighlight(symbol: "rectangle.3.group.fill", tint: Theme.network2, title: "Desktop widgets",
                              text: "Five widgets for the desktop and Notification Centre: your Mac, servers, projects, agents and what's worth a look."),
        ]),
        WhatsNewEntry(version: "0.5.8", date: "2026-12-03", highlights: [
            WhatsNewHighlight(symbol: "link", tint: Theme.cpu, title: "Local domains on ports",
                              text: "Servers show which local names reach each port, read from the hosts file, Herd, Valet, Caddy and Traefik.",
                              screen: .ports),
        ]),
        WhatsNewEntry(version: "0.5.7", date: "2026-12-03", highlights: [
            WhatsNewHighlight(symbol: "mug.fill", tint: Theme.memory, title: "Homebrew services",
                              text: "Everything brew services runs, such as PostgreSQL, Redis and nginx, with start, stop, restart and logs.",
                              screen: .databases),
            WhatsNewHighlight(symbol: "cpu", tint: Theme.network, title: "Local model servers",
                              text: "Overview lists the models Ollama has loaded and the memory each holds, with a button to unload one."),
        ]),
    ]

    /// Whether version `a` comes before `b`, number by number ("0.5.10" after "0.5.9").
    static func precedes(_ a: String, _ b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p < q }
        }
        return false
    }

    static func entry(_ version: String) -> WhatsNewEntry? { entries.first { $0.version == version } }

    /// The releases after `last` up to and including `current`, newest first.
    static func since(_ last: String, upTo current: String) -> [WhatsNewEntry] {
        entries.filter { precedes(last, $0.version) && !precedes(current, $0.version) }.sorted { precedes($1.version, $0.version) }
    }

    /// What to show at launch. A first install (not yet welcomed) sees nothing, nor does a launch of the version run
    /// last time. Someone welcomed before Devtop kept the version sees the current release's highlights.
    static func atLaunch(current: String, last: String?, welcomed: Bool) -> [WhatsNewEntry] {
        guard welcomed, !current.isEmpty else { return [] }
        guard let last, !last.isEmpty else { return entry(current).map { [$0] } ?? [] }
        return last == current ? [] : since(last, upTo: current)
    }

    /// This copy's version; a build run from source has none, and uses the newest entry.
    static var current: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return v.isEmpty ? entries.first?.version ?? "" : v
    }
    private static var bundled: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    private static var skip: Bool {
        let env = ProcessInfo.processInfo.environment
        return Demo.on || env["DEVTOP_E2E"] != nil || env["DEVTOP_SNAPSHOT"] != nil
    }

    /// Records this version as the one last run (the welcome calls it, so a first install never sees What's New).
    static func recordLaunch() {
        guard !skip, !bundled.isEmpty else { return }
        UserDefaults.standard.set(bundled, forKey: "lastRunVersion")
    }

    /// At launch: opens What's New after an update, and records the version so it shows once.
    /// Demo: `-demoWhatsNew YES` shows it, as if updated from `-demoWhatsNewSince` (0.5.6 unless given).
    @MainActor static func launch(_ model: Model, welcoming: Bool) {
        if Demo.on {
            guard UserDefaults.standard.bool(forKey: "demoWhatsNew") else { return }
            let from = UserDefaults.standard.string(forKey: "demoWhatsNewSince") ?? "0.5.6"
            let shown = since(from, upTo: current)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if !shown.isEmpty { model.whatsNew = WhatsNewRequest(entries: shown) } }
            return
        }
        guard !skip, !bundled.isEmpty else { return }
        let d = UserDefaults.standard
        let shown = atLaunch(current: bundled, last: d.string(forKey: "lastRunVersion"), welcomed: d.bool(forKey: "welcomed") && !welcoming)
        if !welcoming { recordLaunch() } // the welcome records it when it ends
        guard !shown.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { model.whatsNew = WhatsNewRequest(entries: shown) }
    }

    /// Help › What's New in Devtop: this release and the two before it.
    @MainActor static func show(_ model: Model) {
        let shown = Array(entries.filter { !precedes(current, $0.version) }.prefix(3))
        model.openMain()
        model.whatsNew = WhatsNewRequest(entries: shown.isEmpty ? Array(entries.prefix(1)) : shown)
    }
}

/// The What's New sheet: each release's highlights, with a button to the screen that shows each one.
struct WhatsNewSheet: View {
    let request: WhatsNewRequest
    let model: Model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let newest = request.entries.first
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("What's new in Devtop \(newest?.version ?? "")").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let d = newest.flatMap({ Self.date($0.date) }) { Text(d).font(.callout).foregroundStyle(.secondary) }
            }
            if request.entries.count > 1 {
                Text("Since you last opened Devtop: \(request.entries.count) releases, newest first.").font(.callout).foregroundStyle(.secondary).padding(.top, 4)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(request.entries) { e in
                        VStack(alignment: .leading, spacing: 0) {
                            if request.entries.count > 1 {
                                HStack(spacing: 8) {
                                    Text(e.version).font(.headline)
                                    if let d = Self.date(e.date) { Text(d).foregroundStyle(.secondary) }
                                }
                                .padding(.bottom, 8)
                            }
                            VStack(spacing: 0) {
                                ForEach(e.highlights.indices, id: \.self) { i in
                                    highlight(e.highlights[i]).padding(.vertical, 10)
                                    if i < e.highlights.count - 1 { RowDivider() }
                                }
                            }
                            .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 2)
                            .contentPanel(cornerRadius: Metrics.radius)
                        }
                    }
                }
                .padding(.vertical, 16)
            }
            RowDivider()
            HStack(spacing: 14) {
                if let newest {
                    Link(destination: Project.release(newest.version)) { Label("Full release notes", systemImage: "doc.text") }
                        .font(.callout).help("The release on GitHub, with every change")
                }
                Link(destination: Project.repo) { Label("Star on GitHub", systemImage: "star") }
                    .font(.callout).foregroundStyle(.secondary).help("A star helps other developers find Devtop")
                Spacer(minLength: 8)
                Button("Continue") { dismiss() }.primaryAction().keyboardShortcut(.defaultAction)
            }
            .padding(.top, 14)
        }
        .padding(Metrics.page)
        .frame(width: 640, height: 600)
        .onExitCommand { dismiss() }
    }

    private func highlight(_ h: WhatsNewHighlight) -> some View {
        FeatureRow(symbol: h.symbol, tint: h.tint, title: h.title, text: h.text) {
            if let s = h.screen, s.shown {
                Button("Show") { dismiss(); model.show(s) }.secondaryAction().controlSize(.small)
                    .help("Opens \(s.rawValue)").accessibilityLabel("Show \(h.title) in \(s.rawValue)")
            }
        }
    }

    static func date(_ ymd: String) -> String? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.date(from: ymd)?.formatted(date: .long, time: .omitted)
    }
}
