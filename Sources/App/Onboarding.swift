import AppKit
import Engine
import SwiftUI

/// Shown once, on first launch: six short steps. What Devtop is; the projects to keep (Herd's and Valet's sites
/// included); the features to switch on, ticked from what Devtop found on this Mac; local addresses with HTTPS and the
/// mail catcher; coding agents to connect; and what to try first. Skip is always there (Escape), Return continues, and
/// everything can be changed later in Settings.
///
/// Nothing is changed until setup ends: then the features are switched on or off, the projects that were confirmed are
/// added, and local domains are set up only if they were turned on (macOS asks for the password then). Skipping keeps
/// what was confirmed on the steps already passed. Agents are connected only by their own Connect buttons.
struct WelcomeSheet: View {
    let model: Model
    @ObservedObject var store: ModuleStore
    /// Opened again from Help on a Mac that is set up: it starts from today's choices, ticks nothing new, and changes
    /// only what a step you continued past says.
    var again = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Step: Int, CaseIterable {
        case hello, projects, features, addresses, agents, done
        var name: String {
            switch self {
            case .hello: "Welcome"
            case .projects: "Your projects"
            case .features: "Features"
            case .addresses: "Addresses and mail"
            case .agents: "Coding agents"
            case .done: "Ready"
            }
        }
    }
    // Demo and DEVTOP_CHECK=1: -demoWelcomeStep 2 opens on that step, for stills.
    @State private var step = Step(rawValue: Demo.on || ProcessInfo.processInfo.environment["DEVTOP_CHECK"] == "1" ? UserDefaults.standard.integer(forKey: "demoWelcomeStep") : 0) ?? .hello
    @State private var celebrated = false
    /// The furthest step continued past: what Skip keeps.
    @State private var reached = Step.hello
    @State private var folder = WelcomeSheet.guessFolder()
    @State private var found: [Stack]?           // nil while looking
    @State private var picked: Set<String> = []  // project roots
    @State private var domains = false           // opt-in: setting up asks for the password
    @State private var used: [String: Int] = [:]
    @State private var kinds: [LineupKind] = []
    @State private var ticked: Set<String> = []
    @State private var imported: [(root: String, from: String)] = []
    /// The features to switch on when setup ends, starting from what is on now.
    @State private var features: Set<Module> = Set(Module.allCases.filter(\.isOn))
    /// The features as they stood at the last step continued past.
    @State private var kept: Set<Module>?
    @State private var oneByOne = false
    /// The way the last move went, so steps slide the way you go.
    @State private var forward = true
    /// The benefit playing on the first step; they follow each other until one is picked.
    @State private var benefit = 0
    @State private var benefitAuto = true
    /// On the addresses step: the email scene plays instead once its switch is used.
    @State private var showsMail = false
    @State private var finished = Date()
    @ObservedObject private var links = AgentLinks.shared
    @State private var copied = false
    /// On the agents step: connecting plays first, then an agent at work.
    @State private var showsWork = false
    private static let stage = CGSize(width: 372, height: 470)

