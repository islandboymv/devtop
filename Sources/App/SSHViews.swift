import AppKit
import Engine
import SwiftUI

/// A server opened: what needs doing, how it is, what runs on it and what can be brought here.
struct ServerDetail: View {
    let host: SSHHost, model: Model
    let forward: (UInt16?) -> Void
    @ObservedObject private var store = SSHStore.shared
    @ObservedObject private var links = ServerLinks.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let t = store.trouble[host.alias] { trouble(t) }
            else if let h = store.health[host.alias] { health(h) }
            else { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Signing in…").foregroundStyle(.secondary) }.frame(height: 40) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func trouble(_ t: SSHTrouble) -> some View {
        Notice(symbol: "exclamationmark.triangle.fill", tone: t.kind == .changedKey ? .critical : .warning, title: t.title, text: t.text) {
            HStack(spacing: 8) {
                switch t.kind {
                case .newServer, .denied, .other: Button("Connect") { SSHOpen.connect(host) }.help("In \(Integrations.terminal?.name ?? "Terminal"), where ssh can ask you things")
                case .changedKey: Button("I Know Why, Forget the Old One…") { forget() }
                case .tooMany, .noSuchName, .refused: Button("Edit SSH Config") { SSHOpen.config(host.file) }
                case .silent, .noRoute: EmptyView()
                }
                Button("Check Again") { Task { await store.look(host) } }.disabled(store.asking.contains(host.alias))
            }
        }
    }
    private func forget() {
        let n = NSAlert()
        n.messageText = "Forget the old identity of \(host.alias)?"
        n.informativeText = "Do this only when you know the server was reinstalled or replaced. The next time you connect, ssh shows its new identity and asks you to confirm it."
        n.addButton(withTitle: "Forget"); n.addButton(withTitle: "Cancel")
        if model.ask(n) { Task { await store.forget(host) } }
    }

