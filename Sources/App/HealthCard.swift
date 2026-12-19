import Engine
import SwiftUI

/// Can this project run? Its .env, packages, app key, tool versions, databases and ports, each with the fix.
struct HealthCard: View {
    let root: String
    let model: Model
    @ObservedObject var stacks: StackStore
    @State private var checks: [Item] = []
    @State private var loaded = false
    @State private var working: String?
    @State private var note: String?

    /// A check with what fixing it means here.
    struct Item: Identifiable {
        var check: ProjectHealth.Check
        var action: Action?
        /// The part of a monorepo it's about (portal-backend), relative to the project; "" is the root. Fixes run there.
        var folder: String = ""
        var id: String { folder.isEmpty ? check.id : folder + "/" + check.id }
    }
    enum Action { case file(ProjectHealth.Fix), createDatabase(DBServer, String), movePort(Stack, StackPart), addDomains([String], port: UInt16, https: Bool), addPart(StackReview.Missing) }
    @State private var settingUp = false
    @State private var showingPackages = false
    @State private var expanded = true // the checks are listed; Show Less folds them to one line
    @State private var secrets: SecretsSheet?
    /// Share or import a team secrets file (`file` is the one to import, when known).
    enum SecretsSheet: Identifiable { case share, importing(file: String?); var id: String { if case .share = self { "share" } else { "import" } } }

