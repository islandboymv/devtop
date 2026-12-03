import AppKit
import Combine
import Engine
import SwiftUI

final class Node: NSObject {
    let id: String
    var proc: Proc?
    var server: Server?
    var project: ProjectUsage?
    var children: [Node] = []
    init(_ id: String) { self.id = id }
    var cpu: Double? { project?.cpu ?? proc?.cpu }
    var memory: UInt64? { project?.memory ?? proc?.memory }
}

/// Draws its own text. With hundreds of cells changing each refresh, text fields and Auto Layout were the largest cost.
final class Cell: NSTableCellView {
    var value = "" { didSet { if value != oldValue { needsDisplay = true } } }
    var icon: NSImage? { didSet { if icon !== oldValue { needsDisplay = true } } }
    var color = NSColor.labelColor { didSet { if color !== oldValue { needsDisplay = true } } }
    var barColor = Theme.cpu
    private let font: NSFont, right: Bool, hasIcon: Bool
    private var fraction = 0.0

    init(id: NSUserInterfaceItemIdentifier, icon: Bool, right: Bool, font: NSFont) {
        self.font = font; self.right = right; hasIcon = icon
        super.init(frame: .zero)
        identifier = id
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { nil }
    override var backgroundStyle: NSView.BackgroundStyle { didSet { if backgroundStyle != oldValue { needsDisplay = true } } }
    override func setFrameSize(_ s: NSSize) { let c = s != frame.size; super.setFrameSize(s); if c { needsDisplay = true } }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    /// fraction 0...1 of the column, in 5% steps.
    func setBar(_ f: Double) {
        let f = (min(1, max(0, f)) * 20).rounded() / 20
        if f != fraction { fraction = f; needsDisplay = true }
    }

    private static let left: NSParagraphStyle = { let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail; return p }()
    private static let rightAligned: NSParagraphStyle = { let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail; p.alignment = .right; return p }()

    override func draw(_ dirty: NSRect) {
        let on = backgroundStyle == .emphasized
        if fraction > 0 {
            let w = max(6, (fraction * bounds.width).rounded())
            let c = fraction > 0.8 ? Theme.critical : barColor
            (on ? NSColor.white : c).withAlphaComponent(on ? 0.22 : 0.2).setFill()
            NSBezierPath(roundedRect: NSRect(x: bounds.width - w, y: (bounds.height - 20) / 2, width: w, height: 20), xRadius: 5, yRadius: 5).fill()
        }
        var x: CGFloat = 2
        if hasIcon {
            if let icon {
                let r = NSRect(x: 2, y: (bounds.height - 18) / 2, width: 18, height: 18)
                if icon.isTemplate {
                    let t = NSImage(size: r.size, flipped: false) { q in
                        let z = icon.size, k = min(q.width / z.width, q.height / z.height, 1)
                        icon.draw(in: NSRect(x: (q.width - z.width * k) / 2, y: (q.height - z.height * k) / 2, width: z.width * k, height: z.height * k))
                        (on ? NSColor.white : NSColor.secondaryLabelColor).set(); q.fill(using: .sourceAtop)
                        return true
                    }
                    t.draw(in: r)
                } else { icon.draw(in: r) }
            }
            x = 28
        }
        guard !value.isEmpty else { return }
        let h = (font.ascender - font.descender).rounded(.up)
        (value as NSString).draw(with: NSRect(x: x, y: ((bounds.height - h) / 2).rounded(), width: max(0, bounds.width - x - 6), height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: [.font: font, .foregroundColor: on ? NSColor.white : color, .paragraphStyle: right ? Self.rightAligned : Self.left])
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { value }
}

final class ActionOutline: NSOutlineView {
    var onDelete: (() -> Void)?
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 51 || e.keyCode == 117 { onDelete?() } else { super.keyDown(with: e) }
    }
}

struct ProcessTable: NSViewRepresentable {
    let model: Model
    let section: Section
    let query: String
    func makeCoordinator() -> TableController { TableController(model) }
    func makeNSView(context: Context) -> NSScrollView { context.coordinator.build() }
    func updateNSView(_ v: NSScrollView, context: Context) { context.coordinator.configure(section, query) }
}

@MainActor final class TableController: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    private let model: Model
    private let outline = ActionOutline()
    private var section: Section?
    private var query = Query(""), queryText = ""
    private var nodes: [String: Node] = [:]
    private var roots: [Node] = []
    private var sub: AnyCancellable?
    private var updating = false
    private var ticks = 0
    private var menuNode: Node?
    private let nameColumn = NSTableColumn(identifier: .init("name"))

    init(_ m: Model) { model = m; super.init(); m.table = self }
    /// What is on screen, for end-to-end tests.
    var visibleRows: [[String]] { (0..<outline.numberOfRows).compactMap { (outline.item(atRow: $0) as? Node).map { n in outline.tableColumns.filter { !$0.isHidden }.map { value($0.identifier.rawValue, n) } } } }
    var view: NSOutlineView { outline }

    func build() -> NSScrollView {
        outline.dataSource = self; outline.delegate = self
        outline.rowHeight = 30
        outline.style = .inset
        outline.rowSizeStyle = .custom
        outline.usesAlternatingRowBackgroundColors = false
        outline.backgroundColor = .clear
        outline.columnAutoresizingStyle = .noColumnAutoresizing
        outline.autoresizesOutlineColumn = false
        outline.target = self; outline.doubleAction = #selector(doubleClick)
        outline.onDelete = { [weak self] in self?.selectedNode.map { self?.stop($0, force: false) } }
        let menu = NSMenu(); menu.delegate = self; menu.autoenablesItems = false
        outline.menu = menu
        let s = NSScrollView()
        s.documentView = outline; s.hasVerticalScroller = true; s.hasHorizontalScroller = true; s.autohidesScrollers = true
        s.drawsBackground = false
        outline.addTableColumn(nameColumn)
        outline.outlineTableColumn = nameColumn
        s.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(fit), name: NSView.frameDidChangeNotification, object: s.contentView)
        sub = model.updates.sink { [weak self] in self?.apply($0) }
        return s
    }