    @ViewBuilder private func health(_ h: ServerHealth) -> some View {
        let findings = h.findings
        VStack(alignment: .leading, spacing: 6) {
            if findings.isEmpty { Label("Everything looks healthy", systemImage: "checkmark.circle.fill").foregroundStyle(Color(nsColor: Tone.good.color)) }
            ForEach(Array(findings.enumerated()), id: \.offset) { _, f in
                Label { Text(f.text) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(nsColor: (f.serious ? Tone.critical : .warning).color)) }
            }
        }
        HStack(alignment: .top, spacing: 24) {
            if h.memoryTotal > 0 {
                let used = h.memoryFree.map { h.memoryTotal - $0 }
                gauge("Memory", used.map { Double($0) / Double(h.memoryTotal) }, used.map { "\(gb($0)) of \(gb(h.memoryTotal))" } ?? gb(h.memoryTotal), warn: 0.85, full: 0.92)
            }
            ForEach(h.disks.prefix(2), id: \.mount) { d in gauge(d.mount == "/" ? "Disk" : d.mount, d.share, "\(gb(d.used)) of \(gb(d.total))", warn: 0.85, full: 0.95) }
            if let l = h.load { gauge("Load", l / Double(h.cores), "\(l.formatted(.number.precision(.fractionLength(0...2)))) on \(h.cores) \(h.cores == 1 ? "core" : "cores")", warn: 1, full: 2) }
        }
        VStack(alignment: .leading, spacing: 8) {
            let soon = h.certificates.first
            line("System", [h.system, h.uptime.map { "up \(span($0))" }, h.updates.map { "\($0) updates" }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).help(h.kernel)
            if let soon { line("Certificates", "\(soon.name) until \(soon.until.formatted(date: .abbreviated, time: .omitted))" + (h.certificates.count > 1 ? " · \(h.certificates.count - 1) later" : ""))
                .help(h.certificates.map { "\($0.name): \($0.until.formatted(date: .abbreviated, time: .omitted))" }.joined(separator: "\n")) }
            let open = h.ports.filter(\.open)
            if !open.isEmpty { line("Open ports", open.prefix(12).map { "\($0.port)" }.joined(separator: "  ")).help(open.map { "\($0.port)" + ($0.program.map { " \($0)" } ?? "") }.joined(separator: "\n")) }
            let services = h.services
            if !services.isEmpty {
                label("Bring here") {
                    ForEach(services, id: \.port) { s in
                        ActionButton(s.name, symbol: "arrow.left.arrow.right") { forward(s.port) }.controlSize(.small).help("Reach its \(s.name) as a port on this Mac, through ssh")
                    }
                }
            }
            if !h.failed.isEmpty {
                label("Failed") { ForEach(h.failed.prefix(4), id: \.self) { f in ActionButton(f, symbol: "text.alignleft") { SSHOpen.service(host, f) }.controlSize(.small).help("Shows its log in your terminal") } }
            }
        }
        if !h.containers.isEmpty {
            VStack(spacing: 0) {
                ForEach(h.containers.prefix(12)) { c in
                    HStack(spacing: 10) {
                        Dot(tone: c.bad ? .critical : c.state == "running" ? .good : .neutral)
                        Text(c.name).fontWeight(.medium).lineLimit(1)
                        Text(c.image).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(c.status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        ActionButton("Logs", symbol: "text.alignleft") { SSHOpen.container(host, c.name) }.controlSize(.small).help("Follows its log in your terminal")
                    }.padding(.horizontal, 10).padding(.vertical, 6)
                    if c.id != h.containers.prefix(12).last?.id { RowDivider() }
                }
                if h.containers.count > 12 { Text("and \(h.containers.count - 12) more").font(.caption).foregroundStyle(.secondary).padding(.vertical, 6) }
            }.modifier(ControlBox())
        }
        HStack(spacing: 8) {
            ForEach(links.projects(on: host.alias), id: \.self) { r in
                ActionButton((r as NSString).lastPathComponent, symbol: "folder") { model.openProject(r) }.help("Opens the project that is deployed here")
            }
            ActionButton("Check Again", symbol: "arrow.clockwise") { Task { await store.look(host) } }.disabled(store.asking.contains(host.alias))
            Text("Checked \(h.at.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.tertiary)
        }.controlSize(.small)
    }
    private func gauge(_ title: String, _ share: Double?, _ text: String, warn: Double, full: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            FillBar(fraction: share ?? 0, color: (share ?? 0) >= full ? Tone.critical.color : (share ?? 0) >= warn ? Tone.warning.color : Tone.good.color).frame(height: 5)
            Text(text).font(.callout).monospacedDigit().lineLimit(1)
        }.frame(maxWidth: 260, alignment: .leading)
    }
    private func line(_ title: String, _ text: String) -> some View { label(title) { Text(text).font(.callout).lineLimit(1).textSelection(.enabled) } }
    private func label(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 8) { Text(title).font(.callout).foregroundStyle(.secondary).frame(width: 90, alignment: .leading); content(); Spacer(minLength: 0) }
    }
    private func gb(_ v: Int64) -> String { let g = Double(v) / Double(1 << 30); return g >= 10 ? "\(Int(g.rounded())) GB" : g >= 1 ? String(format: "%.1f GB", g) : "\(v >> 20) MB" }
    private func span(_ t: TimeInterval) -> String { let d = Int(t / 86400), h = Int(t / 3600); return d > 0 ? "\(d) \(d == 1 ? "day" : "days")" : h > 0 ? "\(h) \(h == 1 ? "hour" : "hours")" : "\(max(1, Int(t / 60))) min" }
}

/// A server about to be saved, with what is known of it.
struct NewServer: Identifiable { let id = UUID(); var address = "", port: UInt16 = 22 }

/// Gives a server a name in ~/.ssh/config, so `ssh web` works everywhere.
struct AddServerSheet: View {
    let new: NewServer
    let saved: (SSHHost) -> Void
    @ObservedObject private var store = SSHStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = ""
    @State private var user = ""
    @State private var port = "22"
    @State private var key = ""
    @State private var problem: String?
    @State private var saving = false
    private var host: SSHHost? {
        let a = address.trimmingCharacters(in: .whitespaces)
        guard SSHConfig.validAlias(name), !a.isEmpty, let p = UInt16(port), p > 0 else { return nil }
        return SSHHost(alias: name, hostName: a, user: user.isEmpty ? nil : user, port: p == 22 ? nil : p, identity: key.isEmpty ? nil : "~/.ssh/\(key)")
    }
    var body: some View {
        SheetFrame(title: new.address.isEmpty ? "Add a Server" : "Save \(new.address)", symbol: "server.rack", subtitle: "It goes into ~/.ssh/config, so \(Text(verbatim: "ssh \(name.isEmpty ? "name" : name)").font(.callout.monospaced())) works in your terminal and editor too.") {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                field("Name") { TextField("web", text: $name).inputField() }
                field("Address") { TextField("203.0.113.5 or web.example.com", text: $address).inputField() }
                field("User") { TextField("root", text: $user).inputField() }
                field("Port") { TextField("22", text: $port).inputField().frame(width: 90) }
                field("Key") {
                    MenuPicker(options: [""] + store.keys.map(\.name), selection: $key) { $0.isEmpty ? "Whichever works" : $0 }.fixedSize()
                        .help("Left to ssh, it offers your usual keys and the ones your agent holds")
                }
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Color(nsColor: Tone.critical.color)).fixedSize(horizontal: false, vertical: true) }
        } footer: {
            Button("Cancel") { dismiss() }.secondaryAction().keyboardShortcut(.cancelAction)
            Button("Save and Check") { save() }.primaryAction().keyboardShortcut(.defaultAction).disabled(host == nil || saving)
        }
        .frame(width: 480)
        .onAppear {
            address = new.address; port = "\(new.port)"
            if !SSHKnown.isNumeric(new.address), let first = new.address.split(separator: ".").first { name = String(first) }
            // The name you sign in with on your other servers is the likeliest here.
            let users = Dictionary(grouping: store.hosts.compactMap(\.user), by: { $0 })
            user = users.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key ?? "root"
        }
    }
    private func field(_ t: String, @ViewBuilder _ c: () -> some View) -> some View {
        GridRow { Text(t).foregroundStyle(.secondary); c() }
    }
    private func save() {
        guard let host else { return }
        saving = true
        Task {
            problem = await store.save(host); saving = false
            if problem == nil { saved(host); dismiss() }
        }
    }
}

