import Charts
import Engine
import SwiftUI

// MARK: Stacks

struct StackEditor: View {
    @State var stack: Stack
    let store: StackStore
    @ObservedObject var domains: LocalDomainsStore
    var running = false
    @Environment(\.dismiss) private var dismiss
    /// Per part: its domains as typed ("shop.test, *.shop.test"), HTTPS, and environment variables ("KEY=value" lines).
    @State private var names: [String: String] = [:]
    @State private var secure: [String: Bool] = [:]
    @State private var env: [String: String] = [:]
    /// Per part, as typed: its extra ports ("3002") and the parts it starts after ("logto").
    @State private var extraPorts: [String: String] = [:]
    @State private var after: [String: String] = [:]
    @State private var showEnv = false
    @State private var newEnvironment = ""
    @State private var kube = KubeDraft()
    @State private var addingKube = false
    @State private var error: String?

    struct KubeDraft { var name = "Kubernetes", context = "", namespace = "default", resource = "svc/", local: UInt16 = 9000, remote: UInt16 = 80, domain = "" }

    var body: some View {
        SheetFrame(title: "\(stack.name) stack", symbol: "play.rectangle.on.rectangle",
                   subtitle: "Each part runs in its folder through your login shell, so it has the same PATH as Terminal. Output goes to ~/Library/Logs/Devtop.") {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    parts
                    if Module.domains.isOn { domainSection }
                    envSection
                    Toggle("Start this stack when I log in", isOn: Binding(get: { stack.autoStart == true }, set: { stack.autoStart = $0 ? true : nil }))
                        .toggleStyle(.checkbox)
                        .help(domains.installed ? "devtopd starts it once after you log in." : "Needs local domains set up (Domains › Setup): devtopd starts the stack at login.")
                    environments
                    if let error { Text(error).font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 560)
        } footer: {
            if store.stacks.contains(where: { $0.root == stack.root }) { Button("Remove Stack", role: .destructive) { remove() }.destructiveAction() }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
            Button("Save") { save() }
                .keyboardShortcut(.defaultAction).primaryAction().disabled(Set(stack.parts.map(\.name)).count != stack.parts.count || domainProblem != nil)
        }
        .frame(width: 940)
        .onAppear(perform: load)
    }

    private var parts: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow { Text("Name"); Text("Folder"); Text("Command"); Text("Port"); Text("More ports"); Text("After"); Text("Health path"); Text("") }.font(.caption).foregroundStyle(.secondary)
                ForEach($stack.parts.indices, id: \.self) { i in
                    GridRow {
                        TextInput("web", text: $stack.parts[i].name).frame(width: 140)
                        TextInput("root", text: $stack.parts[i].folder).frame(width: 140)
                        TextInput("npm run dev", text: $stack.parts[i].command, monospaced: true).frame(minWidth: 200, maxWidth: .infinity)
                        TextField("none", value: $stack.parts[i].port, format: .number.grouping(.never)).inputField().frame(width: 80)
                        TextInput("none", text: Binding(get: { extraPorts[stack.parts[i].name] ?? "" }, set: { extraPorts[stack.parts[i].name] = $0 }), monospaced: true)
                            .frame(width: 90).help("Other ports the same command serves, such as an admin console beside the app, separated by commas. No other project is given them.")
                        TextInput("none", text: Binding(get: { after[stack.parts[i].name] ?? "" }, set: { after[stack.parts[i].name] = $0 }))
                            .frame(width: 90).help("Parts of this stack that must be ready first, separated by commas. When the stack starts, this part waits until they answer (up to a minute).")
                        // Nothing to ask without a port: a queue worker or a bot has no page.
                        TextInput(stack.parts[i].port == nil ? "no port" : "/", text: Binding(get: { stack.parts[i].health ?? "" }, set: { stack.parts[i].health = $0.isEmpty ? nil : $0 }), monospaced: true)
                            .frame(width: 90).disabled(stack.parts[i].port == nil).help("Asked once a minute while it runs; any answer below 500 counts as working. Left empty, \"/\" is asked when it starts and every 10 minutes, since each page costs a dev server memory. Its port is watched every 15 seconds either way.")
                        IconButton("minus.circle", "Remove part") { stack.parts.remove(at: i) }
                    }
                }
            }
            Button { stack.parts.append(StackPart(name: "part\(stack.parts.count + 1)", command: "")) } label: { Label("Add Part", systemImage: "plus") }.secondaryAction()
        }
    }

    // MARK: Domains

    private var domainProblem: String? {
        for p in stack.parts {
            let list = DomainName.list(names[p.name] ?? "")
            if !list.isEmpty, p.port == nil { return "Give \(p.name) a port so its domain knows where to go." }
            if let bad = list.first(where: { !DomainName.valid($0, wildcard: true) }) { return "\(bad) isn't a domain name. Use something like shop.test." }
            for d in list {
                let own = Set(domains.routes(for: stack.root, part: p.name, port: p.port).map(\.id))
                if let other = domains.routes.first(where: { $0.domain == d && !own.contains($0.id) }) {
                    return "\(d) already goes to \(domains.project(other) ?? other.target)."
                }
            }
        }
        return nil
    }

    private var domainSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Domains").font(.headline)
            if !domains.running {
                Notice(symbol: "link", tone: .info, title: "Local domains aren't set up",
                       text: "Set them up once in Domains, then give each part names such as \(DomainName.suggestion(stack.root)) with HTTPS.") { EmptyView() }
            } else if !stack.parts.contains(where: { $0.port != nil }) {
                Text("No part has a port, so there is nothing for a domain to open. Give a part a port above to add one.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                    // Only parts with a port can have an address.
                    ForEach(stack.parts.filter { $0.port != nil }) { p in
                        GridRow {
                            Text(p.name + (p.port.map { " :\($0)" } ?? "")).frame(width: 180, alignment: .leading).lineLimit(1).truncationMode(.middle).help(p.name)
                            TextInput(p.port == nil ? "needs a port" : DomainName.suggestion(stack.root), text: Binding(get: { names[p.name] ?? "" }, set: { names[p.name] = $0 }), monospaced: true)
                                .frame(minWidth: 200, maxWidth: .infinity).disabled(p.port == nil)
                            // A part without a port can't have a domain, so it gets no HTTPS box either.
                            if p.port == nil { Color.clear.frame(width: 1, height: 1) }
                            else { Toggle("HTTPS", isOn: Binding(get: { secure[p.name] ?? true }, set: { secure[p.name] = $0 })).toggleStyle(.checkbox) }
                        }
                    }
                }
                Text("Separate names with commas. A wildcard such as *.shop.test sends every tenant.shop.test to the same port. Each name opens without a port, over HTTPS.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let p = domainProblem { Text(p).font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color)) }
            }
        }
    }

    // MARK: Environment variables

    private var envSection: some View {
        DisclosureGroup("Environment variables", isExpanded: $showEnv) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(stack.parts) { p in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(p.name).font(.caption).foregroundStyle(.secondary)
                        TextField("APP_ENV=local", text: Binding(get: { env[p.name] ?? "" }, set: { env[p.name] = $0 }), axis: .vertical)
                            .font(.body.monospaced()).lineLimit(1...6).inputField()
                    }
                }
                Text("One KEY=value per line, set for that part only. They're saved in Devtop's own folder, readable only by you.").font(.caption).foregroundStyle(.secondary)
            }.padding(.top, 6)
        }
    }

    // MARK: Environments

    private var environments: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Environments").font(.headline)
            Text("Other ways to run this project, such as a staging setup or a Kubernetes service. Using one swaps in its parts while the stack is stopped.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(stack.environments ?? []) { e in
                HStack(spacing: 8) {
                    Chip("", e.kind == .kubernetes ? "Kubernetes" : "Local", e.kind == .kubernetes ? .info : .neutral)
                    Text(e.name).fontWeight(.medium)
                    Text(e.kind == .kubernetes ? "\(e.namespace.map { $0 + "/" } ?? "")\(e.resource ?? "") → :\(e.parts.first?.port.map(String.init) ?? "?")" : e.parts.map(\.command).joined(separator: " · "))
                        .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if stack.environment == e.name { StatusTag("In use", .good) }
                    else { Button("Use") { use(e) }.secondaryAction().smallControls().disabled(running).help(running ? "Stop the stack first" : "Use \(e.name)") }
                    IconButton("trash", "Remove \(e.name)") { stack.environments?.removeAll { $0.name == e.name }; if stack.environment == e.name { stack.environment = nil } }
                }
            }
            HStack {
                TextInput("Name, such as Staging", text: $newEnvironment).frame(width: 200)
                Button("Save Current Setup") { saveCurrent(as: newEnvironment) }.secondaryAction().disabled(newEnvironment.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Add Kubernetes…") { addingKube.toggle() }.secondaryAction()
            }
            if addingKube {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                    GridRow { Text("Name"); TextInput("Kubernetes", text: $kube.name).frame(width: 200) }
                    GridRow { Text("Context"); TextInput("current context", text: $kube.context, monospaced: true).frame(width: 200) }
                    GridRow { Text("Namespace"); TextInput("default", text: $kube.namespace, monospaced: true).frame(width: 200) }
                    GridRow { Text("Resource"); TextInput("svc/api", text: $kube.resource, monospaced: true).frame(width: 200) }
                    GridRow { Text("Ports"); HStack { TextField("", value: $kube.local, format: .number.grouping(.never)).inputField().frame(width: 80); Text("on this Mac →"); TextField("", value: $kube.remote, format: .number.grouping(.never)).inputField().frame(width: 80); Text("in the cluster") } }
                    GridRow { Text("Domain"); TextInput("optional, such as staging.shop.test", text: $kube.domain, monospaced: true).frame(width: 260) }
                }.font(.callout)
                HStack {
                    Text("Runs kubectl port-forward, so kubectl must be installed and signed in.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Add") {
                        let e = StackEnvironment.kubernetes(name: kube.name, context: kube.context, namespace: kube.namespace, resource: kube.resource,
                                                            localPort: kube.local, remotePort: kube.remote, domain: kube.domain.isEmpty ? nil : kube.domain, https: true)
                        stack.environments = (stack.environments ?? []).filter { $0.name != e.name } + [e]
                        addingKube = false; kube = KubeDraft()
                    }.primaryAction().smallControls().disabled(kube.resource.count < 5 || kube.name.isEmpty || (!kube.domain.isEmpty && !DomainName.valid(kube.domain)))
                }
            }
        }
    }

    private func saveCurrent(as name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        syncEnv()
        let main = stack.parts.first { $0.port != nil }
        let e = StackEnvironment(name: n, parts: stack.parts, domain: main.flatMap { DomainName.list(names[$0.name] ?? "").first }, https: main.map { secure[$0.name] ?? true })
        stack.environments = (stack.environments ?? []).filter { $0.name != n } + [e]
        stack.environment = n
        newEnvironment = ""
    }

    /// Swaps in an environment's parts. The current setup is kept as an environment first, so nothing is lost.
    private func use(_ e: StackEnvironment) {
        syncEnv()
        if stack.environment == nil, !(stack.environments ?? []).contains(where: { $0.parts == stack.parts }) { saveCurrent(as: "Default") }
        let oldMain = stack.parts.first { $0.port != nil }?.name
        stack.parts = e.parts
        stack.environment = e.name
        for p in e.parts { env[p.name] = Self.envText(p.env) }
        if let d = e.domain, let main = e.parts.first(where: { $0.port != nil }) {
            if let oldMain, oldMain != main.name { names[oldMain] = nil }
            names[main.name] = d; secure[main.name] = e.https ?? true
        }
    }

    // MARK: Loading and saving

    static func envText(_ e: [String: String]?) -> String { (e ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n") }
    static func parseEnv(_ t: String) -> [String: String]? {
        var out: [String: String] = [:]
        for line in t.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard !l.isEmpty, !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
            let k = l[..<eq].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "export ", with: "")
            var v = l[l.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if v.count >= 2, let f = v.first, f == v.last, f == "\"" || f == "'" { v = String(v.dropFirst().dropLast()) }
            if !k.isEmpty { out[k] = v }
        }
        return out.isEmpty ? nil : out
    }

    private func load() {
        for p in stack.parts {
            let rs = domains.routes(for: stack.root, part: p.name, port: p.port)
            names[p.name] = rs.map(\.domain).joined(separator: ", ")
            secure[p.name] = rs.first.map(\.secure) ?? true
            env[p.name] = Self.envText(p.env)
            extraPorts[p.name] = (p.extraPorts ?? []).map(String.init).joined(separator: ", ")
            after[p.name] = (p.after ?? []).joined(separator: ", ")
        }
        showEnv = stack.parts.contains { $0.env != nil }
    }
    private func syncEnv() { for i in stack.parts.indices { stack.parts[i].env = Self.parseEnv(env[stack.parts[i].name] ?? "") } }

    private func save() {
        stack.parts.removeAll { $0.command.trimmingCharacters(in: .whitespaces).isEmpty }
        syncEnv()
        for i in stack.parts.indices {
            let n = stack.parts[i].name
            let words = { (t: String) in t.split { $0 == "," || $0 == " " }.map(String.init) }
            let ports = words(extraPorts[n] ?? "")
            if let bad = ports.first(where: { UInt16($0) == nil || UInt16($0)! < 1 }) { error = "\(bad) isn't a port (\(n), More ports)."; return }
            stack.parts[i].extraPorts = ports.isEmpty ? nil : ports.compactMap { UInt16($0) }
            let names = words(after[n] ?? "")
            stack.parts[i].after = names.isEmpty ? nil : names
        }
        if let why = StartOrder.problem(stack, among: store.stacks) { error = why; return }
        // A locked port is written down somewhere else: it is unlocked on Servers first, then moved.
        if let was = store.stacks.first(where: { $0.root == stack.root }) {
            let locked = PortBookFile.load().reserved.filter(\.isLocked).map(\.port)
            for p in was.parts {
                guard let now = stack.parts.first(where: { $0.name == p.name }), let n = p.port, locked.contains(n), !now.ports.contains(n) else { continue }
                error = "Port \(n) is locked for \(p.name). Unlock it on Servers, under Port registry, then change it here."; return
            }
        }
        store.save(stack)
        if Module.domains.isOn, domains.running { linkDomains() }
        dismiss()
    }
    private func linkDomains() {
        let keep = Set(stack.parts.map(\.name))
        // Only domains that belonged to a part now removed; ones added without a part stay unless a part takes them on.
        for r in domains.routes(for: stack.root) where r.part != nil && !keep.contains(r.part!) { domains.remove(r) }
        for p in stack.parts {
            let list = DomainName.list(names[p.name] ?? "")
            guard let port = p.port else { continue }
            if list.isEmpty && domains.routes(for: stack.root, part: p.name, port: port).isEmpty { continue }
            domains.link(project: stack.root, part: p.name, port: port, domains: list, https: secure[p.name] ?? true)
        }
    }
    private func remove() {
        store.remove(stack)
        if domains.running { for r in domains.routes(for: stack.root) { domains.remove(r) } }
        dismiss()
    }
}