    func configure(_ s: Section, _ q: String) {
        let changed = s != section
        guard changed || q != queryText else { return }
        queryText = q; query = Query(q)
        if changed { section = s; makeColumns() }
        if let x = model.live.snapshot { apply(x, reset: changed, force: true) }
    }

    /// Name takes whatever width the other columns leave.
    @objc private func fit() {
        guard let clip = outline.enclosingScrollView?.contentView, clip.bounds.width > 0 else { return }
        let gap = outline.intercellSpacing.width, total = clip.bounds.width - 40
        func col(_ id: String) -> NSTableColumn? { outline.tableColumns.first { $0.identifier.rawValue == id } }
        // Extra columns appear only when there is room, so a wide window is put to use and a narrow one stays readable.
        let base = outline.tableColumns.filter { !["name", "disk", "command", "user"].contains($0.identifier.rawValue) }.reduce(0) { $0 + $1.width + gap }
        var spare = total - base - 200
        for id in ["command", "disk", "user"] {
            guard let c = col(id) else { continue }
            let need = (id == "command" ? 220 : c.width) + gap
            let show = spare >= need
            if c.isHidden == show { c.isHidden = !show }
            if show { spare -= need }
        }
        let wide = col("command").map { !$0.isHidden } ?? false
        let extra = max(0, spare)
        let name = max(170, 200 + (wide ? min(160, extra * 0.35) : spare))
        if abs(nameColumn.width - name) > 0.5 { nameColumn.width = name }
        if wide, let c = col("command") { let w = 220 + max(0, extra - (name - 200)); if abs(c.width - w) > 0.5 { c.width = w } }
    }