    /// The first usual projects folder that exists, or ~/dev.
    static func guessFolder() -> String {
        let home = NSHomeDirectory()
        let names = ["dev", "Developer", "Projects", "projects", "code", "Code", "src", "Sites", "workspace", "repos", "GitHub"]
        return names.map { home + "/" + $0 }.first { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: $0, isDirectory: &d) && d.boolValue } ?? home + "/dev"
    }
    private var chosen: [Stack] { (found ?? []).filter { picked.contains($0.root) } }
    /// The part a project's address points at: its web part, else the first with a port.
    static func webPart(_ s: Stack) -> StackPart? {
        s.mainPart
    }

    var body: some View {
        StepFrame(steps: Step.allCases.map(\.name), current: step.rawValue, title: title, subtitle: subtitle) {
            HStack(alignment: .top, spacing: 24) {
                Group {
                    switch step {
                    case .hello: hello
                    case .projects: projects
                    case .features: featureList
                    case .addresses: addresses
                    case .agents: agents
                    case .done: done
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                picture
            }
            .id(step)
            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(x: forward ? 46 : -46)), removal: .opacity.combined(with: .offset(x: forward ? -46 : 46))))
        } leading: {
            if step != .done {
                Button(again ? "Close" : "Skip Setup") { finish() }
                    .secondaryAction()
                    .keyboardShortcut(.cancelAction)
                    .help(again ? "Choices from the steps you continued past are kept; nothing else changes." : "Ends setup now. Projects and choices from the steps you continued past are kept; everything can be changed in Settings.")
            }
        } trailing: {
            if step != .hello {
                Button("Back") { go(Step(rawValue: step.rawValue - 1) ?? .hello) }
                    .secondaryAction()
                    .keyboardShortcut("[", modifiers: .command)
            }
            Button(continueTitle) { next() }
                .primaryAction()
                .keyboardShortcut(.defaultAction)
        }
        .frame(width: WhatsNewSheet.window.width, height: WhatsNewSheet.window.height)
        .animation(reduceMotion ? nil : Motion.reveal, value: step)
        .overlay {
            if step == .done, !reduceMotion {
                TimelineView(.animation(minimumInterval: 1 / 60, paused: celebrated)) { c in if !celebrated { Confetti(t: max(0, c.date.timeIntervalSince(finished))) } }
                    .onAppear { finished = Date() }
                    .task { try? await Task.sleep(for: .seconds(Confetti.length)); celebrated = true }
            }
        }
        .interactiveDismissDisabled()
        .onAppear { if let s = model.setupStep { step = s; model.setupStep = nil } }
        .task(id: folder) { await look() }
        .task { await readLineup() }
    }

    private var title: String {
        switch step {
        case .hello: "Welcome to Devtop"
        case .projects: "Your projects"
        case .features: "What do you work with?"
        case .addresses: "Addresses and email"
        case .agents: "Connect your coding agents with MCP"
        case .done: "Devtop is ready"
        }
    }
    private var subtitle: String? {
        switch step {
        case .hello: "Devtop shows everything running on your Mac while you code, and runs your projects for you."
        case .projects where again: "These aren't on Projects yet. Tick any to add; each gets its own free ports."
        case .projects: "Tick the projects to keep on Projects. Each gets its own free ports, so they can all run at once."
        case .features where again: "Ticked as things are now. Each card switches on the features that help with it."
        case .features: "Devtop ticked what it found on this Mac. Each card switches on the features that help with it."
        case .addresses: "Both are optional and can be turned on later."
        case .agents: "Claude Code, Codex, Cursor and others can then run your projects the way you set them up here. Optional, and easy to undo."
        case .done: chosen.isEmpty ? "Add projects any time from Projects."
            : "\(chosen.count) \(chosen.count == 1 ? "project is" : "projects are") on Projects, each with its own ports\(domains ? " and a .test address" : "")."
        }
    }
    private var continueTitle: String {
        switch step {
        case .hello: "Get Started"
        case .projects: chosen.isEmpty ? "Continue" : "Add \(chosen.count) \(chosen.count == 1 ? "Project" : "Projects")"
        case .done: again ? "Done" : "Start Using Devtop"
        default: "Continue"
        }
    }

    private func go(_ s: Step) { forward = s.rawValue > step.rawValue; step = s }

    // MARK: The picture beside each step

    /// What the step is about, played; on the steps where you choose, what your choices make.
    @ViewBuilder private var picture: some View {
        let site = chosen.first.map(\.name) ?? model.stacks.stacks.first.map(\.name) ?? "bakery"
        Group {
            switch step {
            case .hello: play(Self.benefits[benefit].scene, Self.benefits[benefit].tint) {
                    guard benefitAuto, benefit < Self.benefits.count - 1 else { benefitAuto = false; return }
                    withAnimation(Motion.reveal) { benefit += 1 }
                }.id(benefit)
            case .projects:
                if found == nil { play(nil, Theme.cpu, symbol: "magnifyingglass", repeats: 20) }
                else { ProjectsPicture(stacks: chosen, size: Self.stage) }
            case .features: FeaturesPicture(features: Module.allCases.filter(features.contains), size: Self.stage)
            case .addresses: play(showsMail ? .mail : .https, showsMail ? Theme.memory : Theme.cpu, site: DomainName.suggestion(site).replacingOccurrences(of: ".test", with: ""), repeats: 2).id(showsMail)
            case .agents: play(showsWork ? .agents : .mcp, Theme.network, site: site, repeats: showsWork ? 2 : 1) { showsWork = true }.id(showsWork)
            case .done: play(.flow, Tone.good.color)
            }
        }
        .accessibilityHidden(true)
    }
    private func play(_ scene: WhatsNewScene?, _ tint: NSColor, symbol: String = "sparkles", site: String = "bakery", repeats: Int = 1, ended: @escaping () -> Void = {}) -> some View {
        ScenePlayer(highlight: WhatsNewHighlight(symbol: symbol, tint: tint, title: "", text: "", scene: scene), size: Self.stage, scale: scene == .flow ? 0.76 : 0.86, site: site, repeats: repeats, ended: ended)
    }
    private func next() {
        if step == .done { return finish() }
        if step == .features || step == .addresses { kept = features }
        if step.rawValue >= reached.rawValue { reached = Step(rawValue: step.rawValue + 1) ?? .done }
        go(Step(rawValue: step.rawValue + 1) ?? .done)
    }

    // MARK: Step 1: welcome

    private struct Benefit { let symbol: String, tint: NSColor, title: String, text: String, scene: WhatsNewScene }
    private static let benefits: [Benefit] = [
            Benefit(symbol: "play.fill", tint: Tone.good.color, title: "Run whole projects in one click",
             text: "Every part of a project starts together, each on its own port, with its output kept in one log.", scene: .run),
            Benefit(symbol: "lock.fill", tint: Theme.cpu, title: "Real addresses with HTTPS",
             text: "Open a project at https://bakery.test instead of localhost and a port, and read the email it sends.", scene: .https),
            Benefit(symbol: "terminal.fill", tint: Theme.network, title: "Coding agents that use your setup",
             text: "Connect them with MCP, and they start, stop and check your projects the way you set them up.", scene: .agents),
            Benefit(symbol: "gauge.with.dots.needle.67percent", tint: Theme.memory, title: "See what your Mac is busy with",
             text: "Servers, ports, containers and databases in one place, and why your Mac is slow when it is.", scene: .widgets),
    ]
    private var hello: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 6) {
                ForEach(Self.benefits.indices, id: \.self) { i in
                    let b = Self.benefits[i], on = benefit == i, shape = RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                    Button { benefitAuto = false; withAnimation(reduceMotion ? nil : Motion.reveal) { benefit = i } } label: {
                        FeatureRow(symbol: b.symbol, tint: b.tint, title: b.title, text: b.text)
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 13)
                            .background(Color(nsColor: b.tint).opacity(on ? 0.13 : 0), in: shape)
                            .overlay(shape.strokeBorder(Color(nsColor: b.tint).opacity(on ? 0.45 : 0)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).arrives(i)
                }
            }
            Spacer(minLength: 0)
            Label("Setup takes about a minute. Every step can be skipped, and everything changed later in Settings.", systemImage: "clock")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    // MARK: Step 2: projects

    private var projects: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "folder").foregroundStyle(.secondary).accessibilityHidden(true)
                Text((folder as NSString).abbreviatingWithTildeInPath).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                if !imported.isEmpty {
                    Text("and \(imported.count) from \(Set(imported.map(\.from)).sorted().joined(separator: " and "))")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        .help(imported.map { ($0.root as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n"))
                }
                Spacer()
                Button("Choose Folder…") { choose() }.secondaryAction().controlSize(.small)
            }
            Group {
                if let found {
                    if found.isEmpty {
                        Empty(title: again ? "Nothing new here" : "No projects found here", icon: "folder.badge.questionmark",
                              text: again ? "Every project in this folder is already on Projects. Choose another folder to look there." : "Choose the folder you keep your projects in, or add them later from Projects › Add Project.")
                            .frame(maxWidth: .infinity, maxHeight: .infinity).padding()
                    } else {
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(Array(found.enumerated()), id: \.element.root) { i, s in row(s, last: i == found.count - 1).arrives(i) }
                            }
                        }
                    }
                } else {
                    Loading(text: "Looking for projects…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentPanel(cornerRadius: 10)
            if let found, !found.isEmpty {
                HStack {
                    Button(picked.count == found.count ? "Untick All" : "Tick All") {
                        picked = picked.count == found.count ? [] : Set(found.map(\.root))
                    }.buttonStyle(.link)
                    Spacer()
                    Text("\(picked.count) of \(found.count) ticked").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }

    private func row(_ s: Stack, last: Bool) -> some View {
        let on = picked.contains(s.root), flip = { if on { picked.remove(s.root) } else { picked.insert(s.root) } }
        // The whole row ticks it, not just the box.
        return HoverRow(selected: on, last: last, action: { flip() }) {
            Toggle(s.name, isOn: Binding(get: { on }, set: { _ in flip() })).toggleStyle(.checkbox).labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).font(.body.weight(.medium))
                Text((s.root as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                ForEach(Array(s.parts.prefix(3).enumerated()), id: \.offset) { _, p in
                    if let port = p.port { PortTag(port: port, label: p.name) } else { Chip("", p.name, .neutral) }
                }
                if s.parts.count > 3 { Chip("", "+\(s.parts.count - 3)", .neutral, help: s.parts.dropFirst(3).map(\.name).joined(separator: ", ")) }
            }
        }
    }

    // MARK: Step 3: features

    private var featureList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if kinds.isEmpty { Loading(text: "Looking at this Mac…").frame(height: 240) }
                else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(Array(kinds.enumerated()), id: \.element.id) { i, k in
                            LineupCard(kind: k, on: Binding(get: { ticked.contains(k.id) }, set: { tick(k, $0) })).arrives(i)
                        }
                    }
                }
                if !Brew.installed && !kinds.isEmpty && !Demo.on {
                    // Devtop needs nothing else, but Homebrew is how it installs servers and tools.
                    Notice(symbol: "mug", tone: .info, title: "Homebrew isn't installed",
                           text: "Devtop works without it. With it, Devtop can also set up database servers, Redis and Xdebug for you.") {
                        Button("Install in Terminal") { Integrations.run(HomebrewSetup.command, in: Integrations.terminal, name: "install-homebrew") }
                            .help("Runs Homebrew's own installer, from brew.sh, in a Terminal window: it asks for your password")
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).contentPanel(cornerRadius: 10)
                }
                DisclosureGroup(isExpanded: $oneByOne) {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Module.groups, id: \.0) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(group.0).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                                ForEach(group.1) { m in moduleRow(m) }
                            }
                        }
                    }
                    .padding(.top, 10).padding(.leading, 2)
                } label: {
                    Text("Choose features one by one").font(.callout.weight(.medium))
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        .onTapGesture { withAnimation(reduceMotion ? nil : Motion.reveal) { oneByOne.toggle() } }
                }
                .padding(.top, 2)
            }
            .padding(.trailing, 4)
        }
    }

    private func moduleRow(_ m: Module) -> some View {
        FeatureRow(symbol: m.symbol, tint: .controlAccentColor, title: m.title, text: m.unavailable ?? m.short, dimmed: m.unavailable != nil) {
            Toggle(m.title, isOn: Binding(get: { features.contains(m) }, set: { if $0 { features.insert(m) } else { features.remove(m) } }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
        }
        .help(m.summary)
    }

    /// Ticking a card switches on what helps with it; unticking switches that off unless another ticked card needs it.
    private func tick(_ k: LineupKind, _ on: Bool) {
        if on { ticked.insert(k.id) } else { ticked.remove(k.id) }
        let want = Set(kinds.filter { ticked.contains($0.id) }.flatMap(\.modules))
        if on { features.formUnion(k.modules.filter { $0.unavailable == nil }) }
        else { features.subtract(Set(k.modules).subtracting(want)) }
    }

    private func readLineup() async {
        let folder = folder
        used = Starters.used(roots: Starters.roots(model, folder: folder))
        let counts = used
        let (k, more) = await Task.detached { (Lineup.kinds(used: counts, folder: folder), Lineup.elsewhere()) }.value
        kinds = k
        if again { // as things are: a card is ticked when all it switches on is on
            ticked = Set(k.filter { $0.modules.isEmpty ? $0.evidence != nil : $0.modules.allSatisfy { $0.unavailable != nil || features.contains($0) } }.map(\.id))
            domains = domainsReady && Module.domains.isOn
            return
        }
        ticked = Set(k.filter { $0.evidence != nil }.map(\.id))
        imported = more.filter { r in !r.root.hasPrefix(folder + "/") && !model.stacks.stacks.contains { $0.root == r.root } }
        // Features follow what was found: on for ticked cards, off for the rest (unless a ticked card needs them).
        let want = Set(k.filter { ticked.contains($0.id) }.flatMap(\.modules)).filter { $0.unavailable == nil }
        let unwanted = Set(k.filter { !ticked.contains($0.id) }.flatMap(\.modules)).subtracting(want)
        features.formUnion(want); features.subtract(unwanted)
    }

    // MARK: Step 4: addresses and mail

    /// Demo: -demoDomainsNotSetUp YES shows the step as on a Mac without local domains.
    private var domainsReady: Bool { model.localDomains.running && !(Demo.on && UserDefaults.standard.bool(forKey: "demoDomainsNotSetUp")) }
    private var addresses: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 12) {
                    FeatureRow(symbol: "lock.fill", tint: Theme.cpu, title: "Local addresses with HTTPS",
                               text: "Open projects at a name such as https://\(chosen.first.map { DomainName.suggestion($0.name) } ?? "bakery.test"), with certificates your browser trusts. Works beside Herd, Valet and Caddy.") {
                        Toggle("Local addresses with HTTPS", isOn: Binding(get: { domains }, set: { domains = $0; showsMail = false })).toggleStyle(.switch).labelsHidden()
                    }
                    if !chosen.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(chosen.prefix(4), id: \.root) { s in addressRow(s) }
                            if chosen.count > 4 { Text("and \(chosen.count - 4) more").font(.caption).foregroundStyle(.secondary) }
                        }
                        .padding(.leading, 44)
                    }
                    if domainsReady {
                        Label("Already set up on this Mac: no password needed.", systemImage: "checkmark.circle")
                            .font(.callout).foregroundStyle(Color(nsColor: Tone.good.color)).padding(.leading, 44)
                    } else {
                        Notice(symbol: "key.fill", tone: .info, title: "macOS asks for your password twice",
                               text: "Once to install Devtop's small network helper, and once to trust its certificates. Both can be removed later from Domains › Setup.")
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(nsColor: Theme.border)))
                            .padding(.leading, 44)
                            .help("The helper adds a resolver file for each name and forwards ports 80 and 443 on Devtop's own address, 127.77.0.1, so nothing else on 127.0.0.1 is touched. The certificates come from a certificate authority made on this Mac, trusted for your user only.")
                    }
                }
                .padding(Metrics.cardPadding).contentPanel(cornerRadius: Metrics.radius)

                FeatureRow(symbol: "envelope.fill", tint: Theme.memory, title: "Catch the email your projects send",
                           text: "Mail sent to 127.0.0.1, port 8135 shows up in Devtop's Mail screen and never reaches real inboxes.") {
                    Toggle("Catch email", isOn: Binding(get: { features.contains(.mail) }, set: { if $0 { features.insert(.mail) } else { features.remove(.mail) }; showsMail = true }))
                        .toggleStyle(.switch).labelsHidden()
                }
                .help("No password needed. Mail shows ready-to-copy settings for Laravel, Node, Rails, Django and plain .env files.")
                .padding(Metrics.cardPadding).contentPanel(cornerRadius: Metrics.radius)
            }
        }
    }

    private func addressRow(_ s: Stack) -> some View {
        HStack(spacing: 8) {
            Text("https://" + DomainName.suggestion(s.name)).font(.callout.monospaced()).foregroundStyle(domains ? Color.accentColor : Color.secondary).lineLimit(1)
            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary).accessibilityLabel("goes to")
            if let p = Self.webPart(s), let port = p.port { PortTag(port: port, label: p.name) }
            else { Text("no port yet").font(.callout).foregroundStyle(.secondary) }
        }
    }

    // MARK: Step 5: coding agents

    /// Something to ask a connected agent, about the user's own project when there is one.
    private var question: String { "Start \(chosen.first?.name ?? model.stacks.stacks.first?.name ?? "my project") and tell me if anything breaks" }
    private var agents: some View {
        let linked = links.rows.contains { $0.state == .connected }
        let waiting = links.rows.filter { $0.state == .available }.map(\.app)
        return ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("MCP is how a coding agent uses other apps. Devtop has an MCP server of its own: it runs on this Mac and needs no account or key.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    FlowChips { ForEach(ConnectAgents.abilities, id: \.name) { a in Chip(a.symbol, a.name, .neutral, help: a.text) } }
                }
                .padding(Metrics.cardPadding).frame(maxWidth: .infinity, alignment: .leading).contentPanel(cornerRadius: Metrics.radius)
                HStack {
                    number(1, "Press Connect", "Adds Devtop to that app's list of MCP servers.", done: linked)
                    Spacer(minLength: 8)
                    if waiting.count > 1 { ActionButton("Connect All", symbol: "link") { links.connect(waiting) }.controlSize(.small).disabled(!links.busy.isEmpty) }
                }
                ConnectAgents(embedded: true)
                number(2, "Start a new session in it", "An agent that is already open doesn't see Devtop until then.")
                number(3, "Ask it something", "Its own settings decide what it may do without asking you.")
                    .help("What an agent reads through Devtop goes to the service that agent runs on.")
                HStack(spacing: 10) {
                    Text(question).font(.callout.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Button(copied ? "Copied" : "Copy") { Format.copy(question); copied = true }.secondaryAction().controlSize(.small)
                }
                .padding(Metrics.cardPadding).contentPanel(cornerRadius: Metrics.radius)
            }
            .padding(.trailing, 4).padding(.bottom, 2)
        }
    }
    private func number(_ n: Int, _ title: String, _ text: String, done: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group { if done { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: Tone.good.color)) } else { Image(systemName: "\(n).circle.fill").foregroundStyle(Color(nsColor: Theme.network)) } }
                .font(.title3).accessibilityLabel(done ? "Done" : "Step \(n)")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Step 6: ready

    private var done: some View {
        let on = Module.allCases.filter { features.contains($0) || ($0 == .domains && domains) || ($0 == .stacks && !chosen.isEmpty) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !on.isEmpty {
                    Text("Switched on").font(.headline)
                    FlowChips { ForEach(on) { m in Chip(m.symbol, m.title, .good, help: m.summary) } }
                        .accessibilityElement(children: .combine).accessibilityLabel("Switched on: " + on.map(\.title).joined(separator: ", "))
                }
                Text("What to try first").font(.headline).padding(.top, 4)
                VStack(spacing: 0) {
                    let items = tryFirst
                    ForEach(items.indices, id: \.self) { i in
                        let t = items[i]
                        FeatureRow(symbol: t.symbol, tint: t.tint, title: t.title, text: t.text) {
                            Button(t.button) { finish(then: t.go) }.secondaryAction().controlSize(.small)
                        }
                        .padding(.vertical, 9).arrives(i + 2)
                        if i < items.count - 1 { RowDivider() }
                    }
                }
                .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 2).contentPanel(cornerRadius: Metrics.radius)
            }
            .padding(.bottom, 2)
        }
    }

    private struct Try { let symbol: String, tint: NSColor, title: String, text: String, button: String, go: () -> Void }
    private var tryFirst: [Try] {
        var out: [Try] = []
        let model = model
        if let first = chosen.first {
            out.append(Try(symbol: "play.fill", tint: Tone.good.color, title: "Start \(first.name)", text: "Press Start on its card: every part comes up on its own port.",
                           button: "Show Projects", go: { model.show(.projects) }))
        } else {
            out.append(Try(symbol: "plus", tint: Tone.good.color, title: "Add a project", text: "Projects › Add Project works out its parts and gives each a free port.",
                           button: "Show Projects", go: { model.show(.projects) }))
        }
        if ticked.contains("db"), kinds.first(where: { $0.id == "db" })?.evidence == nil, Brew.installed || Demo.on {
            out.append(Try(symbol: "cylinder.split.1x2.fill", tint: Theme.disk, title: "Make a database server",
                           text: "Any version of PostgreSQL, MySQL, MariaDB or Redis, on its own port.",
                           button: "New Server…", go: { model.section = .databases; model.newDBServer = true }))
        }
        if domains {
            out.append(Try(symbol: "lock.fill", tint: Theme.cpu, title: "Open a project at its address", text: "Domains lists each name, its certificate and the requests it serves.",
                           button: "Show Domains", go: { model.show(.domains) }))
        }
        if features.contains(.mail) {
            out.append(Try(symbol: "envelope.fill", tint: Theme.memory, title: "Send yourself a test email", text: "Mail shows the settings to paste into your project's .env.",
                           button: "Show Mail", go: { model.show(.mail) }))
        }
        if links.rows.contains(where: { $0.state == .connected }) {
            let q = question
            out.insert(Try(symbol: "terminal.fill", tint: Theme.network, title: "Ask your coding agent", text: "In a new session: “\(q)”.", button: "Copy", go: { Format.copy(q) }), at: 1)
        }
        out.append(Try(symbol: "command", tint: Theme.network, title: "Find anything with ⌘K", text: "Type a port, a project or a process to jump straight to it.",
                       button: "Try It", go: { model.palette = true }))
        return Array(out.prefix(4))
    }

    // MARK: Finding projects, finishing

    private func look() async {
        found = nil
        if Demo.on { found = Demo.suggestions; picked = Set(Demo.suggestions.map(\.root)); return }
        let saved = Set(model.stacks.stacks.map(\.root)), registry = model.registry, taken = model.takenPorts, folder = folder
        // A project that runs now keeps the ports it has.
        let running = Dictionary((model.live.snapshot?.procs ?? []).compactMap { p in p.projectRoot.map { ($0, p.listeners.map(\.port).filter(AgentSession.served)) } }, uniquingKeysWith: { Array(Set($0 + $1)) })
        let list = await Task.detached { () -> [Stack] in
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }
                .sorted { $0.lowercased() < $1.lowercased() }
            var used = taken
            // Sites Herd and Valet serve from elsewhere come along too.
            let more = Lineup.elsewhere().map(\.root).filter { !$0.hasPrefix(folder + "/") }
            return (names.map { folder + "/" + $0 } + more).filter { !saved.contains($0) }.compactMap { root in
                let p = StackSuggest.parts(root: root, registry: registry, taken: used, own: running[root] ?? [])
                used.formUnion(p.flatMap(\.ports))
                return p.isEmpty ? nil : Stack(root: root, parts: p)
            }
        }.value
        found = list; picked = again ? [] : Set(list.map(\.root))
    }

    private func choose() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "Look Here"
        p.directoryURL = URL(fileURLWithPath: folder)
        if p.runModal() == .OK, let u = p.url { folder = u.path }
    }

    /// Ends setup, from the last step, Skip or a "try first" button: keeps what was confirmed, then runs `then`.
    private func finish(then: (() -> Void)? = nil) {
        let past = { (s: Step) in reached.rawValue > s.rawValue }
        let add = past(.projects) ? chosen : []
        let linkDomains = past(.addresses) && domains
        dismiss()
        guard !Demo.on else { then?(); return } // demo: the user's settings are left alone
        UserDefaults.standard.set(true, forKey: "welcomed")
        if !again { UserDefaults.standard.set(true, forKey: GettingStarted.key) } // Overview's Getting started card
        WhatsNew.recordLaunch()                                    // a first install never sees What's New
        if let want = again ? kept : features {
            for m in Module.allCases where store.isOn(m) != want.contains(m) { store.set(m, want.contains(m)) }
        }
        // New Project offers the frameworks the developer's projects use first.
        if !again { Starters.save(Set(ProjectTemplate.preferred(chosen: nil, used: used).map(\.id))) }
        if !add.isEmpty {
            store.set(.stacks, true)
            for s in add { model.stacks.save(s) }
            model.section = .projects
        }
        if linkDomains {
            store.set(.domains, true)
            let local = model.localDomains
            if !local.running { local.setUp() }
            // Link each project's address once devtopd is up (the password prompts can take a while).
            Task { @MainActor in
                for _ in 0..<240 where !local.running { try? await Task.sleep(for: .milliseconds(500)) }
                guard local.running else { return }
                for s in add { if let p = Self.webPart(s), let port = p.port {
                    local.link(project: s.root, part: p.name, port: port, domains: [DomainName.suggestion(s.name)], https: true)
                } }
            }
        }
        then?()
    }
}