// MARK: Projects

/// The projects at a glance, like the other screens' strips: what runs, what it uses, and the git work not yet saved.
struct ProjectSummary: View {
    let running: [ProjectUsage], ready: Int, servers: [Server], git: [String: GitInfo]
    var body: some View {
        let roots = Set(running.map(\.root))
        let busiest = running.max { $0.cpu < $1.cpu }, largest = running.max { $0.memory < $1.memory }
        let ports = servers.filter { $0.proc.projectRoot.map(roots.contains) ?? false }
        let infos = running.compactMap { git[$0.root] }
        let changed = infos.reduce(0) { $0 + $1.changed + $1.untracked }, dirty = infos.filter(\.dirty).count
        let ahead = infos.reduce(0) { $0 + $1.ahead }
        FigureStrip {
            SummaryFigure(icon: "folder", title: "Running", value: "\(running.count)", ready > 0 ? "\(ready) stopped" : "projects", Theme.disk)
            SummaryFigure(icon: "cpu", title: "CPU", value: Format.cpu(running.reduce(0) { $0 + $1.cpu }), busiest.map { "most: \($0.name)" } ?? "none", Theme.cpu)
            SummaryFigure(icon: "memorychip", title: "Memory", value: Format.memory(running.reduce(0) { $0 + $1.memory }), largest.map { "most: \($0.name)" } ?? "none", Theme.memory)
            if !Module.git.isOn { SummaryFigure(icon: "network", title: "Ports", value: "\(Set(ports.map(\.port)).count)", "listening", Theme.network) }
            if Module.git.isOn {
                SummaryFigure(icon: "pencil.line", title: "Uncommitted", value: "\(changed)", dirty == 0 ? "all saved" : "files in \(dirty) \(dirty == 1 ? "project" : "projects")" + (ahead > 0 ? " · \(ahead) not pushed" : ""), Theme.cpu2)
            }
        }
    }
}

