import Engine
import SwiftUI

/// Projects › New Project: a framework's starter, made by its own generator, then given a fixed port, an address
/// with HTTPS, a database and a `.devtop.yaml`, so it runs in a minute and a teammate gets the same setup.
struct NewProjectSheet: View {
    let model: Model
    @ObservedObject var stacks: StackStore
    var opened: (String) -> Void = { _ in }
    var existing: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @AppStorage("newProjectTemplate") private var templateID = "next"
    @AppStorage("newProjectFolder") private var parent = ""
    @State private var name = ""
    @State private var port = ""
    @State private var domain = true
    @State private var database = "" // a server id, or "" for none
    @State private var start = true
    @State private var servers: [DBServer] = []
    @State private var steps: [Step] = []
    @State private var output: [String] = []
    @State private var running = false
    @State private var done: String?
    @State private var problem: String?
    @AppStorage(Starters.key) private var startersRaw = ""
    @AppStorage("newProjectCustomCreate") private var customCreate = ""
    @AppStorage("newProjectCustomRun") private var customRun = ""
    @State private var allStarters = false
    @State private var choosing = false
    @State private var used: [String: Int] = [:]
    @State private var tools: Set<String>? = Starters.tools

    struct Step: Identifiable { let id: String; let title: String; var state: State = .waiting; enum State { case waiting, working, done, failed, skipped } }
    /// The developer's starters first; the rest under All Starters.
    private var preferred: [ProjectTemplate] { ProjectTemplate.preferred(chosen: Starters.parse(startersRaw), used: used) }
    private var others: [ProjectTemplate] { ProjectTemplate.all.filter { !preferred.contains($0) } }
    private var custom: Bool { templateID == "custom" }
    private var template: ProjectTemplate {
        if custom { return .custom(create: customCreate.trimmingCharacters(in: .whitespaces), run: customRun.trimmingCharacters(in: .whitespaces)) }
        return ProjectTemplate.all.first { $0.id == templateID } ?? preferred.first ?? ProjectTemplate.all[0]
    }
    private var missing: [String] { Starters.missing(template, tools) }
    private var folder: String { parent.isEmpty ? (model.registry?.scope ?? NSHomeDirectory() + "/dev") : parent }
    private var root: String { folder + "/" + name }
    private var domains: Bool { Module.domains.isOn && model.localDomains.installed }
    private var portValue: UInt16? { UInt16(port).flatMap { $0 >= 1024 ? $0 : nil } }
    private var nameProblem: String? {
        if name.isEmpty { return nil }
        if !ProjectTemplate.validName(name) { return "Use lowercase letters, digits and hyphens, starting with a letter." }
        if FileManager.default.fileExists(atPath: root) { return "\((folder as NSString).abbreviatingWithTildeInPath)/\(name) already exists." }
        return nil
    }
    private var portProblem: String? {
        guard let p = portValue else { return port.isEmpty ? nil : "Use a port from 1024 to 65535." }
        if model.takenPorts.contains(p) { return "Something is already listening on \(p)." }
        if let owner = model.registry?.entries[p]?.first?.owner { return "\(p) belongs to \(owner) in your port registry." }
        return nil
    }