/// Your keys: what each opens, and putting one on a server.
struct SSHKeysCard: View {
    let model: Model
    @ObservedObject private var store = SSHStore.shared
    var body: some View {
        SectionCard("Keys", detail: "\(store.keys.count)") {
            VStack(spacing: 0) {
                ForEach(store.keys) { k in
                    let used = k.servers(store.hosts), note = store.keyNotes[k.name]
                    HoverRow(last: k.id == store.keys.last?.id) {
                        Image(systemName: "key").foregroundStyle(.secondary).frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(k.name).fontWeight(.medium)
                            Text([k.type, k.made.map { "made \($0.formatted(.dateTime.month(.abbreviated).year()))" }, k.comment == k.name ? nil : k.comment].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }.help(k.fingerprint)
                        if k.weak { StatusTag("Too weak", .warning).help("Servers are dropping keys like this. Make a new Ed25519 key and put it on your servers.") }
                        Spacer(minLength: 8)
                        if let note { Text(note.text).font(.callout).foregroundStyle(note.tone == .neutral ? .secondary : Color(nsColor: note.tone.color)).lineLimit(1) }
                        else if !used.isEmpty { ForEach(used.prefix(3)) { h in Chip("server.rack", h.alias, .neutral, help: "Your SSH config uses this key for \(h.alias)") } }
                        else if k.usual || k.loaded { Text("Offered everywhere").font(.callout).foregroundStyle(.secondary).help(k.usual ? "ssh tries a key with this name on every server" : "Your ssh-agent holds it, so ssh tries it on every server") }
                        else { Text("No saved server").font(.callout).foregroundStyle(.tertiary).help("No server in your SSH config names this key. It may still be used elsewhere, such as by a deploy workflow.") }
                        HStack(spacing: 6) {
                            ActionButton("Copy Public Key", symbol: "doc.on.doc") {
                                if let t = try? String(contentsOfFile: k.path, encoding: .utf8) { Format.copy(t.trimmingCharacters(in: .whitespacesAndNewlines)) }
                            }.help("For a server or a Git host. Only the public half is read.")
                            MoreMenu {
                                if !store.hosts.isEmpty {
                                    Menu("Try It On") { ForEach(store.hosts) { h in Button(h.alias) { Task { await store.test(k, on: h) } } } }
                                    Menu("Put It On") { ForEach(store.hosts) { h in Button("\(h.alias)…") { install(k, h) } } }
                                }
                                Button("Check for a Passphrase") { Task { await store.passphrase(k) } }
                                Divider()
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: k.path)]) }
                            }
                        }.controlSize(.small)
                    }
                }
            }
        }
    }
    private func install(_ k: SSHKey, _ h: SSHHost) {
        let n = NSAlert()
        n.messageText = "Put \(k.name) on \(h.alias)?"
        n.informativeText = "Anyone with this key can then sign in to \(h.alias) as \(h.user ?? NSUserName()). It runs in your terminal, where the server may ask for your password."
        n.addButton(withTitle: "Put It There"); n.addButton(withTitle: "Cancel")
        if model.ask(n) { SSHOpen.run("ssh-copy-id -i \(Shell.quote(k.path)) -- \(Shell.quote(h.alias))", "key-\(h.alias)") }
    }
}