/// Every project in one place: what is running now, the stacks ready to start, and stacks suggested from your
/// projects folder. One kind of card for all three, so a project looks the same whether it is running or not.
struct ProjectsScreen: View {
    let model: Model
    @ObservedObject var store: DigestStore
    @ObservedObject var git: GitStore
    @ObservedObject var stacks: StackStore
    @ObservedObject var live: Live // stack parts show whether each one is running
    @ObservedObject var board: BoardStore
    @State private var editing: Stack?
    @State private var naming: CategoryEdit?
    @State private var creating = false
    @State private var groupEditing: StackGroup?
    @State private var allIdeas = false
    @State private var opened: String? // the project whose page is showing
    /// Opened by a link, such as from Git: shown even when it is neither running nor saved.
    @State private var linked: String?
    @AppStorage("pinnedProjects") private var pinnedText = ""
    var body: some View {
        let d = store.digest, q = model.query.lowercased(), procs = live.snapshot?.procs ?? []
        let pinned = Set(pinnedText.split(separator: "\n").map(String.init))
        let match: (String) -> Bool = { root in q.isEmpty || root.lowercased().contains(q) }
        let useStacks = Module.stacks.isOn
        let saved = useStacks ? stacks.stacks : [], suggested = useStacks ? stacks.suggestions : []
        let up = store.running
        let runningRoots = Set(up.map(\.root))
        // Pinned projects come first in each group.
        let running = up.filter { match($0.root) }.enumerated().sorted { (pinned.contains($0.element.root) ? 0 : 1, $0.offset) < (pinned.contains($1.element.root) ? 0 : 1, $1.offset) }.map(\.element)
        let ready = saved.filter { !runningRoots.contains($0.root) && match($0.root) }.sorted { (pinned.contains($0.root) ? 0 : 1, $0.name.lowercased()) < (pinned.contains($1.root) ? 0 : 1, $1.name.lowercased()) }
        let ideas = suggested.filter { !runningRoots.contains($0.root) && match($0.root) }
        Group {
            if let root = opened ?? model.pageRequest, d.projects.contains(where: { $0.root == root }) || saved.contains(where: { $0.root == root }) || linked == root || opened == nil {
                let stack = saved.first { $0.root == root }
                ProjectPage(root: root, usage: d.projects.first { $0.root == root }, model: model, git: git.info[root], stacks: stacks,
                            stack: stack ?? suggested.first { $0.root == root }, suggested: stack == nil, procs: procs,
                            servers: d.servers.filter { $0.proc.projectRoot == root }, agents: d.agents.filter { $0.projectRoot == root },
                            insights: d.insights, cores: max(1, live.stats.cores.count), ram: live.stats.memoryTotal,
                            edit: { editing = $0 }, back: { withAnimation(Motion.content) { opened = nil } })
            } else if d.projects.isEmpty && saved.isEmpty && suggested.isEmpty {
                Empty(title: "No projects yet", icon: "folder", text: "A project appears here while something runs from its folder, and projects with a dev script, a Laravel app, a Procfile or a compose file are suggested as stacks you can start with one click.")
            } else if running.isEmpty && ready.isEmpty && ideas.isEmpty {
                Empty(title: "No matches", icon: "folder", text: "No project matches this search.")
            } else {
                Screen {
                    ResumeBanner(model: model, stacks: model.stacks, live: model.live)
                    ProjectSummary(running: running, ready: ready.count, servers: d.servers, git: git.info)
                    if useStacks { GroupsBar(model: model, groups: model.groups, stacks: stacks, live: model.live) }
                    // "Add Project…" sits on the first group's heading, like "All servers" on Overview, instead of a row of its own.
                    let add: String? = useStacks ? "New Project…" : nil
                    if !running.isEmpty || !ready.isEmpty {
                        // One grid, running first: two short groups each on a row of their own left most of the width empty.
                        // Each card's status pill says which is which.
                        // The developer's categories come first, each a heading of its own; one grid when there are none.
                        let roots = running.map(\.root) + ready.map(\.root), known = Set(up.map(\.root) + saved.map(\.root))
                        let shelves = board.board.shelves(roots).filter { !$0.all.isEmpty || ($0.category != nil && q.isEmpty) }
                        ForEach(shelves, id: \.category?.id) { shelf in
                            ProjectShelf(shelf: shelf, alone: board.board.categories.isEmpty, searching: !q.isEmpty, widest: shelves.map { q.isEmpty ? $0.roots.count : $0.all.count }.max() ?? 1, store: board, known: known, edit: { naming = $0 }) {
                                if shelf.category?.id == shelves.first?.category?.id {
                                    Button("New Category…") { naming = CategoryEdit() }.secondaryAction().help("A heading of your own to keep some projects together")
                                    if let add { Button(add) { creating = true }.secondaryAction() }
                                }
                            } tile: { root in
                                let stack = saved.first { $0.root == root }
                                tile(root: root, usage: running.first { $0.root == root }, stack: stack ?? suggested.first { $0.root == root }, suggested: stack == nil, d: d, procs: procs)
                            }
                        }
                    }
                    if !ideas.isEmpty { Later {
                        // Suggestions are a compact list, not cards: many projects can have one, and each needs only
                        // a glance and one click.
                        SectionCard("Suggested stacks", detail: "\(ideas.count)", link: running.isEmpty && ready.isEmpty ? add : nil, go: { creating = true }) {
                            let shown = allIdeas || !q.isEmpty ? ideas : Array(ideas.prefix(6))
                            VStack(spacing: 0) {
                                ColumnHeader(columns: [ColumnSpec(title: "Project", width: 212), ColumnSpec(title: "Parts")], trailing: Metrics.rowActions)
                                ForEach(shown) { st in
                                    SuggestionRow(stack: st, store: stacks) { editing = $0 }
                                        .padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding - 4)
                                    if st.id != shown.last?.id || shown.count < ideas.count { RowDivider() }
                                }
                                if shown.count < ideas.count { ShowAllButton(count: ideas.count) { allIdeas = true } }
                            }
                        }
                    } }
                }
            }
        }
        .onAppear { if useStacks { stacks.suggest(scope: model.registry?.scope ?? NSHomeDirectory() + "/dev", registry: model.registry, taken: model.takenPorts, running: Dictionary((model.live.snapshot?.procs ?? []).compactMap { p in p.projectRoot.map { ($0, p.listeners.map(\.port).filter { $0 < 49152 }) } }, uniquingKeysWith: { Array(Set($0 + $1)) })) } }
        .onReceive(model.$pageRequest) { r in if let r { opened = r; linked = r; model.pageRequest = nil } }
        .sheet(isPresented: $creating) {
            NewProjectSheet(model: model, stacks: stacks, opened: { r in withAnimation(Motion.content) { opened = r } }, existing: addFolder)
        }
        .onAppear { if UserDefaults.standard.bool(forKey: "demoNewProject") { creating = true } }
        .onReceive(model.$newProjectRequest) { n in if n { creating = true; DispatchQueue.main.async { model.newProjectRequest = false } } }
        .onReceive(model.$groupRequest) { g in if let g { groupEditing = g; model.groupRequest = nil } }
        .onReceive(model.$stackRequest) { s in if let s { editing = s; model.stackRequest = nil } }
        .onReceive(model.$categoryRequest) { c in if let c { naming = c; model.categoryRequest = nil } }
        .sheet(item: $naming) { c in CategorySheet(edit: c, store: board, projects: Array(Set(store.running.map(\.root) + stacks.stacks.map(\.root))), stacks: stacks.stacks) }
        .onAppear { if let n = UserDefaults.standard.string(forKey: "demoCategory") { naming = n == "new" ? CategoryEdit() : board.board.categories.first.map { CategoryEdit(id: $0.id, name: $0.name) } } }
        .sheet(item: $groupEditing) { g in GroupSheet(model: model, groups: model.groups, stacks: stacks, group: g) }
        .sheet(item: $editing) { s in StackEditor(stack: s, store: stacks, domains: model.localDomains, running: s.parts.contains { p in if case .stopped = stacks.state(p, s.root, procs: model.live.snapshot?.procs ?? []) { false } else { true } }) }
        .onReceive(NotificationCenter.default.publisher(for: Tour.open)) { n in if n.object as? String == "stack" { editing = stacks.stacks.first } else if n.object as? String == "close" { editing = nil; creating = false } }
    }
    private func grid<C: View>(_ n: Int, @ViewBuilder _ c: () -> C) -> some View { FillGrid(count: n, minimum: 320) { c() } }
    /// Any folder becomes a stack: from its .devtop.yaml, or suggested from its files, then opened for editing.
    private func addFolder() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "Add Project"
        p.message = "Choose a project folder. Devtop suggests how to run it; check the command and port before saving."
        guard p.runModal() == .OK, let root = p.url?.standardizedFileURL.path else { return }
        if let s = stacks.stacks.first(where: { $0.root == root }) { editing = s; return }
        let parts = StackSuggest.parts(root: root, registry: model.registry, taken: model.takenPorts)
        editing = Stack(root: root, parts: parts.isEmpty ? [StackPart(name: "web", command: "")] : parts)
    }
    private func tile(root: String, usage: ProjectUsage?, stack: Stack?, suggested: Bool, d: Digest, procs: [Proc]) -> some View {
        ProjectTile(root: root, usage: usage, model: model, git: git.info[root], stacks: stacks, stack: stack, suggested: suggested, procs: procs,
                    servers: d.servers.filter { $0.proc.projectRoot == root }, agents: d.agents.filter { $0.projectRoot == root },
                    open: { withAnimation(Motion.content) { opened = root } }) { editing = $0 }
    }
    private func card(root: String, usage: ProjectUsage?, stack: Stack?, suggested: Bool, d: Digest, procs: [Proc]) -> some View {
        ProjectCard(root: root, usage: usage, model: model, git: git.info[root], stacks: stacks, stack: stack, suggested: suggested, procs: procs,
                    servers: d.servers.filter { $0.proc.projectRoot == root }, agents: d.agents.filter { $0.projectRoot == root },
                    insights: d.insights, cores: max(1, live.stats.cores.count), ram: live.stats.memoryTotal, open: { withAnimation(Motion.content) { opened = root } }) { editing = $0 }
    }
}

/// A suggested stack in one line: the project, what it is, what it would run, and the one click to keep it.
struct SuggestionRow: View {
    let stack: Stack
    let store: StackStore
    let edit: (Stack) -> Void
    var body: some View {
        let all = Frameworks.of(stack), f = all.first
        HStack(spacing: 10) {
            Group {
                if let logo = f?.logo.flatMap({ Icons.logoTile($0, side: 22) }) { Image(nsImage: logo).resizable().interpolation(.high) }
                else { Image(systemName: "folder.fill").foregroundStyle(.secondary) }
            }.frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(stack.name).fontWeight(.medium).lineLimit(1)
                Text(all.isEmpty ? (stack.root as NSString).abbreviatingWithTildeInPath : all.prefix(2).map(\.name).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.frame(width: 180, alignment: .leading)
            Text(stack.parts.map { p in [p.name, p.port.map { ":\($0)" }].compactMap { $0 }.joined(separator: " ") }.joined(separator: " · "))
                .font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                .help(stack.parts.map(\.command).joined(separator: "\n"))
            Spacer(minLength: 8)
            SquareIconButton("plus", "Use this stack: save it, then start the project in one click") { store.save(stack) }
            MoreMenu {
                Button("Edit Before Using…") { edit(stack) }
                if let e = Integrations.editor { Button("Open in \(e.name)") { Integrations.open(stack.root, in: e) } }
                if let t = Integrations.terminal { Button("Open in \(t.name)") { Integrations.open(stack.root, in: t) } }
                Button("Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: stack.root)) }
            }
        }
        .smallControls() // the same button size as the cards' actions
        .help(stack.root)
    }
}

struct ProjectCard: View {
    let root: String
    let usage: ProjectUsage? // nil when nothing runs from it
    let model: Model
    let git: GitInfo?
    @ObservedObject var stacks: StackStore
    let stack: Stack?
    let suggested: Bool // the stack is only a suggestion, not saved yet
    let procs: [Proc]
    let servers: [Server]
    let agents: [AgentSession]
    var insights: [Insight] = []
    var cores = 1
    var ram: UInt64 = 0
    var open: (() -> Void)? = nil // opens the project's own page
    var onPage = false            // on the project's page, whose header already has the name, branch and actions
    let edit: (Stack) -> Void
    @AppStorage("pinnedProjects") private var pinnedText = ""
    @State private var day: [HistoryPoint] = []
    @State private var week: [HistoryPoint] = []
    @State private var width: CGFloat = 0
    @State private var shareRequest: String? // the part whose ⋯ asked to share it
    @State private var previewing = false
    @State private var addingService = false
    private var name: String { (root as NSString).lastPathComponent }

    /// What the project is ("Next.js · Laravel"): its own files first, then what its servers run. Other processes
    /// (a helper script, say) count only when nothing else says, and a runtime is named only without a framework.
    private var frameworks: [Framework] { Self.frameworks(root: root, servers: servers, usage: usage, stack: stack) }
    static func frameworks(root: String, servers: [Server], usage: ProjectUsage?, stack: Stack? = nil) -> [Framework] {
        var seen = Set<String>(), out: [Framework] = []
        let found = (stack.map { Frameworks.of($0) } ?? [Frameworks.project(root)]) + servers.map { Frameworks.of($0.proc) }
        for f in found.compactMap({ $0 }) where seen.insert(f.name).inserted { out.append(f) }
        if out.isEmpty, let f = usage?.procs.lazy.compactMap({ Frameworks.of($0) }).first { out.append(f) }
        // A framework first, then the project's language, and a helper it runs (a tunnel, a proxy) only as a last resort:
        // a Swift project sharing itself through ngrok is still a Swift project.
        let own = out.filter { !Frameworks.helpers.contains($0.name) }
        let specific = own.filter { !Frameworks.runtimes.contains($0.name) }
        return !specific.isEmpty ? specific : !own.isEmpty ? own : out
    }
    var body: some View {
        let fw = frameworks
        let states = stack.map { s in s.parts.map { stacks.state($0, s.root, procs: procs) } } ?? []
        let up = states.filter { if case .ours = $0 { true } else if case .elsewhere = $0 { true } else { false } }.count
        Group {
            if let usage { panel(usage, fw, states, up) } else { compact(fw, states, up) }
        }
        .help(root)
        .sheet(isPresented: $previewing) { BranchPreviewSheet(model: model, stacks: stacks, root: root, stack: stack) }
        .sheet(isPresented: $addingService) { AddServiceSheet(model: model, root: root) }
        .task(id: usage == nil ? "" : root) {
            // The last day and week of this project, refreshed each minute while the card is on screen.
            guard usage != nil, let h = model.history else { return }
            let r = root
            while !Task.isCancelled {
                let (d, w) = await Task.detached {
                    (h.points(r, since: Date().addingTimeInterval(-86400), buckets: 144), h.points(r, since: Date().addingTimeInterval(-7 * 86400), buckets: 168))
                }.value
                day = d; week = w
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    // MARK: Running: the full-width panel

    @ViewBuilder private func panel(_ u: ProjectUsage, _ fw: [Framework], _ states: [StackStore.State], _ up: Int) -> some View {
        if onPage { page(u, states) } else { cardPanel(u, fw, states, up) }
    }

    /// On the project's page: its stack first (what you act on), then its load with the last day.
    private func page(_ u: ProjectUsage, _ states: [StackStore.State]) -> some View {
        let oldest = u.procs.map(\.key).min { $0.start < $1.start }
        let share = ram > 0 ? Double(u.memory) / Double(ram) : 0
        let notes = ProjectAnalysis.notes(procs: u.procs, day: day, week: week, insights: insights, git: git)
        return VStack(alignment: .leading, spacing: Metrics.section) {
            if let e = stacks.errors(root) { ErrorStrip(found: e, open: { model.showProjectLogs(root); stacks.clearErrors(root) }, clear: { stacks.clearErrors(root) }) }
            VStack(spacing: 0) { stackCard(states); PartsCard(root: root, servers: servers, model: model) }
            SectionCard("Usage", detail: nil) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 0) {
                        SummaryFigure(icon: "cpu", title: "CPU", value: Format.cpu(u.cpu), "of one core", Theme.cpu)
                        SummaryFigure(icon: "memorychip", title: "Memory", value: Format.memory(u.memory), "\(Int((share * 100).rounded()))% of RAM", Theme.memory)
                        SummaryFigure(icon: "list.bullet", title: "Processes", value: "\(u.procs.count)", "\(Set(u.procs.flatMap(\.listeners).map(\.port)).count) listening", Theme.disk)
                        SummaryFigure(icon: "clock", title: "Running for", value: oldest.map(Format.uptime) ?? "–", "since it started", Theme.network)
                    }
                    charts
                    if !notes.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(notes.prefix(2)) { n in
                                Label { Text(n.text).lineLimit(1) } icon: { Image(systemName: n.icon).foregroundStyle(Color(nsColor: n.tone.color)) }.font(.callout)
                            }
                        }
                    }
                }
                .padding(Metrics.cardPadding)
            }
        }
    }