    private func makeColumns() {
        // Clear rows first so the old outline column can be removed safely.
        roots = []; nodes = [:]
        outline.reloadData()
        // NSOutlineView can't drop its outline column, so "name" is created once and kept.
        for c in outline.tableColumns where c !== nameColumn { outline.removeTableColumn(c) }
        let port = section == .ports
        // Built step by step: one long `+` chain is too slow for some Swift compilers to type-check.
        typealias Column = (String, String, CGFloat)
        var spec: [Column] = port ? [("port", "Port", 84)] : []
        spec.append(("name", "Name", 200))
        spec.append(section == .projects ? ("branch", "Branch", 190) : ("project", "Project", 140))
        if port { spec += [("address", "Bound to", 80), ("registered", "Registered to", 110), ("domains", "Domains", 150)] as [Column] } else { spec.append(("ports", "Ports", 80)) }
        spec += [("cpu", "CPU", 72), ("memory", "Memory", 82), ("uptime", "Uptime", 72), ("pid", "PID", 56)] as [Column]
        if !port { spec.append(("user", "User", 90)) }
        spec += [("disk", "Disk", 92), ("command", "Command", 240)] as [Column]
        for (id, title, w) in spec {
            let c = id == "name" ? nameColumn : NSTableColumn(identifier: .init(id))
            c.title = title; c.width = w; c.minWidth = id == "name" ? 160 : 50
            if ["cpu", "memory", "pid", "uptime", "disk"].contains(id) { c.headerCell.alignment = .right }
            c.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: !["cpu", "memory", "disk"].contains(id))
            if c !== nameColumn { outline.addTableColumn(c) }
            else if port { outline.moveColumn(0, toColumn: 1) }
        }
        outline.indentationPerLevel = section == .tree || section == .projects ? 16 : 0
        outline.sortDescriptors = [NSSortDescriptor(key: port ? "port" : "cpu", ascending: port)]
        fit()
    }

    // MARK: Data

    private func node(_ id: String, _ live: inout [String: Node]) -> Node {
        let n = nodes[id] ?? Node(id)
        n.children = []
        live[id] = n
        return n
    }

    /// Numbers update every tick; order and membership change every third, so rows don't jump about and rebuilds stay rare.
    private func apply(_ s: Snapshot, reset: Bool = false, force: Bool = false) {
        guard let section, section.isTable else { return }
        ticks += 1
        if !reset, !force, !model.takeReorder(), ticks % 3 != 0 {
            switch section {
            case .ports: for x in Server.all(s.procs) { if let n = nodes["l" + x.id] { n.proc = x.proc; n.server = x } }
            case .projects: for u in ProjectUsage.all(s.procs.filter(query.matches)) { nodes["g" + u.root]?.project = u }
            default: break
            }
            if section != .ports { for p in s.procs { nodes["p\(p.pid):\(p.key.start)"]?.proc = p } }
            refreshVisible()
            return
        }
        var live: [String: Node] = [:]
        let before = flatten(roots)
        let oldKids = Dictionary(uniqueKeysWithValues: nodes.map { ($0.key, $0.value.children.map(\.id)) })
        func pnode(_ p: Proc) -> Node { let n = node("p\(p.pid):\(p.key.start)", &live); n.proc = p; return n }
        var top: [Node] = []
        switch section {
        case .processes: top = s.procs.lazy.filter(query.matches).map(pnode)
        case .ports:
            top = Server.all(s.procs).filter { query.matches($0.proc) }.map { let n = node("l" + $0.id, &live); n.proc = $0.proc; n.server = $0; return n }
        case .projects:
            top = ProjectUsage.all(s.procs.filter(query.matches)).map { u in
                let n = node("g" + u.root, &live); n.project = u; n.children = sort(u.procs.map(pnode)); return n
            }
        case .tree:
            let by = Dictionary(s.procs.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
            var keep = Set<Int32>()
            for p in s.procs where query.matches(p) {
                var c: Proc? = p
                while let x = c, keep.insert(x.pid).inserted { c = by[x.ppid] }
            }
            let shown = s.procs.filter { keep.contains($0.pid) }
            let made = Dictionary(shown.map { ($0.pid, pnode($0)) }, uniquingKeysWith: { a, _ in a })
            for p in shown {
                guard let n = made[p.pid] else { continue }
                if p.ppid != p.pid, let up = made[p.ppid] { up.children.append(n) } else { top.append(n) }
            }
            for n in made.values { n.children = sort(n.children) }
        default: return
        }
        nodes = live
        roots = sort(top)

        let same = !reset && flatten(roots) == before && live.allSatisfy { oldKids[$0.key] == $0.value.children.map(\.id) }
        if same { refreshVisible(); return }
        let selected = reset ? model.selection.map { k in live.first { $0.value.proc?.key == k }?.key ?? "" } : selectedNode?.id
        updating = true
        outline.reloadData()
        if reset, section == .tree { for r in roots { outline.expandItem(r) } }
        if section == .tree, !query.isEmpty { outline.expandItem(nil, expandChildren: true) }
        if let id = selected, let n = nodes[id] {
            let r = outline.row(forItem: n)
            if reset, r >= 0 { outline.scrollRowToVisible(r) }
            if r >= 0 { outline.selectRowIndexes([r], byExtendingSelection: false) } else { outline.deselectAll(nil) }
        }
        updating = false
        // Switching section with nothing selected there: clear the inspector rather than show a stale process.
        if reset, outline.selectedRow < 0 { DispatchQueue.main.async { [model] in model.select(nil); model.selectProject(nil) } }
    }

    private func flatten(_ n: [Node]) -> [String] { n.map(\.id) }

    private func refreshVisible() {
        let r = outline.rows(in: outline.visibleRect)
        guard r.length > 0 else { return }
        for row in r.location..<(r.location + r.length) {
            guard let n = outline.item(atRow: row) as? Node else { continue }
            for (i, c) in outline.tableColumns.enumerated() {
                if let v = outline.view(atColumn: i, row: row, makeIfNecessary: false) as? Cell { fill(v, c.identifier.rawValue, n) }
            }
        }
    }

    private func sort(_ a: [Node]) -> [Node] {
        guard let d = outline.sortDescriptors.first, let key = d.key else { return a }
        func less(_ x: Node, _ y: Node) -> Int {
            func cmp<T: Comparable>(_ l: T, _ r: T) -> Int { l < r ? -1 : l > r ? 1 : 0 }
            switch key {
            case "cpu": return cmp(x.cpu ?? -1, y.cpu ?? -1)
            case "disk": return cmp((x.proc?.diskRead ?? 0) + (x.proc?.diskWrite ?? 0), (y.proc?.diskRead ?? 0) + (y.proc?.diskWrite ?? 0))
            case "memory": return cmp(x.memory ?? 0, y.memory ?? 0)
            case "pid": return cmp(x.proc?.pid ?? 0, y.proc?.pid ?? 0)
            case "port": return cmp(x.server?.port ?? 0, y.server?.port ?? 0)
            case "uptime": return cmp(y.proc?.key.start ?? 0, x.proc?.key.start ?? 0)
            default: return value(key, x).localizedStandardCompare(value(key, y)).rawValue
            }
        }
        return a.sorted { let c = less($0, $1); return c == 0 ? $0.id < $1.id : d.ascending ? c < 0 : c > 0 }
    }

    private func value(_ col: String, _ n: Node) -> String {
        switch col {
        case "branch": return n.project.flatMap { model.git.info[$0.root]?.summary } ?? ""
        case "disk":
            guard let p = n.proc, let x = p.diskRead, let w = p.diskWrite else { return "" }
            return x + w < 1000 ? "" : Format.rate(x + w)
        case "command": return n.project?.root ?? n.proc?.command ?? ""
        case "port": return n.server.map { ":\($0.port)" } ?? ""
        case "name":
            if let s = n.server, let c = model.docker.container(s) { return "\(c.name)  (Docker)" }
            return n.project.map { "\($0.name)  (\($0.procs.count))" } ?? n.proc?.label ?? ""
        case "project": return n.project == nil ? n.proc?.project ?? "" : ""
        case "address": return n.server.map { $0.exposed ? "Network" : "This Mac" } ?? ""
        case "registered": return n.server.flatMap { model.registry?.owner($0.port) } ?? ""
        case "domains": return n.server.map { model.domains.on($0.port).map(\.name).joined(separator: ", ") } ?? ""
        case "ports":
            let l = n.project?.procs.flatMap(\.listeners) ?? n.proc?.listeners ?? []
            return Set(l.map(\.port)).sorted().map(String.init).joined(separator: ", ")
        case "cpu": return Format.cpu(n.cpu)
        case "memory": return Format.memory(n.memory)
        case "uptime": return n.proc.map { Format.uptime($0.key) } ?? ""
        case "pid": return n.proc.map { String($0.pid) } ?? ""
        case "user": return n.proc.map { Format.user($0.uid) } ?? ""
        default: return ""
        }
    }

    private func fill(_ c: Cell, _ col: String, _ n: Node) {
        c.value = value(col, n)
        switch col {
        case "name":
            c.icon = n.project != nil ? Icons.symbol("folder.fill") : n.proc.map(Icons.icon) ?? Icons.symbol("gearshape")
            c.color = n.proc?.zombie == true ? Theme.memory : .labelColor
            c.toolTip = n.proc?.command ?? n.project?.root
        case "cpu": c.setBar((n.cpu ?? 0) / 100); c.barColor = Theme.cpu
        case "memory": c.setBar(Double(n.memory ?? 0) / 4_294_967_296); c.barColor = Theme.memory
        case "port": c.color = Theme.cpu
        case "address":
            c.color = n.server?.exposed == true ? Theme.memory : .secondaryLabelColor
            c.toolTip = n.server?.addresses.joined(separator: ", ")
        case "registered":
            var conflict = false
            if let s = n.server, let r = model.registry, case .conflict = r.status(s.proc, port: s.port) { conflict = true }
            c.color = conflict ? Theme.critical : .secondaryLabelColor
        case "branch": c.color = n.project.flatMap { model.git.info[$0.root]?.dirty } == true ? Theme.memory : .secondaryLabelColor
        case "command": c.color = .tertiaryLabelColor; c.toolTip = c.value
        case "domains":
            c.color = .linkColor
            c.toolTip = n.server.map { model.domains.on($0.port).map { "\($0.url) · \($0.source)" }.joined(separator: "\n") }
        default: c.color = .secondaryLabelColor
        }
    }

    // MARK: Outline

    func outlineView(_ o: NSOutlineView, numberOfChildrenOfItem i: Any?) -> Int { (i as? Node)?.children.count ?? roots.count }
    func outlineView(_ o: NSOutlineView, child x: Int, ofItem i: Any?) -> Any { (i as? Node)?.children[x] ?? roots[x] }
    func outlineView(_ o: NSOutlineView, isItemExpandable i: Any) -> Bool { !((i as? Node)?.children.isEmpty ?? true) }
    func outlineView(_ o: NSOutlineView, viewFor c: NSTableColumn?, item: Any) -> NSView? {
        guard let c, let n = item as? Node else { return nil }
        let id = c.identifier.rawValue
        let num = ["cpu", "memory", "pid", "uptime", "disk"].contains(id)
        let font: NSFont = id == "port" ? .monospacedDigitSystemFont(ofSize: 13, weight: .semibold) : id == "command" ? .monospacedSystemFont(ofSize: 11, weight: .regular)
            : num || id == "ports" ? .monospacedDigitSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 13)
        let v = o.makeView(withIdentifier: c.identifier, owner: nil) as? Cell ?? Cell(id: c.identifier, icon: id == "name", right: num, font: font)
        fill(v, id, n)
        return v
    }
    func outlineView(_ o: NSOutlineView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        if let s = model.live.snapshot, !roots.isEmpty { apply(s, force: true) }
    }
    func outlineViewSelectionDidChange(_ n: Notification) {
        guard !updating else { return }
        model.select(selectedNode?.proc?.key)
        model.selectProject(selectedNode?.project?.root)
    }
    private var selectedNode: Node? { outline.selectedRow >= 0 ? outline.item(atRow: outline.selectedRow) as? Node : nil }

    @objc private func doubleClick() {
        guard outline.clickedRow >= 0, let n = outline.item(atRow: outline.clickedRow) as? Node else { return }
        if let u = n.server?.url { NSWorkspace.shared.open(u) }
        else if outline.isExpandable(n) { outline.isItemExpanded(n) ? outline.collapseItem(n) : outline.expandItem(n) }
        else { model.inspector = true }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        guard outline.clickedRow >= 0, let n = outline.item(atRow: outline.clickedRow) as? Node else { return }
        menuNode = n
        func add(_ t: String, _ icon: String, _ a: Selector) {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: ""); i.target = self
            i.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil); m.addItem(i)
        }
        if n.server != nil { add("Open in Browser", "safari", #selector(openURL)); add("Copy URL", "link", #selector(copyURL)); add("Domains…", "link.badge.plus", #selector(editDomains)); if n.server?.exposed == true { add("Copy Network URL", "wifi", #selector(copyLAN)) }; m.addItem(.separator()) }
        if n.proc != nil { add("Copy PID", "number", #selector(copyPID)); add("Copy Command", "doc.on.doc", #selector(copyCommand)) }
        if folder(n) != nil { 
            if let e = Integrations.editor { add("Open in \(e.name)", "chevron.left.forwardslash.chevron.right", #selector(openEditor)) }
            if let t = Integrations.terminal { add("Open in \(t.name)", "terminal", #selector(openTerminal)) }
            add("Show in Finder", "folder", #selector(openFolder))
        }
        if n.project != nil { add("Copy Report", "doc.text", #selector(copyReport)) }
        m.addItem(.separator())
        if n.project != nil { add("Stop Project Processes…", "stop.circle", #selector(stopNode)) }
        else {
            add("Stop…", "stop.circle", #selector(stopNode))
            add("Stop with Children…", "stop.circle.fill", #selector(stopTree))
            add("Force Stop…", "xmark.octagon", #selector(forceNode))
        }
    }
    private func folder(_ n: Node) -> String? { n.project?.root ?? n.proc?.projectRoot ?? n.proc.flatMap { $0.cwd.count > 1 ? $0.cwd : nil } }
    private func stop(_ n: Node, force: Bool) {
        if let u = n.project { model.stopProject(u) } else if let s = n.server, DevServer.isContainerHost(s.proc) { model.stopServer(s) } else if let p = n.proc { model.stop([p], what: p.label, force: force) }
    }
    @objc private func openURL() { menuNode?.server?.url.map { _ = NSWorkspace.shared.open($0) } }
    @objc private func copyURL() { menuNode?.server?.url.map { Format.copy($0.absoluteString) } }
    @objc private func editDomains() { if let s = menuNode?.server { model.domainTarget = s } }
    @objc private func copyPID() { menuNode?.proc.map { Format.copy(String($0.pid)) } }
    @objc private func copyCommand() { menuNode?.proc.map { Format.copy($0.command) } }
    @objc private func openFolder() { menuNode.flatMap(folder).map { _ = NSWorkspace.shared.open(URL(fileURLWithPath: $0)) } }
    @objc private func openTerminal() { menuNode.flatMap(folder).map { Integrations.open($0, in: Integrations.terminal) } }
    @objc private func openEditor() { menuNode.flatMap(folder).map { Integrations.open($0, in: Integrations.editor) } }
    @objc private func copyLAN() { if let s = menuNode?.server, let ip = Integrations.lanAddress() { Format.copy("http://\(ip):\(s.port)") } }
    @objc private func copyReport() { if let u = menuNode?.project { Format.copy(Integrations.report(u.name, u.procs, git: model.git.info[u.root])) } }
    @objc private func stopNode() { menuNode.map { stop($0, force: false) } }
    @objc private func forceNode() { menuNode.map { stop($0, force: true) } }
    @objc private func stopTree() { if let n = menuNode { if n.server != nil, let p = n.proc, DevServer.isContainerHost(p) { stop(n, force: false) } else if let p = n.proc { model.stopTree(p) } } }
}
