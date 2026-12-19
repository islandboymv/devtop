import Engine
import SwiftUI

/// Database servers on this Mac, with what each holds: the same list Services shows, for the project page and the setup sheet.
enum DBCatalog {
    static func load(procs: [Proc]) async -> (servers: [DBServer], info: [String: DBInfo]) {
        if Demo.on { return (Demo.databases.map(\.0), Dictionary(uniqueKeysWithValues: Demo.databases.map { ($0.0.id, $0.1) })) }
        guard Module.databases.isOn else { return ([], [:]) }
        let brewOn = Module.brew.isOn
        return await Task.detached {
            let brew = brewOn && Brew.installed ? Brew.services() ?? [] : []
            let servers = DBControl.all(procs: procs, brew: brew).databases
            var info: [String: DBInfo] = [:]
            for s in servers where s.running { info[s.id] = DBProbe.info(s) }
            return (servers, info)
        }.value
    }
    /// Where a project's setting stands against what is on this Mac.
    enum Status: Equatable { case ready(DBServer), missing(DBServer), stopped(DBServer), noServer, noName(DBServer) }
    static func status(_ u: ProjectDB, servers: [DBServer], info: [String: DBInfo]) -> Status {
        let matching = servers.filter { DatabaseAnalysis.uses(u, $0) }
        guard let s = matching.first(where: \.running) ?? matching.first else { return .noServer }
        guard s.running else { return .stopped(s) }
        guard u.engine != "redis" else { return .ready(s) }
        guard let name = u.database, !name.isEmpty else { return .noName(s) }
        // Only call it missing when the list could be read.
        guard let i = info[s.id], i.problem == nil else { return .ready(s) }
        return i.databases.contains { $0.name == name } ? .ready(s) : .missing(s)
    }
}

/// Opens the setup sheet: for a project (its .env can be filled in), or for a server on its own.
struct DBSetupRequest: Identifiable {
    let id = UUID()
    var root: String?
    var server: DBServer?
    var name: String?
}

/// Set up a database in three steps on one sheet: pick a server, name it, create it; then copy its .env lines or add them.
struct DatabaseSetupSheet: View {
    let request: DBSetupRequest
    let model: Model
    @State private var servers: [DBServer] = []
    @State private var info: [String: DBInfo] = [:]
    @State private var serverID = ""
    @State private var name = ""
    @State private var created = false
    @State private var working = false
    @State private var problem: String?
    @State private var applied = false
    @Environment(\.dismiss) private var dismiss

    private var project: String? { request.root.map { ($0 as NSString).lastPathComponent } }
    private var server: DBServer? { servers.first { $0.id == serverID } }
    private var style: DBTools.EnvStyle { request.root.map(DBTools.style) ?? .laravel }
    private var exists: Bool { server.flatMap { info[$0.id] }?.databases.contains { $0.name == name } ?? false }