    /// The stack as a list: each part with its state, port and health, Start or Open and Stop, the rest under ⋯.
    @ViewBuilder private func stackCard(_ states: [StackStore.State]) -> some View {
        if let stack, !stack.parts.isEmpty {
            SectionCard("Stack", detail: suggested ? "suggested" : "\(stack.parts.count) \(stack.parts.count == 1 ? "part" : "parts")",
                        link: suggested ? nil : "Edit", go: { edit(stack) }) {
                VStack(spacing: 0) {
                    ForEach(Array(stack.parts.enumerated()), id: \.element.id) { i, part in
                        row(stack, part, states[i]).padding(.horizontal, Metrics.cardPadding).padding(.vertical, 12)
                        if i < stack.parts.count - 1 { RowDivider() }
                    }
                }
            }
        } else {
            SectionCard("Stack") {
                HStack {
                    Text("No stack yet: say how this project runs, and start it in one click.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Set Up a Stack…") { edit(stack ?? Stack(root: root, parts: [StackPart(name: "web", command: "")])) }.secondaryAction()
                }.padding(Metrics.cardPadding)
            }
        }
    }

    private func cardPanel(_ u: ProjectUsage, _ fw: [Framework], _ states: [StackStore.State], _ up: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if !onPage {
                HStack(alignment: .top, spacing: 12) {
                    header(fw, git: false)
                    Spacer(minLength: 8)
                    if let git { branch(git) }
                }
                running.frame(height: 20, alignment: .leading) // the same height with or without pills, so cards line up
            }
            if onPage {
                stats(u)
                charts
                details(u)
            } else {
                strip(u) // the card stays light; the page has the gauges, charts and processes
            }
            if let stack, !stack.parts.isEmpty {
                Divider()
                if suggested {
                    // Only a suggestion: one line to glance at; Use Stack keeps it.
                    Label { Text("Suggested stack: " + stack.parts.map { p in [p.name, p.port.map { ":\($0)" }].compactMap { $0 }.joined(separator: " ") }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1) } icon: { Image(systemName: "play.rectangle").foregroundStyle(.secondary) }
                        .help(stack.parts.map(\.command).joined(separator: "\n"))
                } else {
                    Text("Stack").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(stack.parts.enumerated()), id: \.element.id) { i, part in row(stack, part, states[i]) }
                    }
                }
            }
            if !onPage {
                Spacer(minLength: 0)
                actions(up)
            }
        }
        .card(fill: true)
    }

    /// Ports and coding agents, beside the name.
    private var running: some View {
        HStack(spacing: 6) {
            ForEach(servers.prefix(5)) { s in
                Button { s.url.map { _ = NSWorkspace.shared.open($0) } } label: { PortTag(port: s.port) }
                    .buttonStyle(.plain).help("Open \(Frameworks.of(s.proc)?.name ?? s.proc.label) on port \(String(s.port))")
            }
            ForEach(agents.prefix(3)) { a in StatusTag(a.working ? "\(a.tool) working" : a.tool, a.working ? .good : .neutral) }
            // A part that has stopped answering, or crashed, shows here too, so it's seen without scrolling to the stack.
            let stack = stacks.stacks.first { $0.root == root }
            if let stack {
                let bad = stack.parts.compactMap { p in model.health.health(root, p.name).flatMap { $0.confirmed ? (p.name, $0) : nil } }
                if let (name, h) = bad.first { StatusTag("\(name): \(h.label)", .critical).help("\(bad.count) part\(bad.count == 1 ? "" : "s") failing health checks") }
                if let c = stack.parts.first(where: { stacks.crashes[root + "|" + $0.name] != nil }) { StatusTag("\(c.name) crashed", .critical) }
            }
        }
    }

    /// The gauges and figures, like Overview's cards: share of the Mac's CPU and memory, then the counts.
    private func stats(_ u: ProjectUsage) -> some View {
        let share = ram > 0 ? Double(u.memory) / Double(ram) : 0
        let oldest = u.procs.map(\.key).min { $0.start < $1.start }
        let ports = Set(u.procs.flatMap(\.listeners).map(\.port)).count
        let read = u.procs.reduce(0) { $0 + ($1.diskRead ?? 0) }, write = u.procs.reduce(0) { $0 + ($1.diskWrite ?? 0) }
        return HStack(alignment: .center, spacing: 14) {
            GaugeBlock(value: min(1, u.cpu / Double(100 * cores)), text: Format.cpu(u.cpu), caption: "CPU", from: Theme.cpu, to: Theme.cpu2, size: 80)
                .help("\(Format.cpu(u.cpu)) of one core; the ring is its share of all \(cores) cores")
            GaugeBlock(value: min(1, share), text: Format.memory(u.memory), caption: "\(Int((share * 100).rounded()))% of RAM", from: Theme.memory, to: Theme.memory2, size: 80)
            VStack(spacing: 6) {
                Stat(name: "Processes", value: "\(u.procs.count)")
                Stat(name: "Ports", value: "\(ports)")
                Stat(name: "Running for", value: oldest.map(Format.uptime) ?? "–")
                Stat(name: "Disk", value: "↓ \(Format.rate(read))  ↑ \(Format.rate(write))")
            }
        }
    }

    /// The last 24 hours of memory and CPU, with peak and average.
    private var charts: some View {
        // Side by side: half the height, and the two days line up for comparing.
        HStack(alignment: .top, spacing: 16) {
            chart("Memory", day.map(\.memory), Theme.memory) { Format.memory(UInt64($0)) }
            chart("CPU", day.map(\.cpu), Theme.cpu) { Format.cpu($0) }
        }
    }
    private func chart(_ title: String, _ v: [Double], _ c: NSColor, _ f: @escaping (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(title) · 24 hours").font(.caption.weight(.semibold)).foregroundStyle(Color(nsColor: c))
                Spacer()
                if v.count > 2 {
                    Text("peak \(f(v.max() ?? 0)) · avg \(f(v.reduce(0, +) / Double(v.count)))").font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Group {
                if v.count > 2 { Sparkline(values: v.map(Float.init), bottom: Float(v.min() ?? 0) * 0.8, color: Color(nsColor: c)) }
                else { Text("History builds up while Devtop runs: one point a minute.").font(.caption).foregroundStyle(.tertiary).frame(maxHeight: .infinity) }
            }.frame(height: 40)
        }
    }

    /// One line of figures and the most important note, for the card on Projects.
    private func strip(_ u: ProjectUsage) -> some View {
        let notes = ProjectAnalysis.notes(procs: u.procs, day: day, week: week, insights: insights, git: git)
        let oldest = u.procs.map(\.key).min { $0.start < $1.start }
        let share = ram > 0 ? Double(u.memory) / Double(ram) : 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                figure("cpu", Format.cpu(u.cpu), Theme.cpu, "CPU, as a share of one core")
                figure("memorychip", Format.memory(u.memory), share > 0.15 ? Tone.warning.color : Theme.memory, "Memory, \(Int((share * 100).rounded()))% of RAM")
                figure("list.bullet", "\(u.procs.count)", Theme.disk, "Processes")
                if let oldest { figure("clock", Format.uptime(oldest), .secondaryLabelColor, "Running for") }
            }
            if let n = notes.first {
                Label { Text(n.text).lineLimit(1).truncationMode(.tail) } icon: { Image(systemName: n.icon).foregroundStyle(Color(nsColor: n.tone.color)) }
                    .font(.caption).help(notes.prefix(4).map(\.text).joined(separator: "\n"))
            }
        }
    }
    private func figure(_ symbol: String, _ value: String, _ color: NSColor, _ help: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.caption).foregroundStyle(Color(nsColor: color))
            Text(value).font(.callout.weight(.semibold)).monospacedDigit()
        }.help(help)
    }

    /// What is using the most, and what is worth knowing about it.
    private func details(_ u: ProjectUsage) -> some View {
        let top = u.procs.sorted { ($0.memory ?? 0) > ($1.memory ?? 0) }.prefix(3)
        let total = Double(max(1, u.memory))
        let notes = ProjectAnalysis.notes(procs: u.procs, day: day, week: week, insights: insights, git: git)
        // Side by side, like the charts above, so the card isn't a tall column with empty space on the right.
        return HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Heaviest processes").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(Array(top), id: \.key) { p in
                    Button { model.inspect(p.key) } label: {
                        HStack(spacing: 8) {
                            Text(p.label).font(.caption).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                            ShareBar(fraction: Double(p.memory ?? 0) / total)
                            Text(Format.memory(p.memory)).font(.caption).monospacedDigit().frame(width: 62, alignment: .trailing)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("\(p.command.isEmpty ? p.label : p.command)\nPID \(p.pid) · \(Format.cpu(p.cpu)) CPU")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text("Worth a look").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(notes.prefix(3)) { n in
                    Label { Text(n.text).font(.caption).lineLimit(2).fixedSize(horizontal: false, vertical: true) } icon: {
                        Image(systemName: n.icon).foregroundStyle(Color(nsColor: n.tone.color))
                    }
                }
                if notes.isEmpty { Label("Nothing unusual", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func actions(_ up: Int) -> some View {
        CardActions {
            FolderButtons(folder: root)
            more
        } trailing: {
            if usage != nil { Button("Processes") { model.show(.processes, query: "project:\(name.replacingOccurrences(of: " ", with: ""))") }.secondaryAction() }
            if let stack, !stack.parts.isEmpty {
                if suggested {
                    Button("Use Stack") { stacks.save(stack) }.secondaryAction()
                } else {
                    if up > 0 { Button("Stop All") { stacks.stop(stack, model: model) }.destructiveAction() }
                    if up < stack.parts.count { Button(up == 0 ? "Start" : "Start the Rest") { LaunchStore.shared.start(stack, model: model); refresh() }.startAction() }
                }
            }
            if let usage, stack == nil || suggested { IconButton("stop.circle", "Stop \(name)'s processes") { model.stopProject(usage) } }
        }
    }

    // MARK: Not running: a card in the grid

    @ViewBuilder private func compact(_ fw: [Framework], _ states: [StackStore.State], _ up: Int) -> some View {
        // On the page, only the stack: health, jobs, traffic and snapshots have their own tabs there.
        if onPage {
            VStack(alignment: .leading, spacing: 0) { stackCard(states); PartsCard(root: root, servers: servers, model: model) }
        } else { compactCard(fw, states, up) }
    }
    private func compactCard(_ fw: [Framework], _ states: [StackStore.State], _ up: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !onPage { header(fw) } else { Text("Stack").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
            if let stack, !stack.parts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(stack.parts.enumerated()), id: \.element.id) { i, part in row(stack, part, states[i]) }
                }
            }
            if !onPage {
                Spacer(minLength: 0)
                actions(up)
            }
        }
        .card(fill: true)
    }

    private func branch(_ git: GitInfo) -> some View {
        Label(git.summary, systemImage: "arrow.triangle.branch").font(.caption).lineLimit(1)
            .foregroundStyle(git.dirty ? Color(nsColor: Tone.warning.color) : .secondary)
            .help(git.dirty ? "Uncommitted changes on \(git.branch)" : "On \(git.branch), nothing to commit")
    }
    private func header(_ fw: [Framework], git showGit: Bool = true) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Group {
                if case let (main?, badge) = LogoStack.logos(fw, side: 32) { LogoStack(main: main, badge: badge, side: 32) }
                else { Image(systemName: "folder.fill").font(.system(size: 20)).foregroundStyle(.secondary).frame(width: 32) }
            }.frame(height: 32)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if let open {
                        Button(action: open) {
                            HStack(spacing: 4) { Text(name).fontWeight(.semibold).lineLimit(1); Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Open \(name)'s page")
                    } else { Text(name).fontWeight(.semibold).lineLimit(1) }
                    if isPinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary).help("Pinned to the top") }
                }
                Text(fw.isEmpty ? (root as NSString).abbreviatingWithTildeInPath : fw.prefix(3).map(\.name).joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            if showGit {
                Spacer(minLength: 8)
                if let git { branch(git) }
            }
        }
        .frame(height: 34, alignment: .top)
    }

    /// Everything else, kept out of the way.
    private var more: some View {
        MoreMenu(help: "More actions") {
            if Module.stacks.isOn {
                if let stack, !suggested {
                    Button("Edit Stack…") { edit(stack) }
                    Button("Project Logs") { model.showProjectLogs(root) }
                } else {
                    Button("Set Up a Stack…") { edit(stack ?? Stack(root: root, parts: [StackPart(name: "web", command: "")])) }
                }
                Divider()
            }
            if git != nil { Button("Preview a Branch…") { previewing = true } }
            Button("Add a Service…") { addingService = true }
            Button(isPinned ? "Unpin" : "Pin to Top") { togglePin() }
            ForEach(Integrations.gitClients) { c in Button("Open in \(c.name)") { Integrations.open(root, in: c) } }
            if let r = git?.remote {
                Button("Open Repository") { NSWorkspace.shared.open(r) }
                Button("Open Pull Requests") { NSWorkspace.shared.open(r.appendingPathComponent(r.host == "gitlab.com" ? "-/merge_requests" : "pulls")) }
            }
            if let h = Integrations.herdSite(root) { Button("Open \(h.host ?? "Site")") { NSWorkspace.shared.open(h) } }
            Divider()
            if let usage { Button("Copy Report") { Format.copy(Integrations.report(name, usage.procs, git: git)) } }
            Button("Copy Path") { Format.copy(root) }
        }
    }

    private func refresh() { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { model.tick(full: true) } }
    private var isPinned: Bool { pinnedText.split(separator: "\n").contains { $0 == root } }
    private func togglePin() {
        var l = pinnedText.split(separator: "\n").map(String.init)
        if let i = l.firstIndex(of: root) { l.remove(at: i) } else { l.append(root) }
        pinnedText = l.joined(separator: "\n")
    }

    /// One part of the stack: its state, port and command, with start, open, logs and stop.
    @ViewBuilder private func row(_ stack: Stack, _ part: StackPart, _ state: StackStore.State) -> some View {
        let (tone, note): (Tone, String) = switch state {
        case .stopped: (.neutral, "")
        case .ours(let s): (.good, "started here · PID \(s.pid)")
        case .elsewhere(let p): (.good, "running · \(p.label) \(p.pid)")
        case .blocked(let p): (.critical, "port taken by \(p.label)\(p.project.map { " in \($0)" } ?? "")")
        }
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Dot(tone: tone)
                Text(part.name).fontWeight(.medium)
                if let p = part.port { PortTag(port: p) }
                ForEach(part.ports.dropFirst(part.port == nil ? 0 : 1), id: \.self) { p in PortTag(port: p).help("Also served by \(part.name)") }
                if !part.folder.isEmpty { Text(part.folder + "/").font(.caption).foregroundStyle(.tertiary) }
                if let after = part.after, !after.isEmpty {
                    Text("after " + after.joined(separator: ", ")).font(.caption).foregroundStyle(.tertiary)
                        .help("Starts once \(after.joined(separator: " and ")) \(after.count == 1 ? "is" : "are") ready, when the project starts together.")
                }
                if case .ours(let s) = state, s.extras?.contains("xdebug") == true {
                    Chip("ladybug", "Xdebug", .info, help: "Started with Xdebug: every request and command stops at your editor's breakpoints (port 9003).")
                }
                if stacks.installingXdebug.contains(stack.root + "|" + part.name) {
                    HStack(spacing: 4) { Spinner(.mini); Text("Installing Xdebug…").font(.caption).foregroundStyle(.secondary) }
                }
                if case .blocked = state { Text(note).font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)).lineLimit(1) }
                Spacer()
                if !suggested, let h = model.health.health(stack.root, part.name) { HealthTag(health: h) }
                if !suggested {
                    switch state {
                    case .stopped: SquareIconButton("play.fill", "Start \(part.name)", tone: .good) { stacks.start(stack, parts: [part], procs: procs); refresh() }
                    case .ours, .elsewhere:
                        if let port = part.port {
                            // Its local domain when it has one (so cookies, CORS and the request log all work), else localhost.
                            let own = Module.domains.isOn ? model.localDomains.routes(for: stack.root, part: part.name, port: port).first { $0.enabled && !$0.domain.hasPrefix("*") } : nil
                            let url = own.map { model.localDomains.url($0) } ?? "http://localhost:\(String(port))"
                            SquareIconButton("safari", "Open \(url)") { URL(string: url).map { _ = NSWorkspace.shared.open($0) } }
                        }
                        SquareIconButton("stop.fill", "Stop \(part.name)", tone: .critical) { stacks.stop(stack, parts: [part], model: model) }
                    case .blocked(let p): SquareIconButton("info.circle", "Show what holds the port") { model.inspect(p.key) }
                    }
                    MoreMenu {
                        Button("Show Logs") { logs(stack, part, state) }
                        if part.port != nil, isUp(state) {
                            Button("Share on a Public Link…") { shareRequest = part.name }
                        }
                        if case .ours(let st) = state { Button("Show Details") { if let p = procs.first(where: { $0.pid == st.pid }) { model.inspect(p.key) } } }
                        if case .elsewhere(let p) = state { Button("Show Details") { model.inspect(p.key) } }
                        Button("Copy Command") { Format.copy(part.command) }
                        if PHPDev.runsPHP(part.command), !suggested {
                            Divider()
                            let on = PHPDev.xdebugParts.contains(PHPDev.key(stack.root, part.name))
                            let up = isUp(state)
                            Button(on ? (up ? "Restart Without Xdebug" : "Start Without Xdebug") : (up ? "Restart With Xdebug" : "Start With Xdebug")) {
                                stacks.setXdebug(!on, stack, part, model: model)
                            }
                        }
                        Divider()
                        Button("Edit Stack…") { edit(stack) }
                    }
                }
            }
            .smallControls()
            .help(note)
            .modifier(ShareFlow(port: part.port, what: "\(name) · \(part.name)", shares: model.shares,
                                request: Binding(get: { shareRequest == part.name }, set: { if !$0 { shareRequest = nil } })))
            Text(part.command).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            let names = Module.domains.isOn && !suggested ? model.localDomains.routes(for: stack.root, part: part.name, port: part.port).filter(\.enabled) : []
            if !names.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: names.contains(where: \.secure) ? "lock.fill" : "link").font(.caption).foregroundStyle(Color.accentColor)
                    ForEach(names.prefix(3)) { r in
                        Button(r.sampleHost) { URL(string: model.localDomains.url(r)).map { _ = NSWorkspace.shared.open($0) } }
                            .linkAction().font(.caption).lineLimit(1).help(model.localDomains.url(r))
                    }
                    if names.count > 3 { Text(verbatim: "+\(names.count - 3)").font(.caption).foregroundStyle(.secondary) }
                }
            }
            let k = stack.root + "|" + part.name
            if let port = part.port, !suggested { ShareLine(port: port, shares: model.shares) }
            if model.health.silent.contains(k), let port = part.port {
                Label("Started over a minute ago but nothing is listening on port \(String(port)). It may have picked another port, or be waiting on something; its log will say.",
                      systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color))
            }
            if let crash = stacks.crashes[k], case .stopped = state {
                // It stopped on its own: say how, show its last line, and offer the way back.
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        StatusTag(stacks.restarting[k] != nil ? "Restarting…" : "Crashed", stacks.restarting[k] != nil ? .warning : .critical)
                        Text("\(crash.exit.summary) · \(crash.at.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                    }
                    if let last = crash.tail.last {
                        Text(last).font(.system(.caption, design: .monospaced)).foregroundStyle(Color(nsColor: Tone.critical.color))
                            .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    }
                    HStack(spacing: 6) {
                        ActionButton("Restart", symbol: "arrow.clockwise", role: .start) { stacks.start(stack, parts: [part], procs: procs); refresh() }
                        ActionButton("Logs", symbol: "doc.text") { model.showLogs("\(name) · \(part.name)", extra: [LogSource(name: "Output of \(part.name)", path: crash.log)]) }
                    }.smallControls()
                    CrashFix(model: model, stacks: stacks, stack: stack, part: part, crash: crash)
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .tonedBox(.critical)
            } else if let port = stacks.clashes[k], case .stopped = state {
                // Its port was taken: say by what, and offer both ways out.
                let holder = procs.first { $0.listeners.contains { $0.port == port } }
                VStack(alignment: .leading, spacing: 6) {
                    Label("Port \(String(port)) is in use by \(holder.map { "\($0.label)\($0.project.map { " in \($0)" } ?? "")" } ?? "another app")", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color))
                    HStack(spacing: 6) {
                        if let holder {
                            ActionButton("Stop It and Start", symbol: "stop.fill", role: .destructive) {
                                model.stop(ProcTree.subtree(of: holder.key, in: procs).isEmpty ? [holder] : ProcTree.subtree(of: holder.key, in: procs), what: holder.label, force: false, note: "Then \(part.name) starts on port \(String(port)).")
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { stacks.start(stack, parts: [part], procs: model.live.snapshot?.procs ?? []); refresh() }
                            }
                        }
                        ActionButton("Use Another Port", symbol: "arrow.right.circle") {
                            stacks.useAnotherPort(stack, part, taken: model.takenPorts, registry: model.registry); refresh()
                        }
                    }.smallControls()
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .tonedBox(.warning)
            } else if let why = stacks.problems[k] { Label(why, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)) }
            if let wait = stacks.waiting[k], case .stopped = state {
                HStack(spacing: 4) { Spinner(.mini); Text(wait).font(.caption).foregroundStyle(.secondary) }
                    .help("It starts once these answer, or after a minute anyway.")
            }
        }
    }
    private func isUp(_ s: StackStore.State) -> Bool { if case .ours = s { true } else if case .elsewhere = s { true } else { false } }
    private func logs(_ stack: Stack, _ part: StackPart, _ state: StackStore.State) {
        switch state {
        // Its output when Devtop started it, and always the log files in its own folder.
        case .ours(let s): model.showLogs("\(name) · \(part.name)", root: stack.root, folder: part.folder ?? "", extra: [LogSource(name: "Output of \(part.name)", path: s.log)])
        case .elsewhere(let p): model.showLogs("\(name) · \(part.name)", proc: p, root: stack.root, folder: part.folder ?? "")
        default: model.showLogs("\(name) · \(part.name)", root: stack.root, folder: part.folder ?? "")
        }
    }
}

