import AppKit
import Engine
import SwiftUI

// The command palette (⌘K, or ⌃⌥Space from any app). Return does the thing most likely wanted: a stopped project
// starts and opens when it's ready, a running one opens. Tab lists everything else a project can do.

struct PaletteItem: Identifiable {
    let id: String, title: String, detail: String, icon: String
    /// The project this row stands for: it gets a logo, its state, and the project keys.
    var root: String? = nil
    var tone: Tone? = nil
    /// What Return does, shown on the chosen row.
    var verb = "Open"
    var group = "Commands"
    /// Shows something in the main window, so the quick panel opens it.
    var main = false
    let run: () -> Void
}

/// How well a row matches what was typed. Pure, so it's easy to test.
enum PaletteRank {
    /// Nil when a word isn't found. Names count for more than details, and the start of a word for more than its middle;
    /// "sw" finds shop-web.
    static func score(_ title: String, _ detail: String, _ text: String) -> Int? {
        let t = title.lowercased(), d = detail.lowercased(), q = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return 0 }
        let parts = t.split { !$0.isLetter && !$0.isNumber }, initials = String(parts.compactMap(\.first))
        var total = t == q ? 100 : t.hasPrefix(q) ? 30 : 0
        for w in q.split(separator: " ") {
            if t.hasPrefix(w) { total += 60 }
            else if parts.contains(where: { $0.hasPrefix(w) }) || t.contains(" " + w) { total += 45 }
            else if t.contains(w) { total += 20 }
            else if w.count >= 2, initials.hasPrefix(w) { total += 35 }
            else if d.contains(w) { total += 8 }
            else { return nil }
        }
        return total
    }
}

/// What was chosen before, so it comes first next time. Kept on this Mac.
enum PaletteUses {
    static func all() -> [String: [Double]] { UserDefaults.standard.dictionary(forKey: "paletteUses") as? [String: [Double]] ?? [:] }
    static func note(_ id: String) {
        // Processes and ports are different every time.
        guard !Demo.on, !["p", "o", "x", "free", "own"].contains(where: { id.hasPrefix($0) }) || id == "pause" else { return }
        var u = all(); u[id] = [(u[id]?.first ?? 0) + 1, Date().timeIntervalSince1970]
        if u.count > 200 { u = Dictionary(uniqueKeysWithValues: u.sorted { ($0.value.last ?? 0) > ($1.value.last ?? 0) }.prefix(150).map { ($0.key, $0.value) }) }
        UserDefaults.standard.set(u, forKey: "paletteUses")
    }
    /// When each project was last chosen.
    static func projects() -> [String: Double] {
        all().reduce(into: [:]) { out, u in if u.key.hasPrefix("j/") { out[String(u.key.dropFirst())] = u.value.last } }
    }
    static func bonus(_ u: [Double]?, now: Date = Date()) -> Int {
        guard let u, u.count == 2 else { return 0 }
        return min(Int(u[0]), 6) * 2 + (now.timeIntervalSince1970 - u[1] < 86400 ? 6 : 0)
    }
}