    var body: some View {
        SheetFrame(title: project.map { "Database for \($0)" } ?? "New Database", symbol: "cylinder") {
            VStack(alignment: .leading, spacing: 14) {
                let usable = servers.filter { ["postgresql", "mysql", "mariadb"].contains($0.engine) }
                if usable.isEmpty {
                    Empty(title: "No database server", icon: "cylinder", text: "Add a PostgreSQL or MySQL server in DBngin (free) or with Homebrew, then come back. Devtop finds it on its own.")
                        .frame(height: 180)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                        GridRow {
                            Text("Server").foregroundStyle(.secondary)
                            MenuPicker(options: usable.map(\.id), selection: $serverID) { id in
                                usable.first { $0.id == id }.map { "\($0.type) \($0.version) · :\($0.port)\($0.running ? "" : " (stopped)")" } ?? ""
                            }.frame(width: 300).disabled(created)
                        }
                        GridRow {
                            Text("Name").foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                TextInput("shop", text: $name, monospaced: true).frame(width: 300).disabled(created)
                                if !name.isEmpty && !DBTools.validName(name) { Text("Letters, digits and _ only").font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)) }
                                else if exists && !created { StatusTag("Already there", .info) }
                            }
                        }
                    }
                    if let s = server, !s.running {
                        Notice(symbol: "pause.circle", tone: .warning, title: "\(s.type) is stopped", text: "Start it to create the database.") {
                            if s.managed { Button("Start \(s.type)") { startServer(s) }.startAction().disabled(working) }
                        }
                    }
                    if let s = server, created || exists {
                        let lines = DBTools.envLines(s, database: name, style: style)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label(created ? "Created \(name)" : "\(name) is ready", systemImage: "checkmark.circle.fill").foregroundStyle(Color(nsColor: Tone.good.color))
                                Spacer()
                                Text(style == .laravel ? "Laravel .env" : "DATABASE_URL").font(.caption).foregroundStyle(.secondary)
                            }
                            Text(lines.joined(separator: "\n")).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                .padding(10).frame(maxWidth: .infinity, alignment: .leading).well()
                            HStack(spacing: 8) {
                                ActionButton("Copy", symbol: "doc.on.doc") { Format.copy(lines.joined(separator: "\n")) }
                                if let root = request.root {
                                    ActionButton(applied ? "Added to .env" : "Add to .env", symbol: applied ? "checkmark" : "square.and.pencil", role: applied ? .normal : .primary) {
                                        do { try DBTools.applyEnv(root: root, lines: lines); applied = true; problem = nil }
                                        catch { problem = "Couldn't write .env: \(error.localizedDescription)" }
                                    }.disabled(applied || Demo.on)
                                    Text("Replaces these keys where they are; Devtop keeps a copy of the old file.").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Color(nsColor: Tone.critical.color)).textSelection(.enabled) }
                }
            }
        } footer: {
            Button(created || applied ? "Done" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
            if !created && !exists {
                Button(working ? "Creating…" : "Create Database") { create() }.primaryAction().keyboardShortcut(.defaultAction)
                    .disabled(working || server?.running != true || !DBTools.validName(name))
            }
        }
        .frame(width: 600)
        .task {
            let r = await DBCatalog.load(procs: model.live.snapshot?.procs ?? [])
            servers = r.servers; info = r.info
            let usable = servers.filter { ["postgresql", "mysql", "mariadb"].contains($0.engine) }
            // The server asked for, else what the project already uses, else a running PostgreSQL, else anything running.
            let wanted = request.root.flatMap { root in ProjectDB.read(root).first { $0.engine != "redis" } }
            serverID = (request.server ?? usable.first { s in wanted.map { DatabaseAnalysis.uses($0, s) } ?? false }
                        ?? usable.first { $0.running && $0.engine == "postgresql" } ?? usable.first(where: \.running) ?? usable.first)?.id ?? ""
            name = request.name ?? wanted?.database ?? project.map { DBTools.suggestedName(project: $0) } ?? ""
        }
    }
    private func create() {
        guard let s = server else { return }
        if Demo.on { created = true; return }
        working = true; problem = nil
        let n = name
        Task {
            let err = await Task.detached { DBTools.create(s, n) }.value
            working = false
            if let err { problem = err } else { created = true }
        }
    }
    private func startServer(_ s: DBServer) {
        guard !Demo.on else { return }
        working = true
        Task {
            let err = await Task.detached { DBControl.start(s) }.value
            let r = await DBCatalog.load(procs: model.live.snapshot?.procs ?? [])
            servers = r.servers; info = r.info; working = false
            if let err { problem = err }
        }
    }
}

/// The project page's database card: is each database it names there and running, with the fix one click away,
/// and backups.
struct ProjectDatabases: View {
    let root: String
    let usage: [ProjectDB]
    let model: Model
    @State private var servers: [DBServer] = []
    @State private var info: [String: DBInfo] = [:]
    @State private var loaded = false
    @State private var working: String?
    @State private var problem: String?
    @State private var note: String?
    @State private var backups: [String: [DBTools.Backup]] = [:]
    @State private var restoring: (ProjectDB, DBServer, DBTools.Backup)?
    @State private var files: [DatabaseFile] = []
    @State private var expected: String?
    @State private var usesOne = true

