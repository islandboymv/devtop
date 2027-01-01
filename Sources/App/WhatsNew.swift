import AppKit
import SwiftUI

// What's New: the highlights of each release, bundled in the app. After an update Devtop shows those of every version
// since the one last run, newest first; Help › What's New in Devtop shows them any time. A first install never sees
// it (the welcome covers the same ground), and demo and test runs leave the real settings alone.
//
// Every release needs an entry here, or a place in `fixesOnly`: WhatsNewTests fails when the version in VERSION has neither.

/// One thing worth knowing about a release.
struct WhatsNewHighlight: Identifiable {
    let symbol: String
    let tint: NSColor
    let title: String
    /// One or two plain sentences.
    let text: String
    /// The screen that shows it, if any; its button is hidden while that screen's feature is switched off.
    var screen: Section? = nil
    /// The scene that plays for it; its icon when there is none.
    var scene: WhatsNewScene? = nil
    /// A step of the setup guide that helps with it, and what its button says.
    var guide: (step: WelcomeSheet.Step, button: String)? = nil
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
    /// Releases that only fix things. They open no sheet: someone updating to one sees nothing, and someone
    /// skipping past one sees the releases around it.
    static let fixesOnly: Set<String> = ["1.0.1", "1.0.3"]

    static let entries: [WhatsNewEntry] = [
        WhatsNewEntry(version: "1.0.5", date: "2027-01-01", highlights: [
            WhatsNewHighlight(symbol: "arrow.clockwise", tint: Theme.network, title: "Restart on code changes, set up in the project",
                              text: "Add restart_on_change: true to a part in .devtop.yaml and it's switched on for everyone who adds the project. Agents can also tell a part which folders to ignore, such as test reports.",
                              screen: .projects),
            WhatsNewHighlight(symbol: "checklist", tint: Theme.cpu, title: "Port lists that disagree",
                              text: "Import a port list or restore a backup that gives one of your ports to another project, and Devtop keeps yours and tells you which ports those are.",
                              screen: .ports),
        ]),
        WhatsNewEntry(version: "1.0.4", date: "2026-12-31", highlights: [
            WhatsNewHighlight(symbol: "square.and.arrow.down.on.square", tint: Theme.network, title: "Run with Devtop button",
                              text: "Put a button in your project's README. Anyone with Devtop can clone the repository and add it with its parts filled in. Devtop asks before it clones, and nothing runs until they press Start.",
                              screen: .projects),
            WhatsNewHighlight(symbol: "gearshape.2.fill", tint: Theme.cpu, title: "Sidekiq workers for Rails",
                              text: "Add a Rails project that uses Sidekiq and Devtop suggests the worker beside the web server, so background jobs run.",
                              screen: .projects),
        ]),
        WhatsNewEntry(version: "1.0.2", date: "2026-12-20", highlights: [
            WhatsNewHighlight(symbol: "arrow.clockwise", tint: Theme.network, title: "Restart on code changes",
                              text: "A Laravel queue worker can run the faster queue:work and restart whenever you change the app's code, so jobs never run old code. Tick Restart on code changes beside the queue worker on a project's page.",
                              screen: .projects),
        ]),
        WhatsNewEntry(version: "1.0.0", date: "2026-12-19", highlights: [
            WhatsNewHighlight(symbol: "link", tint: Theme.network2, title: "Connect your coding agent with MCP",
                              text: "Devtop has its own MCP server, the way agents use other apps. Press Connect beside Claude Code, Codex, Cursor, Gemini CLI, Windsurf or VS Code, then start a new session in it.",
                              scene: .mcp, guide: (.agents, "Connect an Agent…")),
            WhatsNewHighlight(symbol: "terminal.fill", tint: Theme.network, title: "Coding agents run your projects",
                              text: "Once connected, an agent can add, start and stop your projects through Devtop, read their logs, pick free ports, run tests and read caught mail.",
                              screen: .agents, scene: .agents),
            WhatsNewHighlight(symbol: "bell.badge.fill", tint: Tone.warning.color, title: "Agents hear when something breaks",
                              text: "When a part crashes or prints a new error, a waiting agent is told what happened and the likely cause. Fix with Agent hands a crash over with its log.", scene: .crash),
            WhatsNewHighlight(symbol: "arrow.triangle.branch", tint: Theme.memory, title: "Git and CI/CD for every project",
                              text: "Commit, pull, push and switch branches from a project's Git tab, also in monorepos and folders of several repositories. After a push, see how its GitHub Actions runs end, with the log of what failed.",
                              screen: .git, scene: .git),
            WhatsNewHighlight(symbol: "lock.fill", tint: Theme.cpu, title: "Local addresses with HTTPS",
                              text: "Open any project at a name such as https://bakery.test, with certificates your browser trusts, served by Devtop beside Herd, Valet and Caddy.",
                              screen: .domains, scene: .https),
            WhatsNewHighlight(symbol: "checkmark.seal.fill", tint: Tone.good.color, title: "Tests on a project's page",
                              text: "The Tests tab finds how each app runs its tests, with PHPUnit, Pest, Vitest, Jest, pytest and more, and shows failures as they happen.",
                              screen: .projects, scene: .tests),
            WhatsNewHighlight(symbol: "cylinder.split.1x2.fill", tint: Theme.disk, title: "Database servers of your own",
                              text: "Set up any version of PostgreSQL, MySQL, MariaDB or Redis, look inside its tables, and upgrade it in place with a backup taken first.",
                              screen: .databases, scene: .database),
            WhatsNewHighlight(symbol: "envelope.fill", tint: Theme.memory, title: "A mail catcher",
                              text: "Email your projects send lands in Devtop instead of real inboxes, with settings to copy for Laravel, Node, Rails and Django.",
                              screen: .mail, scene: .mail),
            WhatsNewHighlight(symbol: "point.3.connected.trianglepath.dotted", tint: Theme.cpu2, title: "Request flow",
                              text: "Overview draws each project's parts, which part calls which and the databases they use, and parts can start in order, after another project if need be.", scene: .flow),
            WhatsNewHighlight(symbol: "rectangle.3.group.fill", tint: Theme.network2, title: "Desktop widgets",
                              text: "Five widgets for the desktop and Notification Centre: your Mac, servers, projects, agents and what's worth a look.", scene: .widgets),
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
        guard let last, !last.isEmpty else { return entries.first { !precedes(current, $0.version) }.map { [$0] } ?? [] }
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

/// The What's New sheet: a list of highlights beside a stage that plays each one in turn. It plays through this release
/// once and then rests; picking a highlight plays that one and leaves it there.
struct WhatsNewSheet: View {
    let request: WhatsNewRequest
    let model: Model
    /// The highlight on stage, counted through every release shown.
    @State private var index = Demo.on ? UserDefaults.standard.integer(forKey: "demoWhatsNewStep") : 0
    /// When its scene began, and whether it has finished.
    @State private var began = Date()
    @State private var resting = false
    @State private var plays = 0          // a new scene, or the same one again
    @State private var auto = true
    @State private var opened = Date()
    @State private var celebrating = true
    @State private var arrived = false
    @State private var progress = 0.0
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var all: [WhatsNewHighlight] { request.entries.flatMap(\.highlights) }
    private static let hold = 1.6
    /// What's New and the setup guide open at the same size.
    static let window = CGSize(width: 940, height: 690)
    private static let listWidth: CGFloat = 290
    private static let stage = CGSize(width: window.width - 2 * Metrics.page - listWidth - 24, height: 340)

    var body: some View {
        let newest = request.entries.first, shown = all[min(index, all.count - 1)]
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 46, height: 46)
                    .scaleEffect(arrived ? 1 : 0.3).rotationEffect(.degrees(arrived ? 0 : -25)).opacity(arrived ? 1 : 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text("What's new in Devtop \(newest?.version ?? "")").font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Text([newest.flatMap { Self.date($0.date) }, request.entries.count > 1 ? "\(request.entries.count) releases" : nil].compactMap { $0 }.joined(separator: " · "))
                        .font(.callout).foregroundStyle(.secondary)
                }
                .offset(x: arrived ? 0 : 22).opacity(arrived ? 1 : 0)
                Spacer(minLength: 0)
            }
            HStack(alignment: .top, spacing: 24) {
                list.frame(width: Self.listWidth)
                VStack(alignment: .leading, spacing: 14) {
                    TimelineView(.animation(minimumInterval: 1 / 60, paused: resting || reduceMotion)) { c in
                        WhatsNewStage(highlight: shown, clock: SceneClock(t: resting || reduceMotion ? WhatsNewScene.length : min(WhatsNewScene.length, max(0, c.date.timeIntervalSince(began)))),
                                      size: Self.stage, scale: Self.stage.width / WhatsNewStage.drawn.width)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(shown.title).font(.title2.weight(.semibold))
                        Text(shown.text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if let g = shown.guide {
                            // One sheet has to be gone before the next can open.
                            ActionButton(g.button, symbol: "link") { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { model.showSetup(g.step) } }.padding(.top, 4)
                        }
                        if let s = shown.screen, s.shown {
                            ActionButton("Show \(s.rawValue)", symbol: s.icon) { dismiss(); model.show(s) }.padding(.top, 4)
                        }
                    }
                    .id(index)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .opacity.animation(.easeOut(duration: 0.1))))
                    Spacer(minLength: 0)
                }
                .frame(width: Self.stage.width)
                .scaleEffect(arrived ? 1 : 0.94).opacity(arrived ? 1 : 0)
            }
            .frame(maxHeight: .infinity, alignment: .top)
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
        }
        .padding(Metrics.page)
        .frame(width: Self.window.width, height: Self.window.height)
        .overlay {
            if celebrating, !reduceMotion {
                TimelineView(.animation(minimumInterval: 1 / 60)) { c in Confetti(t: max(0, c.date.timeIntervalSince(opened))) }
            }
        }
        .focusable().focused($focused).focusEffectDisabled()
        .onMoveCommand { d in pick(index + (d == .up || d == .left ? -1 : 1)) }
        .onExitCommand { dismiss() }
        .onAppear {
            focused = true; opened = Date()
            withAnimation(reduceMotion ? nil : .spring(duration: 0.7, bounce: 0.35)) { arrived = true }
        }
        .task { try? await Task.sleep(for: .seconds(Confetti.length)); celebrating = false }
        .task(id: plays) { await play() }
    }