// MARK: A project's page

/// One project on its own page: a header with what it is, its main actions and an Add menu, then tabs. Overview has the
/// stack, one line each for health, jobs and pages, and "At a glance"; the other tabs have the full cards.
struct ProjectPage: View {
    let root: String
    let usage: ProjectUsage?
    let model: Model
    let git: GitInfo?
    @ObservedObject var stacks: StackStore
    let stack: Stack?
    let suggested: Bool
    let procs: [Proc]
    let servers: [Server]
    let agents: [AgentSession]
    var insights: [Insight] = []
    var cores = 1
    var ram: UInt64 = 0
    let edit: (Stack) -> Void
    let back: () -> Void
    @State private var databases: [ProjectDB] = []
    @State private var tab: ProjectTab = .overview
    @State private var jobs: JobsSummary?
    /// Whether it is a monorepo or a folder of repositories.
    @State private var shape: GitShape?
    @State private var previewing = false
    @State private var addingService = false
    @State private var newDomain: DomainRoute?
    @State private var sharing = false
    /// The port the public link is for, picked in the Add menu when the project answers on more than one.
    @State private var shareChoice: UInt16?
    @State private var snapshotting = false
    private var name: String { (root as NSString).lastPathComponent }
    /// The project's Laravel apps, as folders in it ("" is the project itself), read when the page opens.
    @State private var laravelApps: [String] = []
    /// Its Python apps' workers and timed jobs.
    @State private var pythonJobs: [PythonJobs.Report] = []
    private var laravel: Bool { !laravelApps.isEmpty }
    /// PHP in the project or in one of its parts' folders.
    private var php: Bool {
        laravel || FileManager.default.fileExists(atPath: root + "/composer.json")
            || (stack?.parts.contains { PHPDev.runsPHP($0.command) || FileManager.default.fileExists(atPath: root + "/" + $0.folder + "/composer.json") } ?? false)
    }
    private var tabs: [ProjectTab] {
        ProjectTab.allCases.filter { t in
            switch t {
            case .jobs: true
            case .dumps: php
            case .snapshots: Module.databases.isOn
            case .traffic: Module.domains.isOn || Demo.on
            case .git: Module.git.isOn
            case .mail: Module.mail.isOn
            default: true
            }
        }
    }
    var body: some View {
        let fw = ProjectCard.frameworks(root: root, servers: servers, usage: usage, stack: stack)
        let states = stack.map { s in s.parts.map { stacks.state($0, s.root, procs: procs) } } ?? []
        let up = states.filter { if case .ours = $0 { true } else if case .elsewhere = $0 { true } else { false } }.count
        // The site first: domains for the frontend's port before the API's, so Open shows the app, not its API.
        let order = projectPorts
        let routes = (Module.domains.isOn ? model.localDomains.routes.filter { $0.project == root && $0.enabled } : [])
            .sorted { a, b in rank(a, order) < rank(b, order) }
        let url = routes.first { !$0.domain.hasPrefix("*") }.flatMap { URL(string: model.localDomains.url($0)) } ?? servers.lazy.compactMap(\.url).first
        let current = tabs.contains(tab) ? tab : .overview
        Screen {
            Button(action: back) { Label("Projects", systemImage: "arrow.left") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
            DetailHeader(icon: LogoStack.logos(fw, side: 48).0, badge: LogoStack.logos(fw, side: 48).1, symbol: "folder",
                         // Running means something it serves is up: an agent or shell working in the folder doesn't count.
                         title: name, status: up > 0 || !servers.isEmpty ? ("Running", .good) : ("Stopped", .neutral)) {
                if !fw.isEmpty { Chip("shippingbox", fw.prefix(3).map(\.name).joined(separator: " · "), .neutral) }
                ForEach(routes.prefix(3)) { r in Chip(r.secure ? "lock.fill" : "link", r.sampleHost, .info, help: model.localDomains.url(r)) }
                if let shape, let t = shape.title, shape.repos < 2 || !shape.loose.isEmpty || git == nil || !Module.git.isOn { // the git chip says "11 repositories" itself
                    Button { if Module.git.isOn { select(.git) } } label: {
                        Chip(shape.repos > 1 || !shape.loose.isEmpty ? "square.stack" : "square.grid.2x2", t, shape.loose.isEmpty ? .neutral : .warning,
                             help: (shape.apps + shape.loose.map { $0 + " (not in git)" }).joined(separator: "\n"))
                    }.buttonStyle(.plain)
                }
                if let git, Module.git.isOn {
                    Button { select(.git) } label: { Chip("arrow.triangle.branch", git.summary, git.dirty ? .warning : .neutral, help: "Open Git") }.buttonStyle(.plain)
                }
                ForEach(Array(Set(servers.map(\.port))).sorted().prefix(4), id: \.self) { PortTag(port: $0) }
            } actions: {
                if let url { ActionButton("Open", symbol: "safari", role: .primary) { NSWorkspace.shared.open(url) } }
                if let e = Integrations.editor { ActionButton("Editor", symbol: "chevron.left.forwardslash.chevron.right") { Integrations.open(root, in: e) } }
                if let t = Integrations.terminal { ActionButton("Terminal", symbol: "terminal") { Integrations.open(root, in: t) } }
                ActionButton("Finder", symbol: "folder") { NSWorkspace.shared.open(URL(fileURLWithPath: root)) }
                Spacer(minLength: 8)
                addMenu(routes: routes)
                if let stack, !stack.parts.isEmpty, !suggested {
                    if up > 0 { ActionButton("Stop All", symbol: "stop.fill", role: .destructive) { stacks.stop(stack, model: model) } }
                    if up < stack.parts.count { ActionButton(up == 0 ? "Start" : "Start the Rest", symbol: "play.fill", role: .start) { LaunchStore.shared.start(stack, model: model) } }
                } else if let stack, suggested {
                    ActionButton("Use Stack", symbol: "checkmark") { stacks.save(stack) }
                }
                MoreMenu(help: "More actions") {
                    if let stack, !suggested { Button("Edit Stack…") { edit(stack) } }
                    if stack != nil, !suggested { Button("Project Logs") { model.showProjectLogs(root) } }
                    Button("Copy Path") { Format.copy(root) }
                    if let r = git?.remote {
                        Divider()
                        Button("Open Repository") { NSWorkspace.shared.open(r) }
                        Button("Open Pull Requests") { NSWorkspace.shared.open(r.appendingPathComponent(r.host == "gitlab.com" ? "-/merge_requests" : "pulls")) }
                    }
                }
            }
            ProjectTabBar(tabs: tabs, selection: Binding(get: { current }, set: { select($0) }),
                          root: root, health: model.healthSummary, traffic: model.traffic, jobs: jobs)
            // The tab's content beside "At a glance" on every tab, so the page keeps one shape; on a narrow
            // window the column goes underneath.
            SideColumn {
                VStack(spacing: 0) { Later { Group {
                    switch current {
                    case .overview:
                        VStack(alignment: .leading, spacing: Metrics.section) {
                            VStack(spacing: 0) { // these two bring their own gap, so there is none while they have nothing to show
                                if Module.git.isOn { ProjectCICard(root: root, model: model, gap: Metrics.section) }
                                if Module.ssh.isOn { ProjectServerCard(root: root, model: model, stacks: stacks, gap: Metrics.section) }
                                ProjectCard(root: root, usage: usage, model: model, git: git, stacks: stacks, stack: stack, suggested: suggested, procs: procs,
                                            servers: servers, agents: agents, insights: insights, cores: cores, ram: ram, onPage: true, edit: edit)
                            }
                            PublicLinks(model: model, tunnels: model.digests.digest.tunnels, servers: servers, shares: model.shares, live: model.live, only: projectPorts)
                            if Module.docker.isOn { ContainersBlock(model: model, store: model.docker, domains: model.domains, only: root) }
                            if Module.simulators.isOn, let procs = model.live.snapshot?.procs, !Simulators.roots(procs).isEmpty, let st = stack {
                                SimulatorsBlock(model: model, parts: Dictionary(st.parts.compactMap { p in p.port.map { ($0, p.name) } }, uniquingKeysWith: { a, _ in a }))
                            }
                            BranchPreviewsRow(model: model, stacks: stacks, root: root)
                            DeployTargetsCard(root: root)
                        }
                    case .git: GitTab(project: root, model: model, stacks: stacks)
                    case .health: HealthCard(root: root, model: model, stacks: stacks)
                    case .tests: TestsCard(root: root, model: model)
                    case .jobs:
                        VStack(alignment: .leading, spacing: Metrics.section) {
                            ForEach(laravelApps, id: \.self) { JobsCard(root: root, folder: $0, model: model, stacks: stacks) }
                            ForEach(pythonJobs, id: \.folder) { PythonJobsCard(root: root, report: $0, model: model, stacks: stacks) }
                            TasksCard(root: root, model: model)
                        }
                    case .dumps: DumpsCard(root: root, model: model, stacks: stacks)
                    case .mail: MailScreen(model: model, store: model.mail, only: root)
                    case .traffic: traffic(routes: routes)
                    case .snapshots: snapshots
                    }
                }
                .id(current)
                .transition(.opacity) } }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                VStack(spacing: Metrics.gap) { Later {
                    ProjectGlance(root: root, model: model, tabs: tabs, health: model.healthSummary, traffic: model.traffic, jobs: jobs, routes: routes,
                                  databases: databases, agents: agents, git: git, processes: usage?.procs.count ?? 0, ports: projectPorts, python: pythonJobs) { select($0) }
                    if Module.databases.isOn { ProjectDatabases(root: root, usage: databases, model: model) }
                } }
            }
            .background { tabShortcuts }
        }
        .task(id: root) {
            model.health.look(root)
            // A project opened from a link may be neither running nor saved, and those are the only ones read regularly.
            if Module.git.isOn, git == nil { model.git.refresh([root]) }
            tab = UserDefaults.standard.string(forKey: "demoProjectTab").flatMap(ProjectTab.init(rawValue:)) ?? (Demo.on ? .overview : ProjectTab.last[root] ?? .overview)
            databases = Demo.on ? Demo.projectDBs.filter { $0.project == (root as NSString).lastPathComponent } : await Task.detached { [root] in ProjectDB.read(root) }.value
        }
        .task(id: root) { shape = nil; shape = Demo.on ? GitDemo.shape(root) : await GitWorkStore.away { [root] in GitShape.read(root) } }
        .onReceive(GitWorkStore.shared.$shapes) { if let s = $0[root], s != shape { shape = s } }
        .task(id: "\(root)|\(current == .overview)") {
            let apps = Demo.on ? (root == Demo.api ? [""] : []) : await Task.detached { [root] in LaravelJobs.folders(root) }.value
            if apps != laravelApps { laravelApps = apps }
            let parts = stack?.parts ?? []
            let py = Demo.on ? Demo.pythonJobs(root) : await Task.detached { [root] in PythonJobs.reports(root, parts: parts) }.value
            if py != pythonJobs { pythonJobs = py }
            if apps.isEmpty { jobs = nil } else { jobs = await JobsSummary.load(root, stack: stack, stacks: stacks, procs: procs) } }
        .sheet(isPresented: $previewing) { BranchPreviewSheet(model: model, stacks: stacks, root: root, stack: stack) }
        .sheet(isPresented: $addingService) { AddServiceSheet(model: model, root: root) }
        .sheet(item: $newDomain) { DomainEditor(route: $0, store: model.localDomains, stacks: stacks) }
        .onReceive(model.$tabRequest) { t in if let t { select(t); model.tabRequest = nil } }
        .modifier(ShareFlow(port: shareChoice ?? sharePort, what: (shareChoice ?? sharePort).map { portLabel($0) } ?? name, shares: model.shares, request: $sharing))
        // The walkthrough (and the tour) open each of the page's tabs and sheets this way.
        .onReceive(NotificationCenter.default.publisher(for: Tour.open)) { n in
            guard let o = n.object as? String else { return }
            if o.hasPrefix("tab-"), let t = ProjectTab(rawValue: String(o.dropFirst(4))), tabs.contains(t) { tab = t }
            switch o {
            case "share": shareChoice = projectPorts.last; if !servers.isEmpty { sharing = true }
            case "addService": addingService = true
            case "editStack": if let st = stack { edit(st) }
            case "preview": if git?.own == true { previewing = true }
            case "domain": if Module.domains.isOn && model.localDomains.installed { addDomain() }
            case "close": addingService = false; previewing = false; newDomain = nil; sharing = false
            default: break
            }
        }
    }

    /// The port a public link would share: the first server that answers, else the first part's.
    /// The project's ports, the site before the API: a frontend is what people open.
    private var projectPorts: [UInt16] {
        let live = Array(Set(servers.map(\.port))).sorted()
        let ports = live.isEmpty ? (stack?.parts.compactMap(\.port) ?? []) : live
        return ports.sorted { a, b in isAPI(a) == isAPI(b) ? a < b : !isAPI(a) }
    }
    private var sharePort: UInt16? { projectPorts.first }
    private func rank(_ r: DomainRoute, _ order: [UInt16]) -> Int {
        URL(string: r.target)?.port.flatMap { p in order.firstIndex(of: UInt16(p)) } ?? order.count
    }
    /// The part a port belongs to: the folder its server runs in, or the stack part that names it.
    private func part(_ port: UInt16) -> String? {
        if let s = servers.first(where: { $0.port == port }), s.proc.cwd.hasPrefix(root + "/") {
            return String(s.proc.cwd.dropFirst(root.count + 1)).split(separator: "/").first.map(String.init)
        }
        return stack?.parts.first { $0.port == port }.map { $0.folder.isEmpty ? $0.name : ($0.folder as NSString).lastPathComponent }
    }
    private func isAPI(_ port: UInt16) -> Bool {
        let p = (part(port) ?? "").lowercased()
        return ["api", "backend", "server"].contains { p.contains($0) }
    }
    /// "portal-frontend · :3012 · portal.test"
    private func portLabel(_ port: UInt16) -> String {
        let domain = model.localDomains.routes(for: root).first { $0.enabled && URL(string: $0.target)?.port == Int(port) }?.sampleHost
        return [part(port) ?? name, ":\(port)", domain].compactMap { $0 }.joined(separator: " · ")
    }

    /// Things to add to the project, each in one step. What can't be added yet says why.
    private func addMenu(routes: [DomainRoute]) -> some View {
        let running = !servers.isEmpty
        let hasDB = databases.contains { $0.database != nil }
        return Menu {
            Button("Service…") { addingService = true }
            if Module.domains.isOn {
                Button { addDomain() } label: {
                    Text("Domain…")
                    if !model.localDomains.installed { Text("Set up local domains first") }
                }
            }
            Button { previewing = true } label: {
                Text("Branch Preview…")
                if git?.own != true { Text(git == nil ? "Needs a git repository" : "Needs a repository of its own") }
            }.disabled(git?.own != true)
            if Module.databases.isOn {
                Button { select(.snapshots); snapshotting = true } label: {
                    Text("Database Snapshot")
                    if !hasDB { Text("No database in its .env") }
                }.disabled(!hasDB)
            }
            Divider()
            if running && projectPorts.count > 1 {
                Menu("Public Link") {
                    ForEach(projectPorts, id: \.self) { p in Button(portLabel(p) + "…") { shareChoice = p; sharing = true } }
                }
            } else {
                Button { shareChoice = nil; sharing = true } label: {
                    Text("Public Link…")
                    if !running { Text("Start the project first") }
                }.disabled(!running || sharePort == nil)
            }
        } label: {
            ActionLabel(title: "Add", symbol: "plus")
        }
        .menuButton()
        .fixedSize()
        .help("Add a service, domain, branch preview, snapshot or public link")
    }

    // MARK: Tabs

    private func select(_ t: ProjectTab) {
        withAnimation(Motion.content) { tab = t }
        ProjectTab.last[root] = t
    }

    /// ⌥⌘1 to ⌥⌘8 pick the shown tabs in order: Overview, Git, Health, Jobs, Tests, then Dumps, Traffic and Snapshots when
    /// they show (a hidden tab moves the ones after it up a number). ⌘1 to ⌘9 are the sidebar's.
    private var tabShortcuts: some View {
        ForEach(Array(tabs.enumerated()), id: \.element) { i, t in
            Button("") { select(t) }.keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: [.command, .option]).hidden()
        }
    }

