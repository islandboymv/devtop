import Engine
import SwiftUI

/// Projects › New Project, step by step: what it is, what it's built with, its name, then Devtop makes it. Each app comes
/// from its framework's own generator and gets a fixed port and an address with HTTPS; several share one folder, one
/// repository and one `.devtop.yaml`, and know where the API is. Everything is filled in: name it and press Create.
struct NewProjectSheet: View {
    let model: Model
    @ObservedObject var stacks: StackStore
    var opened: (String) -> Void = { _ in }
    var existing: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @AppStorage("newProjectTemplate") private var templateID = "next"
    @AppStorage("newProjectShape") private var shape = Shape.one
    @AppStorage("newProjectFolder") private var parent = ""
    @State private var page = 0
    @State private var apps: [ProjectPlan.App] = []
    @State private var picked: UUID?
    @State private var name = ""
    @State private var domain = true
    @State private var database = "" // a server id, or "" for none
    @State private var start = true
    @State private var servers: [DBServer] = []
    @State private var steps: [Step] = []
    @State private var output: [String] = []
    @State private var running = false
    @State private var done: String?
    @State private var problem: String?
    /// This sheet made the project's folder, so it may clear it away to try again.
    @State private var made = false
    @AppStorage(Starters.key) private var startersRaw = ""
    @AppStorage("newProjectCustomCreate") private var customCreate = ""
    @AppStorage("newProjectCustomRun") private var customRun = ""
    @State private var allStarters = false
    @State private var choosing = false
    @State private var used: [String: Int] = [:]
    @State private var tools: Set<String>? = Starters.tools
    @FocusState private var naming: Bool

    struct Step: Identifiable { let id: String; let title: String; var state: State = .waiting; enum State { case waiting, working, done, failed, skipped } }
    /// What a project can be, as the apps it starts with.
    enum Shape: String, CaseIterable, Identifiable {
        case one, site, admin, phone
        var id: String { rawValue }
        var title: String { switch self { case .one: "One app"; case .site: "Website and API"; case .admin: "Website, admin and API"; case .phone: "Phone app and API" } }
        var detail: String {
            switch self {
            case .one: "A website, an API or anything else, on its own"
            case .site: "Pages people visit, and the API behind them"
            case .admin: "A second site for your team, on the same API"
            case .phone: "An iOS and Android app, and the API behind it"
            }
        }
        var apps: [(name: String, kind: ProjectTemplate.Kind)] {
            switch self { case .one: [("web", .web)]; case .site: [("web", .web), ("api", .api)]; case .admin: [("web", .web), ("admin", .web), ("api", .api)]; case .phone: [("mobile", .mobile), ("api", .api)] }
        }
    }
    private static let pages = ["What it is", "What it's built with", "Name and details", "Create"]