    var body: some View {
        SheetFrame(title: "New Project", symbol: "plus.square.on.square") {
            if steps.isEmpty { form } else { progress }
        } footer: {
            if let done {
                Button("Close") { dismiss() }.secondaryAction()
                Button("Open Project") { dismiss(); opened(done) }.primaryAction().keyboardShortcut(.defaultAction)
            } else {
                if steps.isEmpty {
                    Button("Add Existing Folder…") { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { existing() } }.buttonStyle(.link)
                    Spacer()
                }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction().disabled(running)
                Button(running ? "Creating…" : "Create Project") { create() }.primaryAction().keyboardShortcut(.defaultAction)
                    .disabled(running || name.isEmpty || nameProblem != nil || portValue == nil || portProblem != nil || !missing.isEmpty
                              || (custom && (template.create.isEmpty || template.run.isEmpty)))
            }
        }
        .frame(width: 640)
        .sheet(isPresented: $choosing) { StarterChooserSheet(model: model) }
        .task {
            port = String(suggestedPort())
            used = Starters.used(roots: Starters.roots(model))
            if !custom, !preferred.contains(where: { $0.id == templateID }) { allStarters = others.contains { $0.id == templateID } }
            Task { tools = await Starters.checkTools() }
            if Demo.on { servers = []; return }
            let procs = model.live.snapshot?.procs ?? []
            servers = await Task.detached {
                DBControl.all(procs: procs).databases
                    .filter { $0.running && ["postgresql", "mysql", "mariadb"].contains($0.engine) }
            }.value
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            starterGrid(preferred + [nil])
            HStack {
                Button(allStarters ? "Fewer Starters" : "All Starters (\(others.count) more)") { withAnimation(Motion.content) { allStarters.toggle() } }
                    .buttonStyle(.link)
                Spacer()
                Button("Choose Your Starters…") { choosing = true }.buttonStyle(.link)
            }
            .font(.callout)
            if allStarters { starterGrid(others) }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Name").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        TextField("shop", text: $name).inputField()
                        if let p = nameProblem { note(p) }
                    }
                }
                if custom {
                    GridRow {
                        Text("Command").foregroundStyle(.secondary)
                        TextField("npx create-payload-app@latest {name} --yes", text: $customCreate).inputField().font(.system(.body, design: .monospaced))
                    }
                    GridRow {
                        Text("Run with").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            TextField("npm run dev -- --port {port}", text: $customRun).inputField().font(.system(.body, design: .monospaced))
                            Text("The command runs in the folder below, without a terminal, so it must not ask questions. {name} is the new folder and {port} the port.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                GridRow {
                    Text("Folder").foregroundStyle(.secondary)
                    HStack {
                        Text(((folder as NSString).abbreviatingWithTildeInPath) + "/" + (name.isEmpty ? "…" : name)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Choose…") { choose() }.controlSize(.small).secondaryAction()
                    }
                }
                GridRow {
                    Text("Port").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        TextField("4000", text: $port).inputField().frame(width: 90).font(.system(.body, design: .monospaced))
                        if let p = portProblem { note(p) }
                    }
                }
                if domains {
                    GridRow {
                        Text("Address").foregroundStyle(.secondary)
                        Toggle("https://\(name.isEmpty ? "name" : name).test", isOn: $domain)
                    }
                }
                GridRow {
                    Text("Database").foregroundStyle(.secondary)
                    MenuPicker(options: [""] + servers.map(\.id), selection: $database) { id in
                        guard let s = servers.first(where: { $0.id == id }) else { return "None" }
                        return "\(s.type) :\(String(s.port)) · creates \(DBTools.suggestedName(project: name.isEmpty ? "name" : name))"
                    }
                    .disabled(servers.isEmpty)
                    .help(servers.isEmpty ? "Start a PostgreSQL or MySQL server to create a database for it" : "")
                }
                GridRow {
                    Text("")
                    Toggle("Start it when it's ready", isOn: $start)
                }
            }
            if !missing.isEmpty { note("\(template.name) needs \(missing.joined(separator: " and ")), which this Mac doesn't have yet. Install it, then try again.") }
        }
        .font(.callout)
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(steps) { s in
                HStack(spacing: 8) {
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
            if !output.isEmpty {
                ScrollView {
                    Text(output.suffix(12).joined(separator: "\n")).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
                .frame(height: 140).padding(8).well()
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Color(nsColor: Tone.critical.color)).fixedSize(horizontal: false, vertical: true) }
            if let done { Label("\(name) is ready in \((done as NSString).abbreviatingWithTildeInPath).", systemImage: "checkmark.seal.fill").foregroundStyle(Color(nsColor: Tone.good.color)) }
        }
        .font(.callout)
    }