    @ViewBuilder private func traffic(routes: [DomainRoute]) -> some View {
        if routes.isEmpty && !Demo.on {
            ProjectTabEmpty(symbol: "speedometer", title: "Pages appear once it has a local address",
                            text: "Devtop times each request that goes through the project's .test address: how fast each page answers, which got slower since the last commit, and errors.") {
                if Module.domains.isOn { Button("Add a Domain…") { addDomain() }.primaryAction() }
            }
        } else {
            // The project's own request path first, then how each page answers.
            VStack(alignment: .leading, spacing: Metrics.section) {
                if !servers.isEmpty { ProjectFlow(model: model, store: model.digests, domains: model.domains, root: root) }
                TrafficCard(root: root, model: model, traffic: model.traffic)
            }
        }
    }

    @ViewBuilder private var snapshots: some View {
        if databases.contains(where: { $0.database != nil }) {
            SnapshotTimeline(root: root, model: model, takeRequest: $snapshotting)
        } else {
            ProjectTabEmpty(symbol: "clock.arrow.circlepath", title: "No database found for this project",
                            text: "Snapshots are for the database its .env names (DB_DATABASE or DATABASE_URL). Devtop saves one before each migration and when you switch branches, so you can go back.") {
                Button("Add a Service…") { addingService = true }.secondaryAction()
            }
        }
    }