    /// The developer's starters first; the rest under All Starters.
    private var preferred: [ProjectTemplate] { ProjectTemplate.preferred(chosen: Starters.parse(startersRaw), used: used) }
    private var several: Bool { apps.count > 1 }
    private var custom: Bool { apps.first?.template.id == "custom" }
    private var missing: [String] { apps.flatMap { Starters.missing($0.template, tools) }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    /// How to get what's missing. Creating the project does it first.
    private var install: ToolInstall? { ToolInstall.plan(missing, has: tools ?? []) }
    private var folder: String { parent.isEmpty ? (model.registry?.scope ?? NSHomeDirectory() + "/dev") : parent }
    private var domains: Bool { Module.domains.isOn && model.localDomains.installed }
    private var plan: ProjectPlan { ProjectPlan(name: name, parent: folder, apps: apps, domains: domains && domain) }
    private var nameProblem: String? {
        if name.isEmpty { return nil }
        if !ProjectTemplate.validName(name) { return "Use lowercase letters, digits and hyphens, starting with a letter." }
        if steps.isEmpty, FileManager.default.fileExists(atPath: plan.root) { return "\((plan.root as NSString).abbreviatingWithTildeInPath) already exists." }
        return nil
    }
    private func portProblem(_ a: ProjectPlan.App) -> String? {
        guard let p = a.port, p >= 1024 else { return "Use a port from 1024 to 65535." }
        if apps.contains(where: { $0.id != a.id && $0.port == p }) { return "Two apps can't share a port." }
        if model.takenPorts.contains(p) { return "Something is already listening on \(p)." }
        if let owner = model.registry?.owner(p) { return "\(p) belongs to \(owner) in your port registry." }
        return nil
    }
    private var ready: Bool {
        !name.isEmpty && nameProblem == nil && (missing.isEmpty || install?.needsHomebrew == false) && apps.allSatisfy { portProblem($0) == nil && (!several || plan.problem($0) == nil) }
    }

    var body: some View {
        StepFrame(steps: Self.pages, current: page, title: title, subtitle: subtitle) {
            switch page {
            case 0: kinds
            case 1: built
            case 2: details
            default: progress
            }
        } leading: {
            if page == 0 { Button("Add Existing Folder…") { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { existing() } }.buttonStyle(.link) }
            if page == 1 {
                Button("Choose Your Starters…") { choosing = true }.buttonStyle(.link).help("Pick which starters come first")
            }
        } trailing: {
            if let done {
                Button("Close") { dismiss() }.secondaryAction()
                Button("Open Project") { dismiss(); opened(done) }.primaryAction().keyboardShortcut(.defaultAction)
            } else {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction().disabled(running)
                if page > 0, !running { Button("Back") { back() }.secondaryAction() }
                switch page {
                case 0, 1: Button("Continue") { go(page + 1) }.primaryAction().keyboardShortcut(.defaultAction).disabled(page == 1 && custom && (customCreate.isEmpty || customRun.isEmpty))
                case 2: Button(install.map { "Install \($0.title) and Create" } ?? "Create Project") { steps = []; create() }.primaryAction().keyboardShortcut(.defaultAction).disabled(!ready)
                default: Button(running ? "Creating…" : "Try Again") { create() }.primaryAction().keyboardShortcut(.defaultAction).disabled(running)
                }
            }
        }
        .frame(width: 760, height: 640)
        .sheet(isPresented: $choosing) { StarterChooserSheet(model: model) }
        .task {
            used = Starters.used(roots: Starters.roots(model))
            if apps.isEmpty { fill(shape) }
            demoPage()
            Task {
                tools = await Starters.checkTools()
                // Someone who leaves to install Homebrew comes back to a sheet that knows.
                guard !Demo.on, !Brew.installed else { return }
                while !Task.isCancelled, !Brew.installed { try? await Task.sleep(for: .seconds(4)) }
                if !Task.isCancelled { tools = await Starters.checkTools() }
            }
            if Demo.on { servers = Demo.databases.map(\.0).filter { ["postgresql", "mysql"].contains($0.engine) }; return }
            let procs = model.live.snapshot?.procs ?? []
            servers = await Task.detached {
                DBControl.all(procs: procs).databases
                    .filter { ($0.running || $0.managed) && ["postgresql", "mysql", "mariadb"].contains($0.engine) }
            }.value
        }
    }
    private var title: String {
        switch page {
        case 0: "What are you making?"
        case 1: several ? "What is each app built with?" : "What is it built with?"
        case 2: "What's it called?"
        default: done != nil ? "\(name) is ready" : problem != nil ? "\(name) isn't finished" : "Making \(name)"
        }
    }
    private var subtitle: String? {
        switch page {
        case 0: "Several apps share one folder and one repository, and start together."
        case 1: several ? "Pick an app, then its starter. These are the ones you use most." : "The ones you use most come first."
        case 2: "Type a name. Everything else is ready, and you can change it."
        default: done.map { "In \(($0 as NSString).abbreviatingWithTildeInPath)" + (start ? ", and starting now." : ".") }
        }
    }

    // MARK: Moving between steps

    /// The starter a kind of app gets until another is picked: the developer's favourite of that kind.
    private func favourite(_ k: ProjectTemplate.Kind) -> ProjectTemplate {
        let id = switch k { case .web: "next"; case .api: "laravel"; case .mobile: "expo" }
        return preferred.first { $0.kind == k } ?? ProjectTemplate.all.first { $0.id == id }!
    }
    private func start(_ s: Shape) -> [ProjectPlan.App] {
        if s == .one { return [.init(name: "web", template: templateID == "custom" ? .custom(create: customCreate, run: customRun) : ProjectTemplate.all.first { $0.id == templateID } ?? favourite(.web))] }
        return s.apps.map { .init(name: $0.name, template: favourite($0.kind)) }
    }
    private func fill(_ s: Shape) { shape = s; apps = start(s); picked = apps.first?.id; allStarters = false }
    private func go(_ p: Int) {
        if p == 2 {
            if custom { apps[0].template = .custom(create: customCreate.trimmingCharacters(in: .whitespaces), run: customRun.trimmingCharacters(in: .whitespaces)) }
            var taken = model.takenPorts.union(stacks.stacks.flatMap { $0.parts.compactMap(\.port) }).union(apps.compactMap(\.port))
            for i in apps.indices where apps[i].port == nil {
                apps[i].port = ProjectPlan.port(apps[i].template.kind, registry: model.registry, taken: taken)
                if let p = apps[i].port { taken.insert(p) }
            }
            DispatchQueue.main.async { naming = true }
        }
        withAnimation(Motion.content) { page = p }
    }
    private func back() {
        if page == 3 {
            if made { clear(plan.root); made = false }
            steps = []; output = []; problem = nil
        }
        withAnimation(Motion.content) { page -= 1 }
    }
    /// What a failed try left behind goes to the Trash, and only when this sheet made it.
    private func clear(_ path: String) { if FileManager.default.fileExists(atPath: path) { try? FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil) } }
    /// For pictures: which step, and which kind of project.
    private func demoPage() {
        let d = UserDefaults.standard
        guard d.bool(forKey: "demoNewProject"), let to = d.string(forKey: "demoNewStep").flatMap({ Int($0) }) else { return }
        if let s = d.string(forKey: "demoNewShape").flatMap(Shape.init) { apps = start(s); picked = apps.first?.id }
        name = d.string(forKey: "demoNewName") ?? "shop"
        if d.bool(forKey: "demoNewDatabase") { database = Demo.databases[0].0.id }
        if to >= 2 { go(2) }
        page = min(to, 2)
        if to == 3, Demo.on { create() }
    }

