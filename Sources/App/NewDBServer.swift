import AppKit
import Engine
import SwiftUI

/// A new database server of Devtop's own: any engine and version Homebrew has, on a port of its own, with its own data.
/// Installs the version if needed, sets it up with no password (postgres or root), starts it and shows how to connect.
struct NewDBServerSheet: View {
    let model: Model
    let existing: [DBServer]       // every server already here, so the port isn't one of theirs
    var done: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var engine = "postgresql"
    @State private var offers: [String: [OwnServers.Offer]]?
    @State private var formula = ""
    @State private var name = ""
    @State private var named = false   // typed by hand, so a new version doesn't rename it
    @State private var port = ""
    @State private var atLogin = false
    @State private var step: String?
    @State private var problem: String?
    @State private var made: OwnServer?
    @State private var loadFailed = false
    @State private var brew = Brew.installed  // checked again while the sheet waits for Homebrew's installer

    private var offer: OwnServers.Offer? { offers?[engine]?.first { $0.formula == formula } }
    private var engineInfo: OwnServers.Engine { OwnServers.engines.first { $0.id == engine }! }

    var body: some View {
        SheetFrame(title: made == nil ? "New Database Server" : "\(made!.name) Is Running", symbol: "cylinder.split.1x2",
                   subtitle: made == nil ? "Its own port and its own data, next to any other server. Homebrew supplies the program; Devtop sets it up and runs it." : nil) {
            if !brew && !Demo.on { noHomebrew }
            else if let made { ready(made) }
            else { form }
        } footer: {
            if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color(nsColor: Tone.warning.color)).font(.callout).lineLimit(4).frame(maxWidth: .infinity, alignment: .leading) }
            else if let step { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(step).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading) }
            else { Spacer() }
            if made != nil { Button("Done") { dismiss(); done() }.primaryAction().keyboardShortcut(.defaultAction) }
            else {
                Button("Cancel") { dismiss() }.secondaryAction().keyboardShortcut(.cancelAction).disabled(step != nil)
                if brew || Demo.on {
                    Button(offer?.installed == false ? "Install and Start" : "Create and Start") { Task { await create() } }
                        .primaryAction().keyboardShortcut(.defaultAction).disabled(!valid || step != nil)
                }
            }
        }
        .frame(width: 580)
        .settingsPage()
        .task { await load() }
    }

    // MARK: Parts

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(OwnServers.engines) { e in
                    Button { choose(e.id) } label: {
                        VStack(spacing: 6) {
                            if let logo = DatabaseCard.logo(e.id, side: 28) { Image(nsImage: logo).resizable().interpolation(.high).frame(width: 28, height: 28) }
                            Text(e.type).font(.callout.weight(.medium))
                            Text(offers.map { o in o[e.id]?.first.map { "up to \(OwnServers.major($0.version, engine: e.id))" } ?? "not offered" } ?? " ")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 10).contentShape(Rectangle())
                        .background(Color.primary.opacity(engine == e.id ? 0.06 : 0.015), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(engine == e.id ? Color.accentColor.opacity(0.8) : Color(nsColor: Theme.controlBorder), lineWidth: engine == e.id ? 1.5 : 1))
                    }.buttonStyle(.plain)
                }
            }
            Form {
                LabeledContent("Version") {
                    if let list = offers?[engine], !list.isEmpty {
                        MenuPicker(options: list.map(\.formula), selection: Binding(get: { formula }, set: { formula = $0; rename() })) { f in
                            let o = list.first { $0.formula == f }!
                            return "\(engineInfo.type) \(o.version)" + (o.installed ? " · installed" : "") + (o.deprecated ? " · old" : "")
                        }.fixedSize()
                    } else if offers == nil && !loadFailed {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Asking Homebrew…").foregroundStyle(.secondary) }
                    } else { Text(loadFailed ? "Homebrew didn't answer." : "Homebrew has no version of it.").foregroundStyle(.secondary) }
                }
                TextField("Name", text: Binding(get: { name }, set: { if $0 != name { name = $0; named = true } }))
                TextField("Port", text: $port)
                    .help("Free now, not used by another server here and not in your port registry")
                if let warn = portWarning { Text(warn).font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color)) }
                Toggle("Start it when I log in", isOn: $atLogin)
                    .help("Otherwise it starts from here, or with a project whose .env names its port")
                LabeledContent("Signs in as") { Text(engine == "postgresql" ? "postgres, no password" : engine == "redis" ? "no password" : "root, no password").foregroundStyle(.secondary) }
                    .help("Like DBngin and Homebrew: it listens on 127.0.0.1 only, so nothing outside this Mac can reach it")
                if let o = offer, !o.installed {
                    LabeledContent("First") { Text("brew install \(o.formula)").font(.body.monospaced()).foregroundStyle(.secondary) }
                        .help("Homebrew downloads the program once; this can take a few minutes")
                }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden).frame(height: offer?.installed == false ? 300 : 260)
            .disabled(step != nil)
        }
    }

    private func ready(_ s: OwnServer) -> some View {
        let url = s.engine == "postgresql" ? "postgresql://postgres@127.0.0.1:\(s.port)" : s.engine == "redis" ? "redis://127.0.0.1:\(s.port)" : "mysql://root@127.0.0.1:\(s.port)"
        let env = OwnServers.env(s, database: "app")
        return VStack(alignment: .leading, spacing: 10) {
            Text("\(s.type) \(s.version) answers on port \(s.port). Its data is in Devtop's folder, apart from Homebrew's.").foregroundStyle(.secondary)
            copyRow("Connection", url)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("For a project's .env").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Copy") { Format.copy(env) }.controlSize(.small).secondaryAction()
                }
                Text(env).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8).card()
            }
            if s.engine != "redis" { Text("Make the database itself with New Database… on the server's card, or let a project's migrations do it.").font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func copyRow(_ title: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(title).foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
            Text(value).font(.body.monospaced()).textSelection(.enabled).lineLimit(1)
            Spacer()
            Button("Copy") { Format.copy(value) }.controlSize(.small).secondaryAction()
        }
    }

    private var noHomebrew: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Devtop sets up PostgreSQL, MySQL, MariaDB and Redis with the programs Homebrew provides, so they stay up to date with the rest of your tools. Homebrew isn't on this Mac yet.")
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ActionButton("Install Homebrew in Terminal", symbol: "terminal") { Integrations.run(HomebrewSetup.command, in: Integrations.terminal, name: "install-homebrew") }
                ActionButton("About Homebrew", symbol: "safari") { NSWorkspace.shared.open(Brew.site) }
            }.controlSize(.small)
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Homebrew's installer asks for your password and may install Apple's command line tools. This sheet carries on by itself once Homebrew is there.")
            }.font(.caption).foregroundStyle(.secondary)
        }
        .task {
            // Homebrew's installer runs in Terminal; pick it up as soon as it's done.
            while !Task.isCancelled && !Brew.installed { try? await Task.sleep(for: .seconds(3)) }
            guard !Task.isCancelled else { return }
            brew = true
            await load()
        }
    }

    // MARK: Logic

    private var portNumber: UInt16? { UInt16(port.trimmingCharacters(in: .whitespaces)).flatMap { $0 >= 1024 ? $0 : nil } }
    private var taken: Set<UInt16> { Set(existing.map(\.port)).union(OwnServers.load().map(\.port)) }
    private var portWarning: String? {
        guard !port.isEmpty else { return nil }
        guard let p = portNumber else { return "Choose a port from 1024 to 65535." }
        if let s = existing.first(where: { $0.port == p }) { return "\(s.type) (\(s.source.rawValue)) is set to this port." }
        if DevtopPorts.own.contains(p) { return "Devtop uses this port itself." }
        if let o = model.registry?.owner(p) { return "Your port registry gives this port to \(o)." }
        if model.takenPorts.contains(p) && !Demo.on { return "Something is listening on this port now." }
        return nil
    }
    private var valid: Bool { offer != nil && portNumber != nil && portWarning == nil && !name.trimmingCharacters(in: .whitespaces).isEmpty }

    private func choose(_ id: String) {
        engine = id
        let list = offers?[id] ?? []
        formula = (list.first { $0.installed && !$0.deprecated } ?? list.first { !$0.deprecated } ?? list.first)?.formula ?? ""
        rename()
        port = "\(OwnServers.suggestPort(id, taken: taken, registry: model.registry, listening: { model.takenPorts.contains($0) }))"
    }
    private func rename() {
        guard !named else { return }
        name = offer.map { "\(engineInfo.type) \(OwnServers.major($0.version, engine: engine))" } ?? engineInfo.type
    }

    private func load() async {
        if Demo.on {
            offers = ["postgresql": [.init(formula: "postgresql@18", version: "18.1", installed: false, deprecated: false), .init(formula: "postgresql@17", version: "17.6", installed: true, deprecated: false)],
                      "mysql": [.init(formula: "mysql", version: "9.4.0", installed: false, deprecated: false), .init(formula: "mysql@8.4", version: "8.4.6", installed: false, deprecated: false)],
                      "mariadb": [.init(formula: "mariadb", version: "12.0.2", installed: false, deprecated: false)],
                      "redis": [.init(formula: "redis", version: "8.2.1", installed: true, deprecated: false)]]
            choose(engine); return
        }
        guard brew else { return }
        choose(engine) // a port and name while Homebrew answers
        let o = await Task.detached { OwnServers.offers() }.value
        offers = o ?? [:]; loadFailed = o == nil
        choose(engine)
    }

    private func create() async {
        guard let o = offer, let p = portNumber else { return }
        if Demo.on { made = OwnServer(engine: engine, formula: o.formula, version: o.version, name: name, port: p); return }
        problem = nil
        let s = OwnServer(engine: engine, formula: o.formula, version: o.version, name: name.trimmingCharacters(in: .whitespaces), port: p, atLogin: atLogin)
        if !o.installed {
            step = "Installing \(o.formula) with Homebrew… this can take a few minutes."
            let r = await Task.detached { Brew.run(["install", o.formula], timeout: 1800) }.value
            guard let r, r.status == 0 else {
                step = nil; problem = r.map { Brew.failure($0.errors, $0.output) } ?? "Homebrew couldn't be run."; return
            }
        }
        step = "Setting up \(s.type)…"
        if let e = await Task.detached(operation: { OwnServers.initialize(s) }).value { step = nil; problem = e; return }
        OwnServers.save(OwnServers.load().filter { $0.id != s.id } + [s])
        step = "Starting it on port \(p)…"
        let e = await Task.detached { OwnServers.start(s) }.value
        step = nil
        if let e { problem = e + "\nIt's saved: start it again from Services."; done(); return }
        made = s
        model.tick(full: true)
    }
}

/// Getting Homebrew onto a Mac that has none: its official installer, run where the person can see it.
enum HomebrewSetup {
    static let command = #"/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)""#
}