/// The ticked projects as they'll stand on Projects: each drops in when ticked and leaves when unticked.
private struct ProjectsPicture: View {
    let stacks: [Stack], size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let shown = Array(stacks.prefix(6))
        StageGround(tint: Tone.good.color, size: size) {
            VStack(spacing: 10) {
                if stacks.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "square.dashed").font(.system(size: 34)).foregroundStyle(.secondary)
                        Text("Tick a project and it appears here").font(.callout).foregroundStyle(.secondary)
                    }.transition(.opacity)
                }
                ForEach(shown, id: \.root) { s in
                    let f = Frameworks.of(s).first
                    HStack(spacing: 10) {
                        if let l = f?.logo.flatMap({ Icons.logoTile($0, side: 28) }) { Image(nsImage: l).resizable().interpolation(.high).frame(width: 28, height: 28) }
                        else { FeatureIcon(symbol: "folder.fill", tint: Theme.cpu, side: 28) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.name).font(.callout.weight(.semibold)).lineLimit(1)
                            Text(f?.name ?? "\(s.parts.count) \(s.parts.count == 1 ? "part" : "parts")").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        HStack(spacing: 4) { ForEach(Array(s.parts.compactMap(\.port).prefix(2)), id: \.self) { PortTag(port: $0) } }
                    }
                    .padding(.horizontal, 12).frame(width: 308, height: 50).contentPanel(cornerRadius: 11)
                    .transition(.asymmetric(insertion: .scale(scale: 0.7).combined(with: .opacity).combined(with: .offset(y: -24)), removal: .scale(scale: 0.8).combined(with: .opacity)))
                }
                if stacks.count > shown.count {
                    Text("and \(stacks.count - shown.count) more").font(.callout.weight(.medium)).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
                }
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.3), value: stacks.map(\.root))
        }
    }
}

/// Every feature that will be on, popping in and out as cards are ticked.
private struct FeaturesPicture: View {
    let features: [Module], size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        StageGround(tint: Theme.network, size: size) {
            VStack(spacing: 16) {
                HStack(spacing: 6) {
                    Text("\(features.count)").font(.system(size: 26, weight: .bold)).monospacedDigit().contentTransition(.numericText(value: Double(features.count)))
                    Text(features.count == 1 ? "feature on" : "features on").foregroundStyle(.secondary)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(76), spacing: 8), count: 4), spacing: 12) {
                    ForEach(features) { m in
                        VStack(spacing: 5) {
                            FeatureIcon(symbol: m.symbol, tint: Self.tints[(Module.allCases.firstIndex(of: m) ?? 0) % Self.tints.count], side: 34)
                            Text(m.title).font(.caption2.weight(.medium)).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center).frame(height: 27, alignment: .top)
                        }
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                    }
                }
            }
            .padding(14)
            .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.35), value: features)
        }
    }
    private static let tints = [Theme.cpu, Theme.network, Theme.memory, Theme.disk, Tone.good.color, Theme.network2]
}