    var body: some View {
        let bad = checks.filter { !$0.check.ok }.count
        SectionCard(title: "Health", detail: loaded ? (bad == 0 ? "Ready to run" : "\(bad) to fix") : nil) {
            HStack(spacing: 8) {
                let fixable = checks.filter { !$0.check.ok && $0.action != nil && !$0.action!.needsConfirming }
                if fixable.count >= 2 || settingUp {
                    Button(settingUp ? "Setting Up…" : "Set Up Everything") { setUpAll() }.secondaryAction()
                        .disabled(settingUp || working != nil)
                        .help("Runs every fix here in order: .env, packages, app key, database, addresses, versions")
                } else if loaded && checks.allSatisfy(\.check.ok), let st = stacks.stacks.first(where: { $0.root == root }), !isRunning(st) {
                    Button("Start Project") { LaunchStore.shared.start(st, model: model) }.primaryAction()
                }
                SquareIconButton("arrow.clockwise", "Check again") { Task { await load() } }
                MoreMenu(help: "Secrets") {
                    Button("Share Secrets…") { secrets = .share }
                        .help("Encrypt chosen .env settings into \(EnvSecrets.teamFile) with a passphrase, to commit or send to a teammate")
                    Button("Import Secrets…") {
                        let f = root + "/" + EnvSecrets.teamFile
                        secrets = .importing(file: FileManager.default.fileExists(atPath: f) ? f : nil)
                    }.help("Fill missing .env settings from a team secrets file")
                }
            }
        } content: {
            VStack(spacing: 0) {
                if !loaded { HStack(spacing: 8) { Spinner(); Text("Checking the project…").foregroundStyle(.secondary) }.padding(Metrics.cardPadding) }
                if loaded && bad == 0 && !checks.isEmpty && !expanded {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: Tone.good.color))
                        Text(checks.count == 1 ? "The one check passes" : "All \(checks.count) checks pass").fontWeight(.medium)
                        Text(checks.prefix(4).map(\.check.title).joined(separator: " · ")).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 8)
                        Button("Show Checks") { withAnimation(Motion.content) { expanded = true } }.linkAction()
                    }
                    .font(.callout)
                    .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 12)
                } else {
                ForEach(Array(checks.enumerated()), id: \.element.id) { i, item in
                    row(item)
                    if i < checks.count - 1 { RowDivider() }
                }
                if bad == 0 && expanded && checks.count > 1 {
                    RowDivider()
                    Button("Show Less") { withAnimation(Motion.content) { expanded = false } }.linkAction().padding(.vertical, 10).frame(maxWidth: .infinity)
                }
                }
                if loaded && checks.isEmpty { Text("Nothing to check in this folder.").foregroundStyle(.secondary).padding(Metrics.cardPadding) }
                if let note { RowDivider(); FactLine([("", note)]).padding(.horizontal, Metrics.cardPadding).padding(.vertical, 10) }
            }
        }
        .task(id: root) { await load() }
        .sheet(item: $secrets, onDismiss: { Task { await load() } }) { s in
            switch s {
            case .share: ShareSecretsSheet(root: root)
            case .importing(let f): ImportSecretsSheet(root: root, file: f)
            }
        }
        .sheet(isPresented: $showingPackages, onDismiss: { Self.audits[root] = nil; Task { await load() } }) {
            PackagesSheet(root: root, packages: Demo.on ? Self.demoPackages : Self.audits[root]?.audit?.packages ?? [])
        }
    }

    static let demoPackages: [PackageAudit.Outdated] = [
        .init(name: "next", current: "15.0.3", wanted: "15.0.4", latest: "16.0.1", manager: "npm"),
        .init(name: "react", current: "19.0.0", wanted: "19.0.0", latest: "19.2.0", manager: "npm"),
        .init(name: "zod", current: "3.23.8", wanted: "3.25.1", latest: "4.1.0", manager: "npm"),
        .init(name: "tailwindcss", current: "4.0.0", wanted: "4.1.12", latest: "4.1.12", manager: "npm"),
    ]

    private func row(_ item: Item) -> some View {
        let c = item.check
        return HStack(spacing: 10) {
            Image(systemName: c.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(Color(nsColor: (c.ok ? Tone.good : Tone.warning).color))
            // Wider when a monorepo's app names lead the titles ("portal-backend · Laravel app key").
            Text(c.title).fontWeight(.medium).frame(width: checks.contains { !$0.folder.isEmpty } ? 300 : 170, alignment: .leading)
                .lineLimit(1).truncationMode(.middle).help(c.title)
            // A problem's whole explanation shows (it says what to do); a passing check stays on one line.
            Text(c.detail).foregroundStyle(.secondary).lineLimit(c.ok ? 1 : 4).truncationMode(.tail).fixedSize(horizontal: false, vertical: !c.ok).help(c.detail)
            Spacer(minLength: 8)
            if c.id == "packages", Demo.on || !(Self.audits[root]?.audit?.packages.isEmpty ?? true) {
                Button("Packages…") { showingPackages = true }.secondaryAction().smallControls().help("Each outdated package, with its newest version and an Update button")
            }
            if !c.ok, let a = item.action {
                if case .addPart(let m) = a, working != c.id {
                    Button("Not Needed") { StackReview.apply([m], to: root, notNeeded: true); stacks.reloadIfChanged(); Task { await load() } }.secondaryAction().smallControls().disabled(working != nil).help("Devtop stops mentioning it for this project")
                }
                if working == c.id { Spinner() }
                else { Button(label(a)) { run(item, a) }.secondaryAction().smallControls().disabled(working != nil).help(help(a)) }
            }
        }
        .font(.callout)
        .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 9)
    }

    private func label(_ a: Action) -> String {
        switch a {
        case .file(.createEnv): "Create .env"
        case .file(.addKeys(_, let k)): "Add \(k.count)"
        case .file(.fillSecrets): "Fill from 1Password"
        case .file(.importSecrets): "Import…"
        case .file(.moveOldBackups): "Move"
        case .file(.command(let c)): c.hasPrefix("php artisan key") ? "Generate" : c.contains("audit fix") ? "Fix" : c.contains("venv") ? "Set Up" : c.contains("install") || c.contains("sync") ? "Install" : "Run"
        case .createDatabase: "Create Database"
        case .movePort: "Use Another Port"
        case .addDomains: "Add"
        case .addPart: "Add Part"
        }
    }
    private func help(_ a: Action) -> String {
        switch a {
        case .file(.createEnv(let ex)): "Copy \(ex) to .env"
        case .file(.addKeys(let ex, _)): "Add the missing settings with \(ex)'s values"
        case .file(.fillSecrets(let k)): "Shows which 1Password items \(k.joined(separator: ", ")) would be read from, then reads them with the 1Password CLI (op read) and writes them into .env once you confirm. The values aren't shown"
        case .file(.importSecrets(let f)): "Open \(f) with the team's passphrase and choose which settings to add"
        case .file(.moveOldBackups(let f)): "Moves \(f.joined(separator: ", ")) into Devtop's own backups (Settings › Data), out of the project"
        case .file(.command(let c)): "Runs in the project folder: \(c)"
        case .createDatabase(let s, let n): "Create \(n) on \(s.type) :\(s.port)"
        case .movePort: "Move it to a free port, updating .env and scripts after you confirm"
        case .addDomains(let d, let port, _): "Add \(d.joined(separator: ", ")) for port \(port), as .devtop.yaml asks"
        case .addPart(let m): "Adds \(m.part.name) to the project: \(m.part.command). It starts with the project from then on"
        }
    }

    private func run(_ item: Item, _ a: Action) {
        guard !Demo.on else { note = "Demo mode: nothing is changed."; return }
        if case .file(.importSecrets(let f)) = a {
            secrets = .importing(file: root + "/" + (item.folder.isEmpty ? "" : item.folder + "/") + f); return
        }
        if case .file(.fillSecrets(let keys)) = a {
            // The project's files choose which 1Password items are read: show each one and ask first.
            let dir = item.folder.isEmpty ? root : root + "/" + item.folder
            let refs = EnvSecrets.unfilled(dir).filter { keys.contains($0.key) }
            guard !refs.isEmpty else { Task { await load() }; return }
            guard confirmFill(refs) else { return }
        }
        working = item.id; note = nil
        Task {
            let problem = await perform(a, in: item.folder)
            working = nil
            note = problem.map { "Didn't work: \($0.prefix(200))" } ?? "\(item.check.title): done."
            await load()
        }
    }

    /// Every fix that needs no further choice, one after another, then checks again.
    private func setUpAll() {
        guard !Demo.on else { note = "Demo mode: nothing is changed."; return }
        settingUp = true; note = nil
        Task {
            var failed: [String] = []
            // The order matters: .env before its keys, packages before the app key, the database before migrations.
            let order = ["env", "secrets", "node", "composer", "python", "ruby", "appkey", "version-"]
            func rank(_ i: Item) -> Int { order.firstIndex { i.check.id.hasPrefix($0) } ?? order.count }
            var tried = Set<String>() // each fix once, even if its check still fails afterwards
            while true {
                let todo = checks.filter { !$0.check.ok && $0.action != nil && !$0.action!.needsConfirming }.sorted { rank($0) < rank($1) }
                guard let next = todo.first(where: { !tried.contains($0.id) }) else { break }
                tried.insert(next.id)
                working = next.id
                if let p = await perform(next.action!, in: next.folder) { failed.append(next.id); note = "\(next.check.title) didn't work: \(p.prefix(160))" }
                working = nil
                await load()
            }
            settingUp = false
            if failed.isEmpty { note = checks.allSatisfy(\.check.ok) ? "All set. Press Start Project." : "Done. What's left needs a choice from you." }
        }
    }
    private func isRunning(_ st: Stack) -> Bool {
        let procs = model.live.snapshot?.procs ?? []
        return st.parts.contains { if case .stopped = stacks.state($0, st.root, procs: procs) { false } else { true } }
    }

    private func perform(_ a: Action, in folder: String = "") async -> String? {
            let r = folder.isEmpty ? root : root + "/" + folder, project = root
            if case .addDomains(let d, let port, let https) = a {
                let part = stacks.stacks.first { $0.root == r }?.parts.first?.name ?? "app"
                return await withCheckedContinuation { c in model.localDomains.link(project: r, part: part, port: port, domains: d, https: https) { c.resume(returning: $0) } }
            }
            let problem: String? = await Task.detached { () -> String? in
                switch a {
                case .file(.createEnv(let ex)):
                    // Checked against the project, not the app folder: an app folder linked elsewhere is refused.
                    do { try EnvSecrets.createEnv(r, from: ex, root: project); return nil } catch { return error.localizedDescription }
                case .file(.addKeys(let ex, let keys)):
                    do { try DBTools.applyEnv(root: project, lines: EnvCheck.exampleLines(r, ex, keys: keys), folder: r); return nil } catch { return error.localizedDescription }
                case .file(.command(let c)): return Self.shell(c, in: r)
                case .file(.fillSecrets(let keys)): return Self.fillFromOnePassword(r, keys: keys, root: project)
                case .file(.importSecrets): return nil
                case .file(.moveOldBackups(let f)): return ProjectHealth.moveOldBackups(r, f)
                case .createDatabase(let s, let n): return DBTools.create(s, n)
                case .movePort, .addDomains: return nil
                case .addPart(let m): StackReview.apply([m], to: project); return nil
                }
            }.value
            if case .addPart = a { stacks.reloadIfChanged() }
            if case .movePort(let st, let p) = a { stacks.useAnotherPort(st, p, taken: model.takenPorts, registry: model.registry) }
            return problem
    }

    /// Lists every 1Password item a fill would read (vault, item, field and the file naming it), with a warning for a
    /// vault this project hasn't read from before and for references only the example file makes. True if confirmed;
    /// the vaults are then remembered for this project (in Devtop's folder, not the project's).
    private func confirmFill(_ refs: [EnvSecrets.Reference]) -> Bool {
        let review = EnvSecrets.review(refs, root: root)
        let a = NSAlert()
        a.alertStyle = review.warnings.isEmpty ? .informational : .warning
        a.messageText = review.newVaults.isEmpty
            ? "Read \(refs.count) \(refs.count == 1 ? "setting" : "settings") from 1Password?"
            : "Read from the 1Password \(review.newVaults.count == 1 ? "vault" : "vaults") \(review.newVaults.map(EnvSecrets.printable).joined(separator: ", ")) for the first time?"
        a.informativeText = (review.warnings.isEmpty ? "" : review.warnings.joined(separator: "\n\n") + "\n\n")
            + "This project's files ask for:\n" + review.lines.joined(separator: "\n")
            + "\n\nThe values go into .env and aren't shown. 1Password may ask for Touch ID."
        a.addButton(withTitle: "Read and Fill"); a.addButton(withTitle: "Cancel")
        guard model.ask(a) else { return false }
        EnvSecrets.Approvals.approve(root, vaults: Set(refs.map(\.vault)))
        return true
    }

    /// Reads the keys' 1Password references with op and writes the values into .env. A problem in plain words, or nil.
    /// Only after `confirmFill`.
    nonisolated static func fillFromOnePassword(_ dir: String, keys: [String], root: String) -> String? {
        let refs = EnvSecrets.unfilled(dir).filter { keys.contains($0.key) }
        do {
            let r = try EnvSecrets.fill(dir, references: refs, op: EnvSecrets.OnePassword.locate(), root: root)
            guard !r.failed.isEmpty else { return nil }
            return "couldn't read " + r.failed.map { "\($0.key) (\($0.reason))" }.joined(separator: ", ")
        } catch { return error.localizedDescription }
    }

    /// Runs a fix in a login shell, so the user's PATH (nvm, Herd, Homebrew) applies. The error's last lines when it fails.
    nonisolated static func shell(_ cmd: String, in root: String) -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = Shell.userArgs("cd \(Shell.quote(root)) && \(cmd)")
        p.standardOutput = out; p.standardError = out
        guard (try? p.run()) != nil else { return "couldn't start the shell" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus != 0 else { return nil }
        return String(decoding: data, as: UTF8.self).components(separatedBy: "\n").filter { !$0.isEmpty }.suffix(2).joined(separator: " ")
    }

    private func load() async {
        let r = root
        // What the last look found shows at once (Overview's line ran the same checks); then it's read again.
        if !loaded, let last = Self.last[r] { checks = last; loaded = true }
        checks = await Self.gather(r, model: model, stacks: stacks) { [r] in if r == root { Task { await load() } } }
        loaded = true
    }

    /// Every check for a project, failing ones first, and records how many fail for Overview and Projects. `audited`
    /// runs when a package audit started here finishes, so the caller can check again.
    static func gather(_ r: String, model: Model, stacks: StackStore, audited: @escaping @MainActor () -> Void = {}) async -> [Item] {
        if Demo.on { let d = demo(r); model.healthSummary.record(r, d.filter { !$0.check.ok }.count); return d }
        let procs = model.live.snapshot?.procs ?? []
        let stack = stacks.stacks.first { $0.root == r }
        var items = await Task.detached { () -> [Item] in
            // A monorepo's apps each get their own checks (their .env, packages, app key), named after the app.
            var out = ProjectHealth.all(r, parts: stack?.parts ?? []).map { c, folder -> Item in
                guard !folder.isEmpty else { return Item(check: c, action: c.fix.map { .file($0) }) }
                var c = c; c.title = (folder as NSString).lastPathComponent + " · " + c.title
                return Item(check: c, action: c.fix.map { .file($0) }, folder: folder)
            }
            // Databases its .env names, on servers that are running.
            if Module.databases.isOn {
                let uses = ProjectDB.read(r).filter { $0.database != nil }
                if !uses.isEmpty {
                    let servers = DBControl.all(procs: procs).databases
                    for u in uses {
                        let db = u.database!
                        guard let s = servers.first(where: { DatabaseAnalysis.uses(u, $0) }) else {
                            out.append(Item(check: .init(id: "db-" + db, title: "Database \(db)", detail: "No \(u.engine) server on port \(u.port.map(String.init) ?? "?")", ok: false)))
                            continue
                        }
                        guard s.running else {
                            out.append(Item(check: .init(id: "db-" + db, title: "Database \(db)", detail: "\(s.type) on :\(s.port) isn't running", ok: false)))
                            continue
                        }
                        let have = DBProbe.info(s).databases.map(\.name)
                        let ok = have.contains(db)
                        out.append(Item(check: .init(id: "db-" + db, title: "Database \(db)", detail: ok ? "Exists on \(s.type) :\(s.port)" : "Not created on \(s.type) :\(s.port)", ok: ok),
                                        action: ok ? nil : .createDatabase(s, db)))
                    }
                }
            }
            return out
        }.value
        // Ports its stack needs that something else holds.
        for p in stack?.parts ?? [] {
            guard let port = p.port else { continue }
            if case .blocked(let holder) = stacks.state(p, r, procs: procs) {
                items.append(Item(check: .init(id: "port-" + p.name, title: "Port \(String(port))", detail: "\(p.name) needs it; \(holder.label) has it", ok: false), action: .movePort(stack!, p)))
            }
        }
        // The smoke checks an agent saved for it (set_smoke), asked while it runs, as project_health does.
        if let s = stack, let checks = s.smoke, !checks.isEmpty, !Demo.on {
            let ports = Set(s.parts.compactMap(\.port))
            if procs.contains(where: { p in p.listeners.contains { ports.contains($0.port) } }) {
                let routes = model.localDomains.routes
                items += await Task.detached { Smoke.run(checks, routes: routes) }.value.enumerated().map { i, r in
                    Item(check: .init(id: "smoke-\(i)", title: "Answers \(r.check.url)", detail: r.summary, ok: r.ok))
                }
            } else {
                items.append(Item(check: .init(id: "smoke", title: checks.count == 1 ? "1 smoke check" : "\(checks.count) smoke checks",
                                               detail: "Asked once it's running", ok: true)))
            }
        }
        // Background parts its code needs that it was saved without.
        if let s = stack, Module.stacks.isOn {
            let registry = model.registry, taken = model.takenPorts
            items += await Task.detached { StackReview.missing(s, registry: registry, taken: taken) }.value.map { m in
                Item(check: .init(id: "part-" + m.part.name, title: "No " + m.part.name, detail: m.why, ok: false), action: .addPart(m))
            }
        }
        // Its packages: audited in the background, at most every few hours per project.
        if let a = audits[r], Date().timeIntervalSince(a.at) < 6 * 3600 {
            if let audit = a.audit { items.append(packageItem(audit)) }
        } else if !auditing.contains(r) {
            auditing.insert(r)
            items.append(Item(check: .init(id: "packages", title: "Packages", detail: "Checking for known security problems…", ok: true)))
            Task {
                let audit = await Task.detached { PackageAudit.run(r) }.value
                audits[r] = (Date(), audit); auditing.remove(r)
                audited()
            }
        }
        // Addresses the project's .devtop.yaml names, when local domains are set up here.
        if Module.domains.isOn, model.localDomains.installed, let cfg = ProjectConfig.load(r), !cfg.domains.isEmpty, cfg.apps.isEmpty,
           let port = cfg.port ?? stack?.parts.first?.port {
            let have = Set(model.localDomains.routes.map(\.domain))
            let missing = cfg.domains.filter { !have.contains($0) }
            items.append(Item(check: .init(id: "domains", title: "Address" + (cfg.domains.count == 1 ? "" : "es"),
                                           detail: missing.isEmpty ? cfg.domains.joined(separator: ", ") + " set up" : missing.joined(separator: ", ") + " from .devtop.yaml not set up",
                                           ok: missing.isEmpty),
                              action: missing.isEmpty ? nil : .addDomains(missing, port: port, https: cfg.https ?? true)))
        }
        // The same for a project of several apps: each app's own addresses, to the port it has here.
        if Module.domains.isOn, model.localDomains.installed, let cfg = ProjectConfig.load(r), !cfg.apps.isEmpty {
            let have = Set(model.localDomains.routes.map(\.domain))
            for x in cfg.addresses {
                let missing = x.domains.filter { !have.contains($0) }
                guard !missing.isEmpty else { continue }
                items.append(Item(check: .init(id: "domains-" + x.part, title: "Address of \(x.part)", detail: missing.joined(separator: ", ") + " from .devtop.yaml not set up", ok: false),
                                  action: .addDomains(missing, port: stack?.parts.first { $0.name == x.part }?.port ?? x.port, https: x.https)))
            }
        }
        let sorted = items.sorted { (!$0.check.ok ? 0 : 1) < (!$1.check.ok ? 0 : 1) }
        model.healthSummary.record(r, sorted.filter { !$0.check.ok }.count)
        last[r] = sorted
        return sorted
    }

    /// Each project's checks as last gathered, so the Health tab opens on them instead of a spinner.
    @MainActor static var last: [String: [Item]] = [:]
    @MainActor static var audits: [String: (at: Date, audit: PackageAudit?)] = [:]
    @MainActor static var auditing: Set<String> = []
    static func packageItem(_ a: PackageAudit) -> Item {
        Item(check: .init(id: "packages", title: "Packages", detail: a.summary, ok: a.serious == 0, fix: a.fix.map(ProjectHealth.Fix.command)),
             action: a.serious > 0 ? a.fix.map { .file(.command($0)) } : nil)
    }

    static func demo(_ root: String) -> [Item] {
        [Item(check: .init(id: "env", title: ".env", detail: "2 settings from .env.example missing: STRIPE_KEY, MAIL_FROM", ok: false), action: .file(.addKeys(example: ".env.example", keys: ["STRIPE_KEY", "MAIL_FROM"]))),
         Item(check: .init(id: "node", title: "JavaScript packages", detail: "Installed", ok: true)),
         Item(check: .init(id: "packages", title: "Packages", detail: "1 high, 2 moderate in npm audit · 7 outdated", ok: false), action: .file(.command("npm audit fix"))),
         Item(check: .init(id: "db-shop", title: "Database shop", detail: "Exists on PostgreSQL :5432", ok: true)),
         Item(check: .init(id: "version-node", title: "Node version", detail: "22.11.0 matches .nvmrc", ok: true))]
    }
}