    /// Plays the scene on stage, then moves on through this release's highlights, or rests.
    private func play() async {
        began = Date(); resting = false; progress = 0
        guard !reduceMotion else { resting = true; return }
        let last = index >= (request.entries.first?.highlights.count ?? 1) - 1
        if auto { withAnimation(.linear(duration: WhatsNewScene.length + (last ? 0 : Self.hold))) { progress = 1 } }
        try? await Task.sleep(for: .seconds(WhatsNewScene.length))
        guard !Task.isCancelled else { return }
        resting = true
        guard auto, !last else { auto = false; return }
        try? await Task.sleep(for: .seconds(Self.hold))
        guard !Task.isCancelled, auto else { return }
        withAnimation(Motion.reveal) { index += 1 }
        plays += 1
    }
    private func pick(_ i: Int) {
        guard all.indices.contains(i) else { return }
        auto = false
        withAnimation(reduceMotion ? nil : Motion.reveal) { index = i }
        plays += 1
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(all.enumerated()), id: \.offset) { i, h in
                        if request.entries.count > 1, let e = request.entries.first(where: { $0.highlights.first?.id == h.id }) {
                            Text(e.version).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 8).padding(.top, i == 0 ? 0 : 10).padding(.bottom, 2)
                        }
                        row(i, h).id(i)
                            .offset(x: arrived ? 0 : -30).opacity(arrived ? 1 : 0)
                            .animation(reduceMotion ? nil : .spring(duration: 0.55, bounce: 0.25).delay(0.12 + Double(min(i, 10)) * 0.05), value: arrived)
                    }
                }
            }
            .scrollIndicators(.never)
            .onChange(of: index) { withAnimation(Motion.reveal) { scroll.scrollTo(index) } }
        }
    }
    private func row(_ i: Int, _ h: WhatsNewHighlight) -> some View {
        let on = i == index, tint = Color(nsColor: h.tint)
        return Button { pick(i) } label: {
            HStack(spacing: 10) {
                FeatureIcon(symbol: h.symbol, tint: h.tint).scaleEffect(on ? 1 : 0.86)
                Text(h.title).font(.callout.weight(on ? .semibold : .regular)).foregroundStyle(on ? .primary : .secondary)
                    .lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8).frame(height: 46)
            .background { if on { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.14)) } }
            .overlay(alignment: .bottomLeading) { // how far its scene is, while they play by themselves
                if on, auto, !reduceMotion { Capsule().fill(tint).frame(height: 2).scaleEffect(x: progress, anchor: .leading).padding(.horizontal, 10) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Play it")
        .accessibilityLabel(h.title).accessibilityHint(h.text).accessibilityAddTraits(on ? .isSelected : [])
    }

    static func date(_ ymd: String) -> String? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.date(from: ymd)?.formatted(date: .long, time: .omitted)
    }
}