    var body: some View {
        SectionCard("Database", detail: loaded ? nil : "Checking…") {
            VStack(alignment: .leading, spacing: 0) {
                if usage.isEmpty, !files.isEmpty {
                    ForEach(Array(files.enumerated()), id: \.offset) { i, f in
                        if i > 0 { RowDivider() }
                        HStack(spacing: 10) {
                            Image(systemName: "cylinder").foregroundStyle(.secondary).frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("SQLite").fontWeight(.medium)
                                Text(f.name).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            if f.exists {
                                Text(ByteCountFormatter.string(fromByteCount: f.bytes, countStyle: .file)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                SquareIconButton("folder", "Show in Finder") {
                                    let full = f.path.hasPrefix("/") ? f.path : (f.folder.isEmpty ? root : root + "/" + f.folder) + "/" + f.path
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: full)])
                                }
                            } else {
                                StatusTag("No file yet", .warning).help("The settings name this file, but it isn't there. Running the app's migrations creates it.")
                            }
                        }.padding(.horizontal, Metrics.cardPadding).padding(.vertical, 12)
                    }
                } else if usage.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(expected.map { "Its settings don't name a database yet. It expects \($0)." } ?? (usesOne ? "Its settings don't name a database." : "Its code doesn't use a database.")).font(.callout).foregroundStyle(.secondary)
                        // SQLite needs no server: the app's migrations create its file.
                        if expected == nil, !usesOne {
                            EmptyView()
                        } else if expected?.hasPrefix("SQLite") == true {
                            Text("Copy the example to .env and run the app's migrations; they create the file.").font(.caption).foregroundStyle(.secondary)
                        } else {
                            ActionButton("Set Up a Database…", symbol: "plus") { model.dbSetup = DBSetupRequest(root: root) }.smallControls()
                        }
                    }.padding(.horizontal, Metrics.cardPadding).padding(.vertical, 12)
                }
                ForEach(Array(usage.enumerated()), id: \.offset) { i, u in
                    if i > 0 { RowDivider() }
                    row(u).padding(.horizontal, Metrics.cardPadding).padding(.vertical, 12)
                }
                if let note { Label(note, systemImage: "checkmark.circle").font(.caption).foregroundStyle(Color(nsColor: Tone.good.color)).padding(.horizontal, Metrics.cardPadding).padding(.bottom, 12) }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)).textSelection(.enabled).padding(.horizontal, Metrics.cardPadding).padding(.bottom, 12) }
            }
        }
        .task(id: usage.map(\.engine).joined() + root) { await reload() }
        .confirmationDialog(restoring.map { "Replace everything in \($0.0.database ?? "") with the backup from \($0.2.date.formatted(date: .abbreviated, time: .shortened))?" } ?? "",
                            isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }), presenting: restoring) { r in
            Button("Restore", role: .destructive) { restore(r.0, r.1, r.2) }
        } message: { _ in Text("A copy of what's there now is saved first, so you can go back.") }
    }

    /// What a backup was taken for, from its note.
    static func label(_ b: DBTools.Backup) -> String {
        guard let n = DBTools.note(of: b) else { return "" }
        if n.hasPrefix("branch-") { return " · as it was on " + n.dropFirst(7) }
        return [ "before-restore": " · before a restore", "before-migrate": " · before a migration"][n] ?? " · " + n
    }

    @ViewBuilder private func row(_ u: ProjectDB) -> some View {
        let status = loaded ? DBCatalog.status(u, servers: servers, info: info) : nil
        let title = [DatabaseAnalysis.engineName(u.engine), u.database].compactMap { $0 }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let logo = DatabaseCard.logo(u.engine, side: 20) { Image(nsImage: logo).resizable().frame(width: 20, height: 20) }
                // The engine and the database's name on two lines, so a long name isn't cut in a narrow column.
                VStack(alignment: .leading, spacing: 1) {
                    Text(DatabaseAnalysis.engineName(u.engine)).fontWeight(.medium).lineLimit(1)
                    if let d = u.database { Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(title) }
                }.layoutPriority(1)
                if let p = u.port { PortTag(port: p) }
                Spacer(minLength: 6)
                switch status {
                case .ready: StatusTag("Ready", .good)
                case .missing: StatusTag("Missing", .critical)
                case .stopped: StatusTag("Server stopped", .warning)
                case .noServer: StatusTag("No server", .critical)
                case .noName: StatusTag("No name in .env", .warning)
                case nil: EmptyView()
                }
            }
            switch status {
            case .missing(let s)?:
                Text("\(s.type) on :\(String(s.port)) is running, but has no database called \(u.database ?? ""). The app will fail to connect until it exists.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ActionButton(working == key(u) ? "Creating…" : "Create \(u.database ?? "")", symbol: "plus", role: .primary) { create(u, s) }
                    .smallControls().disabled(working != nil)
            case .stopped(let s)?:
                Text("\(s.type) on :\(String(s.port)) is stopped, so the app can't connect.").font(.caption).foregroundStyle(.secondary)
                if s.managed {
                    ActionButton(working == key(u) ? "Starting…" : "Start \(s.type)", symbol: "play.fill", role: .start) { start(u, s) }.smallControls().disabled(working != nil)
                }
            case .noServer?:
                Text("Nothing on this Mac serves \(DatabaseAnalysis.engineName(u.engine)) on :\(u.port.map { String($0) } ?? "?"). Set one up, or point .env at a server you have.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if u.engine != "redis" { ActionButton("Set Up a Database…", symbol: "wrench.and.screwdriver") { model.dbSetup = DBSetupRequest(root: root, name: u.database) }.smallControls() }
            case .ready(let s)? where u.engine != "redis" && u.database != nil:
                let db = u.database ?? "", list = backups[key(u)] ?? []
                HStack(spacing: 6) {
                    if DBBrowser.supports(s) {
                        ActionButton("Browse", symbol: "tablecells") { model.dbBrowse = DBBrowseRequest(server: s, database: db) }
                            .help("Look at \(db)'s tables and rows, and run queries that read")
                    }
                    ActionButton(working == key(u) ? "Backing Up…" : "Back Up", symbol: "arrow.down.doc") { backup(u, s) }.disabled(working != nil)
                    Menu {
                        if list.isEmpty { Text("No backups yet") }
                        ForEach(list.prefix(10)) { b in
                            Button("\(b.date.formatted(date: .abbreviated, time: .shortened)) · \(Format.memory(b.bytes))\(Self.label(b))") { restoring = (u, s, b) }
                        }
                        if !list.isEmpty { Divider(); Button("Show Backups in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: list[0].path)]) } }
                    } label: { Label("Restore", systemImage: "arrow.uturn.backward") }.menuButton().fixedSize().disabled(working != nil)
                    MoreMenu(help: "More") {
                        Button("Copy .env Lines") { Format.copy(DBTools.envLines(s, database: db, style: DBTools.style(root: root)).joined(separator: "\n")) }
                        Button("Show on Services") { model.show(.databases, query: db) }
                    }
                }.smallControls()
                if let last = list.first { Text("Last backup \(last.date.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary) }
            default: EmptyView()
            }
        }
    }

    private func key(_ u: ProjectDB) -> String { "\(u.engine)|\(u.port ?? 0)|\(u.database ?? "")" }
    private func reload() async {
        if usage.isEmpty, !Demo.on {
            let root = root
            (files, expected, usesOne) = await Task.detached { (DatabaseFile.find(root), ProjectDB.expected(root), ProjectDB.used(root)) }.value
        }
        let r = await DBCatalog.load(procs: model.live.snapshot?.procs ?? [])
        servers = r.servers; info = r.info; loaded = true
        var b: [String: [DBTools.Backup]] = [:]
        for u in usage { if case .ready(let s) = DBCatalog.status(u, servers: servers, info: info), let db = u.database { b[key(u)] = Demo.on ? Demo.backups(db) : DBTools.backups(s, db) } }
        backups = b
    }
    private func run(_ u: ProjectDB, done: String, _ job: @escaping @Sendable () throws -> String?) {
        guard !Demo.on else { note = "Demo mode: nothing is changed."; return }
        working = key(u); problem = nil; note = nil
        Task {
            do { if let err = try await Task.detached(operation: job).value { problem = err } else { note = done } }
            catch { problem = error.localizedDescription }
            working = nil
            await reload()
        }
    }
    private func create(_ u: ProjectDB, _ s: DBServer) { let n = u.database ?? ""; run(u, done: "Created \(n).") { DBTools.create(s, n) } }
    private func start(_ u: ProjectDB, _ s: DBServer) { run(u, done: "\(s.type) started.") { DBControl.start(s) } }
    private func backup(_ u: ProjectDB, _ s: DBServer) {
        let n = u.database ?? ""
        run(u, done: "Backed up \(n).") { _ = try DBTools.backup(s, n); return nil }
    }
    private func restore(_ u: ProjectDB, _ s: DBServer, _ b: DBTools.Backup) {
        let n = u.database ?? ""
        run(u, done: "Restored \(n) from \(b.date.formatted(date: .abbreviated, time: .shortened)).") { try DBTools.restore(s, n, from: b); return nil }
    }
}