    // MARK: 1. What it is

    private var kinds: some View {
        VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(Shape.allCases) { s in
                    ChoiceTile(on: shape == s, help: "") { fill(s) } content: {
                        VStack(alignment: .leading, spacing: 12) {
                            // What each app is for. What it's built with is the next step's question.
                            ProjectMap(apps: start(s), roles: true).frame(maxWidth: .infinity, minHeight: 112)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(s.title).font(.headline)
                                Text(s.detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }.padding(14)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Next, pick from \(ProjectTemplate.all.count) starters\(shape == .one ? ", or use your own command" : "")").font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 8) { ForEach(ProjectTemplate.all) { t in StarterLogo(template: t, side: 26).help(t.name).accessibilityLabel(t.name) } }
            }
        }
    }

    // MARK: 2. What it's built with

    private var current: Int? { apps.firstIndex { $0.id == picked } ?? apps.indices.first }
    private var built: some View {
        VStack(alignment: .leading, spacing: 14) {
            if several {
                FlowLayout(spacing: 8) {
                    ForEach(apps) { a in
                        ChoiceTile(on: current.map { apps[$0].id } == a.id, help: "Choose what \(a.name) is built with") { picked = a.id; allStarters = false } content: {
                            HStack(spacing: 8) {
                                StarterLogo(template: a.template, side: 26)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(a.name).fontWeight(.semibold)
                                    Text(a.template.name).font(.caption).foregroundStyle(.secondary)
                                }
                                if apps.count > 2 { IconButton("xmark", "Leave \(a.name) out") { apps.removeAll { $0.id == a.id }; picked = apps.first?.id } }
                            }.padding(.horizontal, 10).padding(.vertical, 7)
                        }.fixedSize()
                    }
                    Menu("Add App") {
                        Button("Website") { add("site", .web) }
                        Button("API") { add("service", .api) }
                        Button("Phone App") { add("mobile", .mobile) }
                    }.menuButton().padding(.vertical, 5)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let i = current {
                        let kind = apps[i].template.kind
                        let first = preferred.filter { !several || $0.kind == kind }, same = ProjectTemplate.all.filter { $0.kind == kind && !first.contains($0) }
                        let top = several ? first + same : first
                        let rest = ProjectTemplate.all.filter { !top.contains($0) }
                        grid(several ? top : top + [.custom(create: "", run: "")], i)
                        if !several, custom { own }
                        Button(allStarters ? "Fewer Starters" : "All Starters (\(rest.count) more)") { withAnimation(Motion.content) { allStarters.toggle() } }.buttonStyle(.link).font(.callout)
                        if allStarters || (!several && !custom && !top.contains(apps[i].template)) { grid(rest, i) }
                    }
                }.padding(2)
            }
        }
    }
    private func add(_ base: String, _ k: ProjectTemplate.Kind) {
        let free = ([base] + (2...9).map { "\(base)\($0)" }).first { n in !apps.contains { $0.name == n } } ?? base
        let a = ProjectPlan.App(name: free, template: favourite(k)); apps.append(a); picked = a.id
    }
    private func grid(_ list: [ProjectTemplate], _ i: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(list) { t in
                StarterTile(template: t, on: t.id == apps[i].template.id, caption: t.id == "custom" ? "Any generator, with its port and address set up" : Starters.first(Starters.missing(t, tools))) {
                    if apps[i].template.kind != t.kind { apps[i].port = nil }
                    apps[i].template = t
                    if !several { templateID = t.id }
                }
            }
        }
    }
    private var own: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                Text("Command").foregroundStyle(.secondary)
                TextField("npx create-payload-app@latest {name} --yes", text: $customCreate).inputField().font(.system(.body, design: .monospaced))
            }
            GridRow {
                Text("Run with").foregroundStyle(.secondary)
                TextField("npm run dev -- --port {port}", text: $customRun).inputField().font(.system(.body, design: .monospaced))
            }
        }.help("It runs without a terminal, so it must not ask questions. {name} is the new folder and {port} the port.")
    }

    // MARK: 3. Name and details

    private var details: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                TextField("Project name", text: $name).textFieldStyle(.plain).font(.title3.weight(.semibold)).focused($naming)
                    .padding(.horizontal, 12).frame(height: 42).modifier(ControlBox())
                HStack(spacing: 6) {
                    if let nameProblem { note(nameProblem) } else {
                        Image(systemName: "folder").foregroundStyle(.secondary)
                        Text((preview.root as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Button("Change Folder…") { choose() }.buttonStyle(.link)
                }.font(.callout)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // The project as it will be, with its addresses following the name as it's typed.
                    if several { ProjectMap(apps: apps, addresses: preview).frame(maxWidth: .infinity) }
                    VStack(spacing: 0) {
                        ForEach($apps) { $a in
                            row($a)
                            if a.id != apps.last?.id { RowDivider() }
                        }
                    }.modifier(ControlBox())
                    HStack(alignment: .top, spacing: 12) {
                        if domains { option("lock", "HTTPS address", several ? "A .test address for each, on this Mac" : "A .test address, on this Mac", $domain) }
                        option("play", "Start when ready", several ? "Run them as soon as they're made" : "Run it as soon as it's made", $start)
                        if !servers.isEmpty { databaseOption.frame(width: 276) }
                    }.fixedSize(horizontal: false, vertical: true)
                    if let install {
                        if install.needsHomebrew {
                            Notice(symbol: "shippingbox", tone: .info, title: "\(install.title) comes from Homebrew", text: "Homebrew isn't on this Mac yet. Install it once, and Devtop can set up the rest. This notices by itself when it's there.") {
                                Button("Get Homebrew") { NSWorkspace.shared.open(Brew.site) }
                            }
                        } else {
                            Notice(symbol: "arrow.down.circle", tone: .info, title: "\(install.title) isn't on this Mac yet", text: "Devtop installs it first, then makes your project.") { EmptyView() }.help(install.command)
                        }
                    }
                }.padding(1)
            }
        }
    }
    /// The plan under a stand-in name until there is one, so folders and addresses show from the start.
    private var preview: ProjectPlan { var p = plan; if name.isEmpty { p.name = "project-name" }; return p }
    private func option(_ symbol: String, _ title: String, _ text: String, _ on: Binding<Bool>) -> some View {
        ChoiceTile(on: on.wrappedValue) { on.wrappedValue.toggle() } content: {
            optionText(symbol, title, text) { Image(systemName: on.wrappedValue ? "checkmark.square.fill" : "square").foregroundStyle(on.wrappedValue ? Color.accentColor : .secondary) }
        }
    }
    private func optionText<T: View>(_ symbol: String, _ title: String, _ text: String, @ViewBuilder trailing: () -> T) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: symbol).foregroundStyle(Color.accentColor).frame(width: 16)
                Text(title).fontWeight(.semibold).lineLimit(1)
                Spacer(minLength: 4)
                trailing()
            }.frame(height: Metrics.smallControl)
            Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private var databaseOption: some View {
        let s = servers.first { $0.id == database }
        let text = s.map { "Creates \(DBTools.suggestedName(project: preview.name))" + (several ? " for \(holder.name)" : "") + ($0.running ? "" : ", and starts \($0.type)") }
        return optionText("cylinder.split.1x2", "Database", text ?? "Creates one and connects \(several ? holder.name : "your app") to it") {
            MenuPicker(options: [""] + servers.map(\.id), selection: $database) { id in
                servers.first { $0.id == id }.map { "\($0.type) :\(String($0.port))" } ?? "None"
            }.controlSize(.small)
        }
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(s != nil ? Color.accentColor : Color(nsColor: Theme.controlBorder), lineWidth: s != nil ? 2 : 1).allowsHitTesting(false))
        .background(s != nil ? Color.accentColor.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    /// The app a database is for: the API, else the one there is.
    private var holder: ProjectPlan.App { plan.api ?? plan.front ?? apps[0] }
    private func row(_ a: Binding<ProjectPlan.App>) -> some View {
        let app = a.wrappedValue
        let trouble = (several ? plan.problem(app) : nil) ?? portProblem(app)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                StarterLogo(template: app.template, side: 30)
                if several { TextField("web", text: a.name).inputField().frame(width: 110).help("Its folder in the project, and its name in Devtop") }
                Text(app.template.name).foregroundStyle(several ? .secondary : .primary).lineLimit(1)
                Spacer(minLength: 8)
                if !several, let d = preview.domain(app) { Text(d).font(.callout).foregroundStyle(name.isEmpty ? Color.secondary : Color.accentColor).lineLimit(1) }
                Text("Port").foregroundStyle(.secondary)
                TextField("4000", text: Binding(get: { app.port.map(String.init) ?? "" }, set: { a.wrappedValue.port = UInt16($0) })).inputField().frame(width: 70).monospacedDigit()
                    .help("Its own port, so it never meets another project's")
            }
            if let trouble { note(trouble) }
        }.padding(.horizontal, 12).padding(.vertical, 9)
    }
    private func note(_ s: String) -> some View { Text(s).font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color)) }
    private func choose() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.prompt = "Choose"
        p.directoryURL = URL(fileURLWithPath: folder)
        if p.runModal() == .OK, let u = p.url { parent = u.standardizedFileURL.path }
    }

    // MARK: 4. Making it

    private var progress: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(steps) { s in
                    HStack(spacing: 10) {
                        Group {
                            switch s.state {
                            case .working: ProgressView().controlSize(.small)
                            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: Tone.good.color))
                            case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(Color(nsColor: Tone.critical.color))
                            case .skipped: Image(systemName: "minus.circle").foregroundStyle(.tertiary)
                            case .waiting: Image(systemName: "circle").foregroundStyle(.tertiary)
                            }
                        }.frame(width: 18)
                        Text(s.title).foregroundStyle(s.state == .waiting ? .secondary : .primary)
                    }
                }
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Color(nsColor: Tone.critical.color)).fixedSize(horizontal: false, vertical: true) }
            if done != nil {
                ProjectMap(apps: apps, addresses: plan).frame(maxWidth: .infinity, minHeight: 150).padding(14).modifier(ControlBox())
            } else if !output.isEmpty {
                ScrollView {
                    Text(output.suffix(60).joined(separator: "\n")).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
                .defaultScrollAnchor(.bottom).frame(maxHeight: .infinity).padding(8).well()
            }
        }
    }

    private func set(_ id: String, _ s: Step.State) { if let i = steps.firstIndex(where: { $0.id == id }) { withAnimation(Motion.content) { steps[i].state = s } } }
    private func isDone(_ id: String) -> Bool { steps.first { $0.id == id }?.state == .done }

    /// Makes the project, or goes on from the step that failed.
    private func create() {
        let plan = plan, server = servers.first { $0.id == database }, install = install, holder = holder
        let hosts = plan.apps.compactMap { a in plan.domain(a).map { (a, $0) } }
        if steps.isEmpty {
            steps = (install.map { [Step(id: "tools", title: "Install \($0.title)")] } ?? [])
                + plan.apps.map { Step(id: "make-" + $0.name, title: custom ? "Run your command" : plan.several ? "Make \($0.name) with \($0.template.name)" : "Make it with \($0.template.name)") }
                + (server.map { [Step(id: "db", title: "Create database \(DBTools.suggestedName(project: name)) on \($0.type)")] } ?? [])
                + (hosts.isEmpty ? [] : [Step(id: "domain", title: "Add \(hosts.map(\.1).joined(separator: ", "))")])
                + [Step(id: "save", title: "Save it in Devtop")] + (start ? [Step(id: "start", title: "Start it")] : [])
        }
        running = true; problem = nil; page = 3
        Task {
            defer { running = false }
            if Demo.on {
                for s in steps { set(s.id, .working); try? await Task.sleep(for: .milliseconds(400)); set(s.id, .done) }
                done = plan.root; return
            }
            // What the frameworks need first, with the command shown above its output.
            if let install, !isDone("tools") {
                set("tools", .working)
                output.append("$ " + install.command)
                let ok = await runStreaming("export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ENV_HINTS=1 PATH=\"$PATH:\(Brew.prefix)/bin\"; " + install.command)
                let now = await Starters.checkTools()
                tools = now
                guard ok, plan.apps.allSatisfy({ Starters.missing($0.template, now).isEmpty }) else {
                    set("tools", .failed)
                    problem = ok ? "\(install.title) was installed, but a new terminal doesn't find it yet." : "\(install.title) couldn't be installed. What it said is below."
                    return
                }
                set("tools", .done)
            }
            if !made {
                do { try await Task.detached { try plan.prepare() }.value; made = true } catch { problem = "The folder couldn't be made: \(error.localizedDescription)"; return }
            }
            // Each app from its framework's generator, in a login shell so nvm, Herd and Homebrew are on the PATH.
            for a in plan.apps where !isDone("make-" + a.name) {
                set("make-" + a.name, .working)
                clear(plan.root(a)) // half of an earlier try
                let ok = await runStreaming(plan.command(a))
                guard ok, FileManager.default.fileExists(atPath: plan.root(a)) else {
                    set("make-" + a.name, .failed)
                    problem = ok && custom ? "The command finished but didn't make the folder \(name). Put {name} where the folder name goes." : "The \(a.template.name) generator didn't finish. What it said is below."
                    return
                }
                await Task.detached { plan.finish(a) }.value
                set("make-" + a.name, .done)
            }
            // Its database, and the settings that reach it.
            if let s = server, !isDone("db") {
                set("db", .working)
                let db = DBTools.suggestedName(project: name), dir = plan.root(holder), laravel = holder.template.laravel
                let err = await Task.detached { () -> String? in
                    if !s.running, !StackStore.answers(s.port) { // stopped: started first, then a moment to accept connections
                        if let e = DBControl.start(s) { return "\(s.type) didn't start: \(e)" }
                        for _ in 0..<40 where !StackStore.answers(s.port) { usleep(250_000) }
                    }
                    return DBTools.create(s, db)
                }.value
                if let err, !err.lowercased().contains("exists") { set("db", .failed); output.append(err) }
                else {
                    try? DBTools.applyEnv(root: plan.root, lines: DBTools.envLines(s, database: db, style: laravel ? .laravel : .url), folder: dir)
                    if laravel { _ = await runStreaming("cd \(Shell.quote(dir)) && php artisan migrate --force") }
                    set("db", .done)
                }
            }
            // The addresses, through Devtop's local domains.
            if !hosts.isEmpty {
                set("domain", .working)
                var failed = false
                for (a, host) in hosts {
                    guard let port = a.port else { continue }
                    let part = plan.several ? a.name : "web"
                    let err: String? = await withCheckedContinuation { c in model.localDomains.link(project: plan.root, part: part, port: port, domains: [host], https: true) { c.resume(returning: $0) } }
                    if let err { failed = true; output.append(err) }
                }
                set("domain", failed ? .failed : .done)
            }
            // Its parts, and the file a teammate's Devtop reads.
            set("save", .working)
            try? plan.writeConfig()
            await Task.detached { plan.startRepository() }.value
            let stack = Stack(root: plan.root, parts: plan.parts)
            stacks.save(stack)
            set("save", .done)
            if start {
                set("start", .working)
                LaunchStore.shared.start(stack, model: model)
                set("start", .done)
            }
            done = plan.root
        }
    }

    /// Runs a command in a login shell, keeping its output for the sheet. True when it succeeded.
    private func runStreaming(_ cmd: String) async -> Bool {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = Shell.userArgs(cmd)
        p.standardOutput = out; p.standardError = out; p.standardInput = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment
        env["CI"] = "1"; env["NO_COLOR"] = "1"; env["npm_config_yes"] = "true" // no prompts, no colour codes
        p.environment = env
        out.fileHandleForReading.readabilityHandler = { h in
            let text = LogErrors.strip(String(decoding: h.availableData, as: UTF8.self))
            let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !lines.isEmpty else { return }
            Task { @MainActor in output.append(contentsOf: lines); if output.count > 400 { output.removeFirst(output.count - 400) } }
        }
        guard (try? p.run()) != nil else { return false }
        await withCheckedContinuation { c in p.terminationHandler = { _ in c.resume() } }
        out.fileHandleForReading.readabilityHandler = nil
        return p.terminationStatus == 0
    }
}