struct Palette: View {
    @ObservedObject var model: Model
    /// Set when shown in the global quick panel instead of the main window.
    var onClose: (() -> Void)? = nil
    var openMain: (() -> Void)? = nil
    @ObservedObject private var launches = LaunchStore.shared
    @State private var text = ""
    @State private var index = 0
    /// The project whose actions are listed, after Tab.
    @State private var scope: String?
    @FocusState private var focused: Bool
    var body: some View {
        let items = Self.items(model, text, scope: scope), current = items.indices.contains(index) ? items[index] : nil
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let scope {
                    Button { leave() } label: {
                        HStack(spacing: 6) { ProjectLogo(root: scope, side: 20); Text((scope as NSString).lastPathComponent).fontWeight(.semibold); Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.secondary) }
                            .padding(.horizontal, 8).frame(height: Metrics.smallControl + 2).modifier(ControlBox())
                    }.buttonStyle(.plain).help("Back to everything (⌫)")
                } else { Image(systemName: "command").foregroundStyle(.secondary) }
                TextField(scope == nil ? "Start, open or find anything" : "What to do with it", text: $text).textFieldStyle(.plain).font(.title3).focused($focused)
                    .onSubmit { if let current { perform(current) } }
                    .onKeyPress(.downArrow) { index = min(index + 1, max(0, items.count - 1)); return .handled }
                    .onKeyPress(.upArrow) { index = max(0, index - 1); return .handled }
                    .onKeyPress(.tab) { if scope == nil, let r = current?.root { enter(r) }; return .handled }
                    .onKeyPress(.delete) { guard text.isEmpty, scope != nil else { return .ignored }; leave(); return .handled }
                    .onExitCommand { if scope != nil { leave() } else { close() } }
            }.padding(14)
            Divider()
            if items.isEmpty { Text("No matches").foregroundStyle(.secondary).padding(20) }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { n, i in
                            // Headings while browsing; while typing the order is how well each matches.
                            if text.isEmpty, n == 0 || items[n - 1].group != i.group {
                                Text(i.group).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.top, n == 0 ? 2 : 10).padding(.bottom, 2)
                            }
                            row(i, on: n == index).id(i.id)
                        }
                    }.padding(8)
                }.frame(maxHeight: 400).fixedSize(horizontal: false, vertical: true)
                    .onChange(of: index) { if items.indices.contains(index) { proxy.scrollTo(items[index].id) } }
            }
            if let current {
                Divider()
                HStack(spacing: 14) {
                    hint("↩", current.verb)
                    if scope == nil, let r = current.root {
                        hint("⌘↩", "Its page"); if Integrations.editor != nil { hint("⌘E", "Editor") }; hint("⌘L", "Logs"); hint("⇥", "Everything else")
                        Group {
                            Button("") { leaveFor { model.openProject(r) } }.keyboardShortcut(.return, modifiers: .command)
                            Button("") { close(); Integrations.open(r, in: Integrations.editor) }.keyboardShortcut("e", modifiers: .command)
                            Button("") { leaveFor { model.showProjectLogs(r) } }.keyboardShortcut("l", modifiers: .command)
                        }.opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                    }
                    Spacer(minLength: 0)
                    if scope != nil { hint("⌫", "Back") }
                }.padding(.horizontal, 16).padding(.vertical, 9)
            }
        }
        .frame(width: 640).floatingSurface(cornerRadius: 20).shadow(color: .black.opacity(0.18), radius: 24, y: 10)
        .onAppear {
            focused = true
            // In the quick panel the window becomes key just after this; ask again so typing lands in the field.
            DispatchQueue.main.async { focused = true }
            if Demo.on, let s = UserDefaults.standard.string(forKey: "demoPaletteScope") { scope = s }
            // The demo tour types into the palette, one key at a time.
            if let seed = model.paletteSeed {
                model.paletteSeed = nil
                Task { for c in seed { try? await Task.sleep(for: .milliseconds(160)); text.append(c) } }
            }
        }
        .onChange(of: text) { index = 0 }
    }
    private func hint(_ key: String, _ what: String) -> some View { HStack(spacing: 5) { KeyCap(key); Text(what).font(.caption).foregroundStyle(.secondary).lineLimit(1) } }
    private func row(_ i: PaletteItem, on: Bool) -> some View {
        Button { perform(i) } label: {
            HStack(spacing: 10) {
                if let r = i.root { ProjectLogo(root: r, side: 24) }
                else { Image(systemName: i.icon).frame(width: 24).foregroundStyle(i.tone.map { Color(nsColor: $0.color) } ?? (on ? Color.accentColor : .secondary)) }
                Text(i.title).fontWeight(on || i.root != nil ? .semibold : .regular).lineLimit(1).layoutPriority(1)
                if i.root != nil, let t = i.tone { Dot(tone: t) }
                Text(i.detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if on { HStack(spacing: 5) { Text(i.verb).font(.callout).foregroundStyle(Color.accentColor); KeyCap("↩") }.fixedSize() }
            }
            .padding(.horizontal, 10).padding(.vertical, i.root == nil ? 6 : 7)
            .background { if on { SelectionHighlight() } } // the same as the sidebar's current item
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func enter(_ root: String) { scope = root; text = ""; index = 0 }
    private func leave() { scope = nil; text = ""; index = 0 }
    private func close() { if let onClose { onClose() } else { model.palette = false } }
    private func leaveFor(_ go: () -> Void) { close(); openMain?(); go() }
    private func perform(_ i: PaletteItem) {
        close()
        PaletteUses.note(i.id)
        // From the quick panel, anything that changes screen needs the main window.
        if let openMain, i.main { openMain() }
        i.run()
    }

    // MARK: What it offers

    /// Every project, saved ones first: Return starts a stopped one and opens a running one.
    private static func projects(_ m: Model) -> [PaletteItem] {
        let procs = m.live.snapshot?.procs ?? [], saved = Module.stacks.isOn ? m.stacks.stacks : []
        var out = saved.map { s -> PaletteItem in
            let up = m.stacks.isUp(s.root, procs: procs) ?? false, crashed = LaunchStore.crashed(s, m.stacks), url = LaunchStore.url(s, model: m)
            let place = url.map { ($0.host ?? "") + ($0.host == "localhost" ? ":\($0.port ?? 0)" : "") } ?? ""
            let state = crashed.isEmpty ? place : "\(crashed.map(\.name).joined(separator: ", ")) crashed"
            return PaletteItem(id: "j" + s.root, title: s.name, detail: state, icon: "folder", root: s.root, tone: !crashed.isEmpty ? .critical : up ? .good : .neutral,
                               verb: !up ? (url == nil ? "Start" : "Start and open") : url == nil ? "Its page" : "Open", group: "Projects", main: up && url == nil) {
                if !up { LaunchStore.shared.start(s, model: m, open: true) } else if let url { NSWorkspace.shared.open(url) } else { m.openProject(s.root) }
            }
        }
        for u in ProjectUsage.all(procs) where !saved.contains(where: { $0.root == u.root }) {
            let url = Server.all(procs).first { $0.proc.projectRoot == u.root && !DevServer.isService($0.proc) }?.url
            out.append(PaletteItem(id: "j" + u.root, title: u.name, detail: url.map { "\($0.host ?? ""):\($0.port ?? 0)" } ?? "", icon: "folder", root: u.root, tone: .good,
                                   verb: url == nil ? "Its page" : "Open", group: "Projects", main: url == nil) { if let url { NSWorkspace.shared.open(url) } else { m.openProject(u.root) } })
        }
        // Chosen lately first, then running ones.
        let recent = PaletteUses.projects()
        return out.sorted { a, b in
            let k: (PaletteItem) -> (Double, Int, String) = { (-(recent[$0.root ?? ""] ?? 0), $0.tone == .neutral ? 1 : 0, $0.title.lowercased()) }
            return k(a) < k(b)
        }
    }
    /// Everything one project can do. `named` puts its name in each title, for the list of everything.
    private static func actions(_ m: Model, _ root: String, named: Bool) -> [PaletteItem] {
        let name = (root as NSString).lastPathComponent, n = named ? " \(name)" : ""
        let procs = m.live.snapshot?.procs ?? []
        var out: [PaletteItem] = []
        func add(_ key: String, _ title: String, _ detail: String, _ icon: String, _ group: String, verb: String = "Open", main: Bool = false, _ run: @escaping () -> Void) {
            out.append(PaletteItem(id: key + root, title: title, detail: detail, icon: icon, verb: verb, group: group, main: main, run: run))
        }
        if Module.stacks.isOn, let s = m.stacks.stacks.first(where: { $0.root == root }) {
            let up = s.parts.filter { p in switch m.stacks.state(p, root, procs: procs) { case .ours, .elsewhere: true; default: false } }, down = s.parts.filter { p in !up.contains { $0.name == p.name } }
            let names: ([StackPart]) -> String = { $0.map(\.name).joined(separator: ", ") }
            let url = LaunchStore.url(s, model: m)
            for c in LaunchStore.crashed(s, m.stacks) { add("c" + c.name, "Restart \(c.name)" + (named ? " in \(name)" : ""), "It crashed", "arrow.clockwise", "Run", verb: "Restart") { m.stacks.start(s, parts: [c], procs: procs) } }
            if !up.isEmpty {
                if let url { add("u", "Open\(n) in the browser", url.host ?? "", "safari", "Run") { NSWorkspace.shared.open(url) } }
                add("R", "Restart\(n)", names(up), "arrow.clockwise", "Run", verb: "Restart") { LaunchStore.restart(s, model: m) }
            }
            if !down.isEmpty { add("k", !up.isEmpty ? "Start the rest of\(named ? n : " it")" : "Start\(n)", names(down), "play.fill", "Run", verb: "Start") { LaunchStore.shared.start(s, model: m) } }
            if !up.isEmpty { add("K", "Stop\(n)", names(up), "stop.fill", "Run", verb: "Stop") { m.stacks.stop(s, model: m) } }
        }
        add("L", named ? "\(name) logs" : "Logs", "Every part in one place", "doc.text", "Look", main: true) { m.showProjectLogs(root) }
        add("T", named ? "Test \(name)" : "Run its tests", "", "checkmark.seal", "Run", verb: "Run", main: true) {
            m.openProject(root, tab: .tests)
            Task { let t = TestStore.shared; await t.load(root); for p in t.plans[root] ?? [] { t.run(p, root: root) } }
        }
        if Module.git.isOn, let g = m.git.info[root] {
            add("g", "Commit, pull or push\(n)", g.summary, "arrow.triangle.branch", "Look", main: true) { m.openProject(root, tab: .git) }
            if let r = g.remote { add("r", named ? "\(name) repository" : "Open its repository", r.host ?? "", "arrow.up.forward.square", "Open in") { NSWorkspace.shared.open(r) } }
        }
        add("P", named ? "\(name) page" : "Its page", "", "folder", "Look", main: true) { m.openProject(root) }
        add("H", named ? "\(name) health" : "Check its health", "What it needs before it can run", "stethoscope", "Look", main: true) { m.openProject(root, tab: .health) }
        if let e = Integrations.editor { add("e", "Open\(n) in \(e.name)", "", "chevron.left.forwardslash.chevron.right", "Open in") { Integrations.open(root, in: e) } }
        if let t = Integrations.terminal { add("t", "Open\(n) in \(t.name)", "", "terminal", "Open in") { Integrations.open(root, in: t) } }
        add("f", "Open\(n) in Finder", "", "folder", "Open in") { NSWorkspace.shared.open(URL(fileURLWithPath: root)) }
        if !named { add("y", "Copy its path", (root as NSString).abbreviatingWithTildeInPath, "doc.on.doc", "Open in", verb: "Copy") { Format.copy(root) } }
        let order = ["Run": 0, "Look": 1, "Open in": 2]
        return out.enumerated().sorted { (order[$0.element.group] ?? 9, $0.offset) < (order[$1.element.group] ?? 9, $1.offset) }.map(\.element)
    }
    /// What went wrong and can be put right from here.
    private static func urgent(_ m: Model) -> [PaletteItem] {
        guard Module.stacks.isOn else { return [] }
        let procs = m.live.snapshot?.procs ?? []
        var out: [PaletteItem] = []
        for s in m.stacks.stacks {
            for c in LaunchStore.crashed(s, m.stacks) {
                out.append(PaletteItem(id: "c\(c.name)" + s.root, title: "Restart \(c.name) in \(s.name)", detail: "It crashed", icon: "arrow.clockwise", tone: .critical, verb: "Restart", group: "Needs you") { m.stacks.start(s, parts: [c], procs: procs) })
            }
            if let e = m.stacks.errors(s.root) {
                out.append(PaletteItem(id: "E" + s.root, title: "See \(e.count) new \(e.count == 1 ? "error" : "errors") in \(s.name)", detail: e.last, icon: "exclamationmark.octagon", tone: .critical, verb: "Show", group: "Needs you", main: true) { m.showProjectLogs(s.root); m.stacks.clearErrors(s.root) })
            }
        }
        let back = m.stacks.resumable(procs), count = back.reduce(0) { $0 + $1.1.count }
        if count > 0 {
            out.append(PaletteItem(id: "zresume", title: "Pick up where you left off", detail: back.map(\.0.name).joined(separator: ", "), icon: "arrow.clockwise.circle", tone: .info, verb: "Start \(count)", group: "Needs you") {
                for (st, parts) in back { m.stacks.start(st, parts: parts, procs: procs) }; m.stacks.resumeDismissed = true
            })
        }
        return out
    }
    private static func commands(_ m: Model) -> [PaletteItem] {
        let procs = m.live.snapshot?.procs ?? []
        var out: [PaletteItem] = []
        if Module.stacks.isOn {
            out.append(.init(id: "znew", title: "New project", detail: "From any of \(ProjectTemplate.all.count) starters, or a folder you have", icon: "plus.square", verb: "Create", main: true) { m.newProject() })
            for g in m.groups.groups {
                let members = g.roots.compactMap { r in m.stacks.stacks.first { $0.root == r } }
                out.append(.init(id: "zG" + g.name, title: "Start \(g.name)", detail: "Group · " + members.map(\.name).joined(separator: ", "), icon: "square.stack.3d.up", verb: "Start") { for s in members { LaunchStore.shared.start(s, model: m) } })
                out.append(.init(id: "zS" + g.name, title: "Stop \(g.name)", detail: "Group", icon: "stop.circle", verb: "Stop") { for s in members { m.stacks.stop(s, model: m) } })
            }
            // Only what Devtop started, so nothing needs asking about.
            let mine = m.stacks.stacks.map { s in (s, s.parts.filter { if case .ours = m.stacks.state($0, s.root, procs: procs) { true } else { false } }) }.filter { !$0.1.isEmpty }
            if !mine.isEmpty { out.append(.init(id: "zstop", title: "Stop everything Devtop started", detail: mine.map(\.0.name).joined(separator: ", "), icon: "stop.circle", verb: "Stop") { for (s, p) in mine { m.stacks.stop(s, parts: p, model: m) } }) }
        }
        out.append(.init(id: "qdiag", title: "Diagnose: why is my Mac slow?", detail: "10-second check", icon: "stethoscope", verb: "Check", main: true) { m.diagnoseSheet = true })
        if Module.domains.isOn {
            let d = m.localDomains
            if !d.installed { out.append(.init(id: "sSetup", title: "Set up local domains with HTTPS", detail: "Domains", icon: "lock.shield", verb: "Set up", main: true) { m.show(.domains); d.setUp() }) }
            else if d.trust != .trusted { out.append(.init(id: "sTrust", title: "Trust Devtop's certificate authority", detail: "HTTPS", icon: "lock.shield", verb: "Trust", main: true) { d.trustAuthority() }) }
        }
        out.append(.init(id: "pause", title: m.paused ? "Resume updates" : "Pause updates", detail: "", icon: m.paused ? "play" : "pause", verb: m.paused ? "Resume" : "Pause") { m.paused.toggle() })
        out.append(.init(id: "sGuide", title: "Open the setup guide", detail: "Projects, features, addresses and agents, step by step", icon: "list.number", main: true) { m.showSetup() })
        return out
    }
    /// Too many to browse; found by typing.
    private static func typed(_ m: Model) -> [PaletteItem] {
        let procs = m.live.snapshot?.procs ?? []
        var out: [PaletteItem] = []
        let roots = (Module.stacks.isOn ? m.stacks.stacks.map(\.root) : []) + ProjectUsage.all(procs).map(\.root)
        var seen = Set<String>()
        for r in roots where seen.insert(r).inserted { out += actions(m, r, named: true) }
        for s in Server.all(procs) where DevServer.matches(s.proc) {
            let n = m.docker.container(s)?.name ?? s.proc.project ?? s.proc.label
            if !DevServer.isService(s.proc), let u = s.url { out.append(.init(id: "o" + s.id, title: "Open \(n) :\(s.port)", detail: s.proc.label, icon: "safari") { NSWorkspace.shared.open(u) }) }
            if !DevServer.isContainerHost(s.proc) || m.docker.container(s) != nil { out.append(.init(id: "x" + s.id, title: "Stop \(n) :\(s.port)", detail: s.proc.label, icon: "stop.circle", verb: "Stop") { m.stopServer(s) }) }
        }
        if Module.domains.isOn {
            let d = m.localDomains
            for r in d.routes where r.enabled {
                out.append(.init(id: "d" + r.id, title: "Open \(r.sampleHost)", detail: d.url(r), icon: "link") { if let u = URL(string: d.url(r)) { NSWorkspace.shared.open(u) } })
                out.append(.init(id: "sT" + r.id, title: "Test \(r.domain)", detail: "Domain", icon: "stethoscope", verb: "Test", main: true) { m.show(.domains); d.runTest(r.domain) })
            }
        }
        for a in Integrations.others + Integrations.database { out.append(.init(id: "a" + a.bundle, title: "Open \(a.name)", detail: "App", icon: "app") { Integrations.launch(a) }) }
        return out
    }

    static func items(_ m: Model, _ text: String, scope: String? = nil) -> [PaletteItem] {
        let typing = !text.trimmingCharacters(in: .whitespaces).isEmpty
        if let scope {
            let all = actions(m, scope, named: false)
            return typing ? ranked(all, text) : all
        }
        // "3000", ":3000" or "who 3000": what is on that port.
        let procs = m.live.snapshot?.procs ?? []
        let digits = text.lowercased().replacingOccurrences(of: "who", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " :"))
        if let port = UInt16(digits) {
            let on = procs.filter { $0.listeners.contains { $0.port == port } }
            var hits = on.map { p in PaletteItem(id: "p\(p.pid)", title: ":\(port) is \(p.label)", detail: "PID \(p.pid)\(p.project.map { " · \($0)" } ?? "") · \(Format.memory(p.memory))", icon: "network", verb: "Details", main: true) { m.inspect(p.key) } }
            if on.isEmpty { hits.append(.init(id: "free\(port)", title: ":\(port) is free", detail: m.registry?.owner(port).map { "Registered to \($0)" } ?? "Not registered", icon: "checkmark.circle", verb: "Close") {}) }
            else {
                // Finding a port is often about getting it back.
                for s in Server.all(procs) where s.port == port && (!DevServer.isContainerHost(s.proc) || m.docker.container(s) != nil) {
                    hits.append(.init(id: "x" + s.id, title: "Stop what's on :\(port)", detail: s.proc.label, icon: "stop.circle", verb: "Stop") { m.stopServer(s) })
                }
                if let o = m.registry?.owner(port) { hits.append(.init(id: "own\(port)", title: "Registered to \(o)", detail: m.registryFromStacks ? "Devtop's port list" : "PORTS.md", icon: "tag", verb: "Close") {}) }
            }
            return hits
        }
        // Screens in the sidebar's order; the process tree, a view of Processes, after them.
        let screens = (Section.sidebar + [.tree]).filter(\.shown).map { s in PaletteItem(id: "s" + s.rawValue, title: s.rawValue, detail: "", icon: s.icon, verb: "Go", group: "Go to", main: true) { m.show(s) } }
        // Screens that became part of another are still found by their old name.
        let merged = [Section.docker, .brew].compactMap { s in s.mergedInto.flatMap { into in s.module?.isOn == true && into.shown ? PaletteItem(id: "s" + s.rawValue, title: s.rawValue, detail: "In \(into.rawValue)", icon: s.icon, verb: "Go", group: "Go to", main: true) { m.show(into) } : nil } }
        guard typing else { return urgent(m) + projects(m).prefix(7) + commands(m) + screens } // the rest of the projects by typing
        var out = ranked(projects(m) + commands(m) + screens + merged + typed(m), text)
        let q = Query(text)
        for p in procs.filter(q.matches).sorted(by: { ($0.cpu ?? 0) > ($1.cpu ?? 0) }).prefix(8) {
            out.append(.init(id: "p\(p.pid)", title: p.label, detail: "PID \(p.pid)\(p.project.map { " · \($0)" } ?? "")", icon: "gearshape", verb: "Details", main: true) { m.inspect(p.key) })
        }
        return out
    }
    /// Best match first; what was chosen before wins between equals, and a project before what can be done with it.
    private static func ranked(_ l: [PaletteItem], _ text: String) -> [PaletteItem] {
        let uses = PaletteUses.all()
        return l.enumerated().compactMap { n, i in PaletteRank.score(i.title, i.detail, text).map { (i, $0 + PaletteUses.bonus(uses[i.id]) + (i.root == nil ? 0 : 25), n) } }
            .sorted { ($1.1, $0.2) < ($0.1, $1.2) }.prefix(40).map(\.0)
    }
}