    /// The Add Domain sheet, filled in for this project: its folder name as the domain, its first part's port.
    private func addDomain() {
        guard model.localDomains.installed else { model.show(.domains); return }
        let part = stack?.parts.first { $0.port != nil }
        let port = part?.port ?? servers.first?.port ?? 3000
        let suggested = DomainName.suggestion(root)
        let taken = model.localDomains.routes.contains { $0.domain == suggested }
        newDomain = DomainRoute(domain: taken ? "" : suggested, target: "http://127.0.0.1:\(port)", project: root, part: part?.name)
    }

}

// MARK: Logs

struct LogViewer: View {
    let request: LogRequest
    /// One line of a log, with the source files it mentions found once when it arrives.
    struct Line: Identifiable { let id: Int, source: Int, text: String, level: LogText.Level, refs: [FileRef] }
    @State private var pick = 0 // 0 = every source together, else 1-based index
    @State private var lines: [Line] = []
    @State private var filter = ""
    @State private var errorsOnly = false
    @State private var follow = true
    @State private var jump: Int?
    @Environment(\.dismiss) private var dismiss
    private var merged: Bool { request.sources.count > 1 && pick == 0 }
    /// The sources being shown; none when there are none (a project with no captured output).
    private var active: [Int] {
        guard !request.sources.isEmpty else { return [] }
        return request.sources.count > 1 && pick == 0 ? Array(request.sources.indices) : [max(0, min(pick - 1, request.sources.count - 1))]
    }
    private static let palette: [Tone] = [.info, .good, .warning, .neutral]