extension HealthCard.Action {
    /// Moving a port shows the changes first, so "Set Up Everything" leaves it for the user; so is reading 1Password.
    var needsConfirming: Bool {
        switch self {
        case .addPart: true // what a scheduler runs can change data
        case .movePort, .file(.importSecrets): true // the import needs a passphrase and a choice
        case .file(.fillSecrets): true // the repository chooses what is read from 1Password: always shown and confirmed first
        default: false
        }
    }
}

/// Outdated packages one by one: update within the allowed range, or to the newest release when it's a new major.
struct PackagesSheet: View {
    let root: String
    let packages: [PackageAudit.Outdated]
    @Environment(\.dismiss) private var dismiss
    @State private var working: String?
    @State private var done: [String: String] = [:]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Outdated packages in \((root as NSString).lastPathComponent)").font(.title3.weight(.semibold))
            Text("Updates run in the project folder. A new major version can change how a package works, so read its release notes first.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(packages) { p in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.name).font(.callout.weight(.semibold))
                                Text("\(p.current) → \(p.wanted == p.current ? p.latest : p.wanted)\(p.wanted != p.latest && p.wanted != p.current ? " · newest \(p.latest)" : "")")
                                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                            if p.major { StatusTag("New major", .warning) }
                            Spacer()
                            if let r = done[p.id] { Text(r).font(.caption).foregroundStyle(.secondary) }
                            else if working == p.id { Spinner() }
                            else {
                                if let u = p.page { Button("Releases") { NSWorkspace.shared.open(u) }.linkAction().font(.caption) }
                                if p.wanted != p.current { Button("Update") { update(p, latest: false) }.smallControls().secondaryAction() }
                                if p.latest != p.wanted { Button(p.major ? "Update to \(p.latest)…" : "Update to \(p.latest)") { update(p, latest: true) }.smallControls().secondaryAction() }
                            }
                        }
                        .padding(.vertical, 8)
                        Divider()
                    }
                }
            }.frame(height: 340)
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).primaryAction() }
        }
        .padding(20).frame(width: 600)
    }
    private func update(_ p: PackageAudit.Outdated, latest: Bool) {
        if Demo.on { done[p.id] = "Demo mode"; return }
        if latest && p.major {
            let a = NSAlert(); a.messageText = "Update \(p.name) to \(p.latest)?"
            a.informativeText = "This is a new major version (from \(p.current)). It may need changes in your code; its release notes say what changed."
            a.addButton(withTitle: "Update"); a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        working = p.id
        let cmd = Runtimes.shellPrefix(for: root) + p.command(latest: latest), root = root
        Task {
            let err = await Task.detached { HealthCard.shell(cmd, in: root) }.value
            working = nil
            done[p.id] = err == nil ? "Updated" : "Failed: " + String((err ?? "").suffix(80))
        }
    }
}