/// Anything to pick: outlined, with the accent when it is the one.
struct ChoiceTile<Content: View>: View {
    let on: Bool
    var help = ""
    let action: () -> Void
    @ViewBuilder var content: Content
    var body: some View {
        content.contentShape(Rectangle())
            .background(on ? Color.accentColor.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? Color.accentColor : Color(nsColor: Theme.controlBorder), lineWidth: on ? 2 : 1))
            .onTapGesture(perform: action).help(help)
            .accessibilityElement(children: .contain).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction(.default, action)
    }
}

/// A starter's logo, or its symbol when the framework has none.
struct StarterLogo: View {
    let template: ProjectTemplate
    var side: CGFloat = 24
    var body: some View {
        if let l = template.logo, let i = Icons.logoTile(l, side: side) { Image(nsImage: i).resizable().interpolation(.high).frame(width: side, height: side) }
        else { FeatureIcon(symbol: template.icon, side: side) }
    }
}

/// A project as a picture: its apps, with a line from each to the API they share.
struct ProjectMap: View {
    let apps: [ProjectPlan.App]
    /// With its addresses under the names, once it is made.
    var addresses: ProjectPlan? = nil
    /// What each app is for instead of what it's built with, before that has been chosen.
    var roles = false
    var body: some View {
        let api = apps.count > 1 ? apps.first { $0.template.kind == .api } : nil
        let others = apps.filter { $0.id != api?.id }
        HStack(spacing: 0) {
            VStack(spacing: 10) { ForEach(others) { node($0) } }.fixedSize()
            if let api {
                Lines(count: others.count).stroke(Color.accentColor.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, lineCap: .round)).frame(width: 44)
                node(api)
            }
        }.fixedSize(horizontal: true, vertical: true).accessibilityHidden(true)
    }
    private func node(_ a: ProjectPlan.App) -> some View {
        HStack(spacing: 8) {
            if roles { FeatureIcon(symbol: role(a).symbol, side: 24) } else { StarterLogo(template: a.template, side: 24) }
            VStack(alignment: .leading, spacing: 0) {
                Text(roles ? role(a).title : apps.count > 1 ? a.name : addresses?.name ?? a.template.name).font(.callout.weight(.semibold))
                if let p = addresses { Text(p.domain(a) ?? "localhost:\(String(a.port ?? 0))").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(.horizontal, 10).frame(minWidth: 96, maxWidth: .infinity, minHeight: addresses == nil ? 40 : 46, maxHeight: addresses == nil ? 40 : 46, alignment: .leading)
        .background(Color(nsColor: Theme.card), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(nsColor: Theme.controlBorder), lineWidth: 1))
    }
    private func role(_ a: ProjectPlan.App) -> (title: String, symbol: String) {
        if apps.count == 1 { return ("Your app", "macwindow") }
        if a.name == "admin" { return ("Admin", "person.badge.key") }
        return switch a.template.kind { case .web: ("Website", "globe"); case .api: ("API", "server.rack"); case .mobile: ("Phone app", "iphone") }
    }
    /// From the middle of each row on the left to the middle on the right.
    private struct Lines: SwiftUI.Shape {
        let count: Int
        func path(in r: CGRect) -> Path {
            var p = Path()
            for i in 0..<max(1, count) {
                let y = r.minY + r.height * (CGFloat(i) + 0.5) / CGFloat(max(1, count))
                p.move(to: CGPoint(x: r.minX, y: y))
                p.addCurve(to: CGPoint(x: r.maxX, y: r.midY), control1: CGPoint(x: r.midX, y: y), control2: CGPoint(x: r.midX, y: r.midY))
            }
            return p
        }
    }
}