    var body: some View {
        SheetFrame(title: request.title, symbol: "text.alignleft") {
            if request.sources.isEmpty {
                Empty(title: "No logs found", icon: "text.alignleft", text: "macOS doesn't let other apps read a process's terminal output. Start it from its stack on Projects to capture its output, or look in the project's log folder.")
                    .frame(height: 220)
            } else {
                HStack(spacing: 8) {
                    if request.sources.count > 1 {
                        MenuPicker(options: Array(0...request.sources.count), selection: $pick) { $0 == 0 ? "All output" : request.sources[$0 - 1].name }.frame(maxWidth: 260)
                    }
                    SearchInput("Filter", text: $filter).frame(maxWidth: 240)
                    Toggle("Errors only", isOn: $errorsOnly).toggleStyle(.switch)
                    Toggle("Follow", isOn: $follow).toggleStyle(.switch)
                    Spacer()
                    let errors = lines.filter { $0.level == .error }
                    if !errors.isEmpty {
                        Button { nextError(errors) } label: { Label("\(errors.count) error\(errors.count == 1 ? "" : "s")", systemImage: "chevron.down") }
                            .destructiveAction().help("Jump to the next error")
                    }
                    if !merged, let a = active.first, a < request.sources.count, case let s = request.sources[a] { IconButton("folder", s.path) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: s.path)]) } }
                    SquareIconButton("doc.on.doc", "Copy shown lines") { Format.copy(shown.map(\.text).joined(separator: "\n")) }
                }.smallControls()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(shown) { l in row(l).id(l.id) }
                        }.padding(10)
                    }
                    .well()
                    .environment(\.openURL, OpenURLAction { url in
                        guard url.scheme == "devtop-file", let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return .systemAction }
                        let q = Dictionary(uniqueKeysWithValues: (c.queryItems ?? []).map { ($0.name, $0.value ?? "") })
                        Integrations.openFile(q["path"] ?? "", line: Int(q["line"] ?? "") ?? 1, column: Int(q["col"] ?? ""))
                        return .handled
                    })
                    .onChange(of: lines.last?.id) { if follow, let last = shown.last { proxy.scrollTo(last.id, anchor: .bottom) } }
                    .onChange(of: jump) { if let j = jump { proxy.scrollTo(j, anchor: .center) } }
                }
                if lines.contains(where: { !$0.refs.isEmpty }) {
                    Text("Click a file:line to open it in \(Integrations.editor?.name ?? "your editor").").font(.caption).foregroundStyle(.secondary)
                }
            }
        } footer: {
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
        }
        // A full viewer when there is something to read; a small sheet for the message when there isn't.
        .frame(width: request.sources.isEmpty ? 520 : 1020, height: request.sources.isEmpty ? nil : 660)
        .onAppear { pick = request.sources.count > 1 && request.merged ? 0 : 1 }
        .task(id: "\(pick)") { await follow(active) }
    }

    private func row(_ l: Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if merged {
                let tone = Self.palette[l.source % Self.palette.count]
                Text(Self.short(request.sources.indices.contains(l.source) ? request.sources[l.source].name : "")).font(.system(.caption2, design: .monospaced).weight(.semibold))
                    .foregroundStyle(Color(nsColor: tone.color)).lineLimit(1).frame(width: 84, alignment: .leading)
            }
            Text(text(l)).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, l.level == .error ? 1 : 0).padding(.horizontal, 4)
        .background(l.level == .error ? Color(nsColor: Tone.critical.color).opacity(jump == l.id ? 0.22 : 0.10) : .clear, in: RoundedRectangle(cornerRadius: 3))
    }
    /// The line with its colour, and each file reference as a link.
    private func text(_ l: Line) -> AttributedString {
        var a = AttributedString(l.text.isEmpty ? " " : l.text)
        a.foregroundColor = color(l.level)
        for r in l.refs {
            guard let lo = AttributedString.Index(r.range.lowerBound, within: a), let hi = AttributedString.Index(r.range.upperBound, within: a) else { continue }
            var c = URLComponents(); c.scheme = "devtop-file"; c.host = "open"
            c.queryItems = [.init(name: "path", value: r.path), .init(name: "line", value: String(r.line))] + (r.column.map { [.init(name: "col", value: String($0))] } ?? [])
            a[lo..<hi].link = c.url
            a[lo..<hi].underlineStyle = .single
            a[lo..<hi].foregroundColor = Color(nsColor: Tone.info.color)
        }
        return a
    }
    /// "Output of web" → "web", "storage/logs/laravel.log" → "laravel.log"
    static func short(_ name: String) -> String {
        if name.hasPrefix("Output of ") { return String(name.dropFirst(10)) }
        if name.hasPrefix("Last run of ") { return String(name.dropFirst(12)) }
        return (name as NSString).lastPathComponent
    }
    private func nextError(_ errors: [Line]) {
        follow = false; errorsOnly = false
        let after = errors.first { $0.id > (jump ?? -1) } ?? errors.first
        jump = after?.id
    }
    /// Follows every chosen source, adding new lines as they're written.
    private func follow(_ which: [Int]) async {
        let which = which.filter { request.sources.indices.contains($0) }
        guard !which.isEmpty else { lines = []; return }
        let tails = which.map { (i: $0, tail: LogTail(path: request.sources[$0].path)) }
        let root = request.root, folders = request.folders
        // The sample projects aren't on disk; their files count as there so the links can be seen.
        let demo: String? = Demo.on ? Demo.dev : nil
        let exists: @Sendable (String) -> Bool = { path in demo.map { path.hasPrefix($0) } ?? FileManager.default.fileExists(atPath: path) }
        lines = []; jump = nil
        var next = 0
        while !Task.isCancelled {
            var fresh: [Line] = [] // every source's, shown together: one layout, not one for each
            for (i, tail) in tails {
                let r = await Task.detached { tail.read() }.value
                if r.reset { lines.removeAll { $0.source == i } }
                guard !r.text.isEmpty else { continue }
                var add = LogText.clean(r.text).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                if add.last == "" { add.removeLast() }
                let base = next
                next += add.count
                let parsed = await Task.detached {
                    add.enumerated().map { n, t in Line(id: base + n, source: i, text: t, level: LogText.level(t[...]), refs: LogText.fileRefs(t, root: root, folders: folders, exists: exists)) }
                }.value
                fresh += parsed
            }
            if Task.isCancelled { return } // another source was picked meanwhile
            if !fresh.isEmpty {
                let all = lines + fresh
                lines = all.count > 6000 ? Array(all.suffix(6000)) : all
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }
    private var shown: [Line] {
        let f = filter.lowercased()
        return lines.filter { (f.isEmpty || $0.text.lowercased().contains(f)) && (!errorsOnly || $0.level == .error) }
    }
    private func color(_ l: LogText.Level) -> Color {
        switch l {
        case .error: Color(nsColor: Tone.critical.color)
        case .warning: Color(nsColor: Tone.warning.color)
        case .normal: .primary
        }
    }
}

// MARK: Diagnose

struct DiagnoseSheet: View {
    let model: Model
    @State private var progress = 0.0
    @State private var findings: [Finding]?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SheetFrame(title: "Why is my Mac slow?", symbol: "stethoscope",
                   subtitle: findings == nil ? "Watching CPU, memory, disk and temperature for 10 seconds…" : nil) {
            if let findings {
                // As tall as what was found; a long list scrolls instead of growing past the window.
                let list = VStack(alignment: .leading, spacing: 14) {
                    ForEach(findings) { f in
                        Notice(symbol: f.severity.symbol, tone: f.severity.tone, title: f.title, text: f.text) {
                            if let k = f.key { Button("Inspect") { dismiss(); model.inspect(k) } }
                        }
                    }
                }.card()
                if findings.count <= 4 { list.fixedSize(horizontal: false, vertical: true) } else { ScrollView { list }.frame(height: 440) }
            } else {
                ProgressView(value: progress)
            }
        } footer: {
            if findings != nil { Button("Check Again") { run() }.secondaryAction() }
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
        }
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { run() }
    }
    private func run() {
        findings = nil; progress = 0
        Task { findings = await model.diagnose(seconds: Demo.on ? 3 : 10) { progress = $0 } }
    }
}

/// Whether a running part answers: its status and response time, or what is wrong.
struct HealthTag: View {
    let health: Health
    var body: some View {
        let tone: Tone = switch health.state {
        case .ok: .good
        case .slow: .warning
        case .failing, .down: health.confirmed ? .critical : .neutral
        }
        StatusTag(health.confirmed || health.fails == 0 ? health.label : "Checking…", tone)
            .fixedSize().layoutPriority(1).help(help)
    }
    private var help: String {
        let when = "Page checked \(health.at.formatted(date: .omitted, time: .standard)); its port is watched every 15 seconds."
        switch health.state {
        case .ok: return "Answering. \(when)"
        case .slow: return "Answering, but slowly: over \(Int(Health.slowAfter / 1000 * 10) / 10) seconds. \(when)"
        case .failing(let s): return "Answering with a server error (\(s)). Its log will show the exception. \(when)"
        case .down: return "Running, but not answering requests. It may be stuck, or still starting. \(when)"
        }
    }
}

/// One project's request flow, on its Traffic tab: kept current with the digest.
struct ProjectFlow: View {
    let model: Model
    @ObservedObject var store: DigestStore
    @ObservedObject var domains: DomainStore
    let root: String
    var body: some View { FlowMap(model: model, digest: store.digest, domains: domains, traffic: model.traffic, only: root) }
}