/// On a project's page: the server it is deployed to. Offered when a workflow signs in to one, and otherwise out of the way.
struct ProjectServerCard: View {
    let root: String, model: Model
    @ObservedObject var stacks: StackStore
    /// Space under the card, only while there is one.
    var gap: CGFloat = 0
    @ObservedObject private var store = SSHStore.shared
    @ObservedObject private var links = ServerLinks.shared
    @AppStorage("serverHintsHidden") private var hidden = ""
    @State private var hint: DeployServer.Hint?
    @State private var forwarding: SSHScreen.Forwarding?
    @State private var adding: NewServer?
    var body: some View {
        VStack(spacing: 0) { // keeps the task going while there is nothing to show
            if let l = links.links[root] { linked(l).padding(.bottom, gap) }
            else if let hint, !hidden.split(separator: "\n").contains(Substring(root)) { offer(hint).padding(.bottom, gap) }
        }
        .task(id: root) {
            if !store.loaded { store.load() }
            while !store.loaded, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
            let names = store.hosts.flatMap { [$0.address, $0.alias] } + store.known.map(\.address), root = root
            hint = Demo.on ? nil : await Task.detached { DeployServer.hint(root, servers: names) }.value
        }
        .sheet(item: $forwarding) { f in ForwardSheet(host: f.host, want: f.port, inProject: root, model: model, stacks: stacks) }
        .sheet(item: $adding) { n in AddServerSheet(new: n) { h in links.set(root, .init(server: h.alias, folder: hint?.folder)) } }
    }
    private func linked(_ l: ServerLinks.Link) -> some View {
        SectionCard("Server", link: "How it's doing", go: { model.showServer(l.server) }) {
            HoverRow(last: true, action: { model.showServer(l.server) }) {
                Image(systemName: "server.rack").foregroundStyle(.secondary).frame(width: 22)
                if let h = store.host(l.server) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(h.alias).fontWeight(.medium)
                        Text([h.summary, l.folder].compactMap { $0 }.joined(separator: "  ")).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if let w = store.word(h) { StatusTag(w.text, w.tone).help(w.help) }
                    HStack(spacing: 6) {
                        ActionButton("Connect", symbol: "terminal") { SSHOpen.connect(h, folder: l.folder) }.help(l.folder.map { "Opens a terminal there, in \($0)" } ?? "Opens a terminal there")
                        MoreMenu {
                            Menu("Logs") {
                                ForEach(store.health[h.alias]?.containers ?? []) { c in Button(c.name) { SSHOpen.container(h, c.name) } }
                                Button("System Log") { SSHOpen.systemLog(h) }
                            }
                            Button("Forward Its Database…") { forwarding = .init(host: h, port: store.health[h.alias]?.services.first?.port) }
                            Divider()
                            Menu("Change Server") { choices }
                            Button("Remove from Project") { links.set(root, nil) }
                        }
                    }.controlSize(.small)
                } else {
                    Text(store.loaded ? "\(l.server) is no longer in your SSH config" : l.server).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    if store.loaded { MoreMenu { Menu("Change Server") { choices }; Button("Remove from Project") { links.set(root, nil) } }.controlSize(.small) }
                }
            }
        }
    }
    private func offer(_ h: DeployServer.Hint) -> some View {
        let named = h.server.flatMap { s in store.hosts.first { $0.alias == s || $0.address == s } }, seen = h.server.flatMap { s in store.known.first { $0.address == s } }
        return SectionCard("Server") {
            HoverRow(last: true) {
                Image(systemName: "server.rack").foregroundStyle(.secondary).frame(width: 22)
                Text(h.server.map { "\(h.workflow) deploys to \($0)" } ?? "\(h.workflow) deploys to a server. Which one?").lineLimit(2).help("Linked, this page connects to it, shows how it's doing and opens its logs")
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    if let named { Button("Link \(named.alias)") { links.set(root, .init(server: named.alias, folder: h.folder)) }.primaryAction() }
                    else if let seen { Button("Save and Link…") { adding = NewServer(address: seen.address, port: seen.port) }.primaryAction() }
                    else { Menu("Choose Server") { choices }.menuButton() }
                    MoreMenu {
                        if named != nil || seen != nil { Menu("Another Server") { choices } }
                        Button("Don't Ask for This Project") { hidden += (hidden.isEmpty ? "" : "\n") + root }
                    }
                }.controlSize(.small)
            }
        }
    }
    @ViewBuilder private var choices: some View {
        ForEach(store.hosts) { h in Button(h.alias) { links.set(root, .init(server: h.alias, folder: hint?.folder ?? links.links[root]?.folder)) } }
        let seen = store.known.filter { !$0.local }
        if !seen.isEmpty { Menu("Used Before") { ForEach(seen) { k in Button("\(k.id)…") { adding = NewServer(address: k.address, port: k.port) } } } }
        Divider()
        Button("Add Server…") { adding = NewServer() }
    }
}