    /// Starter tiles, three to a row; nil is the custom command.
    private func starterGrid(_ list: [ProjectTemplate?]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(list.map { $0 ?? .custom(create: "", run: "") }) { t in
                let gone = Starters.missing(t, tools)
                StarterTile(template: t, on: t.id == templateID,
                            caption: gone.isEmpty ? (t.id == "custom" ? "Any generator, with its port and address set up" : nil) : "Needs \(gone.joined(separator: " and "))",
                            warning: !gone.isEmpty) { templateID = t.id }
            }
        }
    }

    private func note(_ s: String) -> some View { Text(s).font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color)) }
    private func choose() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.prompt = "Choose"
        p.directoryURL = URL(fileURLWithPath: folder)
        if p.runModal() == .OK, let u = p.url { parent = u.standardizedFileURL.path }
    }
    /// The registry's next free port when it keeps one, otherwise the first free port from 4000.
    private func suggestedPort() -> UInt16 {
        let taken = model.takenPorts.union(stacks.stacks.flatMap { $0.parts.compactMap(\.port) })
        let reg = model.registry
        let declared = reg?.declaredNext.map(\.port).filter { !taken.contains($0) } ?? []
        if let p = declared.first(where: { $0 >= 4000 && $0 < 5000 }) ?? declared.first { return p }
        return (4000...4999).first { !taken.contains($0) && reg?.entries[$0] == nil && $0 != 5000 } ?? 4000
    }

    private func set(_ id: String, _ s: Step.State) { if let i = steps.firstIndex(where: { $0.id == id }) { steps[i].state = s } }

    private func create() {
        guard let port = portValue else { return }
        let t = template, name = name, folder = folder, root = root
        let server = servers.first { $0.id == database }
        let host = domains && domain ? name + ".test" : nil
        steps = [Step(id: "make", title: custom ? "Run your command" : "Create \(t.name) project"), Step(id: "port", title: "Fix it to port \(port)")]
            + (server.map { [Step(id: "db", title: "Create database \(DBTools.suggestedName(project: name)) on \($0.type)")] } ?? [])
            + (host.map { [Step(id: "domain", title: "Add https://\($0)")] } ?? [])
            + [Step(id: "save", title: "Save its stack and .devtop.yaml")] + (start ? [Step(id: "start", title: "Start it")] : [])
        running = true; problem = nil
        Task {
            defer { running = false }
            if Demo.on {
                for s in steps { set(s.id, .working); try? await Task.sleep(for: .milliseconds(400)); set(s.id, .done) }
                done = root; return
            }
            // 1. The framework's generator, in a login shell so nvm, Herd and Homebrew are on the PATH.
            set("make", .working)
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let ok = await runStreaming("cd \(Shell.quote(folder)) && \(t.command(name))")
            guard ok, FileManager.default.fileExists(atPath: root) else {
                set("make", .failed)
                problem = ok && custom ? "The command finished but didn't make the folder \(name). Put {name} where the folder name goes." : "The \(t.name) generator didn't finish. Its output is above."
                return
            }
            set("make", .done)
            // 2. A fixed port: the dev script, or the stack command and Laravel's .env.
            set("port", .working)
            _ = t.pinPort(root: root, port: port)
            if t.laravel { try? DBTools.applyEnv(root: root, lines: ["APP_URL=\(host.map { "https://" + $0 } ?? "http://localhost:\(port)")", "SERVER_PORT=\(port)"]) }
            set("port", .done)
            // 3. Its database, and the settings that reach it.
            if let s = server {
                set("db", .working)
                let db = DBTools.suggestedName(project: name)
                let err = await Task.detached { DBTools.create(s, db) }.value
                if let err, !err.lowercased().contains("exists") { set("db", .failed); output.append(err) }
                else {
                    try? DBTools.applyEnv(root: root, lines: DBTools.envLines(s, database: db, style: t.laravel ? .laravel : .url))
                    if t.laravel { _ = await runStreaming("cd \(Shell.quote(root)) && php artisan migrate --force") }
                    set("db", .done)
                }
            }
            // 4. The address, through Devtop's local domains.
            if let host {
                set("domain", .working)
                let err: String? = await withCheckedContinuation { c in model.localDomains.link(project: root, part: "web", port: port, domains: [host], https: true) { c.resume(returning: $0) } }
                set("domain", err == nil ? .done : .failed)
                if let err { output.append(err) }
            }
            // 5. The stack, and the file a teammate's Devtop reads.
            set("save", .working)
            let run = t.runCommand(port)
            try? ProjectTemplate.config(name: name, command: run, port: port, domain: host).write(toFile: root + "/.devtop.yaml", atomically: true, encoding: .utf8)
            let stack = Stack(root: root, parts: [StackPart(name: "web", command: run, port: port)])
            stacks.save(stack)
            set("save", .done)
            if start {
                set("start", .working)
                stacks.start(stack, procs: model.live.snapshot?.procs ?? [])
                set("start", .done)
            }
            done = root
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
