import AppKit
import Engine
import SwiftUI
import UniformTypeIdentifiers

/// Opens the browser on a database.
struct DBBrowseRequest: Identifiable {
    let id = UUID()
    let server: DBServer
    let database: String
}

/// A look inside a database without leaving Devtop: its tables, their rows (filtered and sorted), and queries that read.
/// Changing data stays with the app or a full client; nothing here can write.
struct DatabaseBrowser: View {
    let request: DBBrowseRequest
    @Environment(\.dismiss) private var dismiss
    @State private var database: String
    /// The server's other databases, to switch to from here.
    @State private var databases: [String] = []
    init(request: DBBrowseRequest) { self.request = request; _database = State(initialValue: request.database) }
    private enum Mode: Hashable { case rows, query }
    @State private var mode = Mode.rows
    @State private var tables: [DBBrowser.Table] = []
    @State private var tableSearch = ""
    @State private var table: DBBrowser.Table?
    @State private var filter = ""
    @State private var applied = ""
    @State private var sort: (index: Int, ascending: Bool)?
    /// Each load's number: a result arriving after a newer request started is dropped.
    @State private var generation = 0
    @State private var offset = 0
    @State private var total: Int?
    @State private var sql = ""
    @State private var result: DBBrowser.Result?
    @State private var problem: String?
    @State private var loading = false
    @State private var took: Double?
    private var s: DBServer { request.server }

    var body: some View {
        SheetFrame(title: database, symbol: "tablecells",
                   subtitle: [s.type, s.version].filter { !$0.isEmpty }.joined(separator: " ") + " on port \(s.port) · read only") {
            HStack(alignment: .top, spacing: 14) {
                tableList.frame(width: 230)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Segments([Mode.rows, .query], selection: $mode, width: 72) { $0 == .rows ? "Rows" : "Query" }
                        if mode == .rows {
                            TextInput("Filter, as a WHERE condition: status = 'paid'", text: $filter, monospaced: true) { applyFilter() }
                                .help("Anything that can follow WHERE. Press Return to apply; clear it to see every row.")
                        } else { Spacer() }
                    }
                    if mode == .query { queryBox }
                    resultArea
                    footer
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(minHeight: 460)
        } footer: {
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
        }
        .frame(minWidth: 980, idealWidth: 1100, minHeight: 620, idealHeight: 700)
        .task { await loadTables() }
        .task {
            let s = self.s
            let names = await Task.detached { DBProbe.info(s).databases.map(\.name) }.value.filter { !DBBrowser.isSystem($0, engine: s.engine) }
            databases = names.contains(database) ? names.sorted { $0.localizedStandardCompare($1) == .orderedAscending } : []
        }
        .onChange(of: mode) { _, m in
            sort = nil; generation += 1 // a sort or load from the other mode doesn't carry over
            if m == .rows { Task { await loadRows() } } else { result = nil; problem = nil; took = nil; loading = false }
        }
    }

    // MARK: Tables

    private var tableList: some View {
        let shown = tableSearch.isEmpty ? tables : tables.filter { $0.id.localizedCaseInsensitiveContains(tableSearch) }
        return VStack(alignment: .leading, spacing: 8) {
            if databases.count > 1 {
                MenuPicker(options: databases, selection: Binding(get: { database }, set: { open($0) })) { $0 }
                    .help("The database to look at").accessibilityLabel("Database")
            }
            SearchInput("Tables", text: $tableSearch)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { t in
                        HoverRow(selected: t == table, last: t == shown.last, action: { pick(t) }) {
                            Text(t.id).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 6)
                            if let n = t.rows { Text(n.formatted(.number.notation(.compactName))).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                        }
                        .help(t.rows.map { "\(t.id) · about \($0.formatted()) rows (the server's estimate)" } ?? t.id)
                    }
                    if tables.isEmpty && !loading && problem == nil { Text("No tables in \(database).").foregroundStyle(.secondary).padding(Metrics.cardPadding) }
                }
            }
            .contentPanel(cornerRadius: Metrics.radius)
        }
    }

    private func open(_ name: String) {
        guard name != database else { return }
        database = name; generation += 1 // whatever the last database was still loading is dropped
        tables = []; tableSearch = ""; table = nil; result = nil; problem = nil; total = nil; took = nil; sort = nil; sql = ""; filter = ""; applied = ""; offset = 0
        Task { await loadTables() }
    }

    private func pick(_ t: DBBrowser.Table) {
        table = t; offset = 0; sort = nil; total = nil; filter = ""; applied = ""
        if mode == .query { sql = "SELECT * FROM \(DBBrowser.qualified(s, t)) LIMIT 100" }
        Task { await loadRows() }
    }

    // MARK: Query

    private var queryBox: some View {
        VStack(alignment: .trailing, spacing: 6) {
            TextEditor(text: $sql).font(.body.monospaced()).scrollContentBackground(.hidden)
                .padding(6).frame(height: 110).modifier(ControlBox())
            HStack {
                Text("One statement that reads: SELECT, WITH, SHOW or EXPLAIN.").font(.caption).foregroundStyle(.secondary)
                    .help("The connection is read only on the server too, so nothing can be changed from here, even by mistake.")
                Spacer()
                Button(loading ? "Running…" : "Run") { Task { await runQuery() } }.primaryAction()
                    .keyboardShortcut(.return, modifiers: .command).disabled(loading || sql.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Run the query (⌘↩)")
            }
        }
    }

    // MARK: Results

    @ViewBuilder private var resultArea: some View {
        Group {
            if let problem {
                Notice(symbol: "exclamationmark.triangle", tone: .critical, title: mode == .query ? "The query didn't run" : "Couldn't read it", text: problem)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if let result, !result.columns.isEmpty {
                DataGrid(result: result, sortIndex: sort?.index, ascending: sort?.ascending ?? true) { i in
                    let asc = sort?.index == i ? !(sort?.ascending ?? true) : true
                    sort = (i, asc)
                    if mode == .rows {
                        offset = 0
                        Task { await loadRows() }
                    } else {
                        // A query's result is sorted here; its own ORDER BY is untouched.
                        if i < result.columns.count {
                            self.result?.rows.sort { a, b in
                                let x = a[i] ?? "", y = b[i] ?? ""
                                let o = Double(x).flatMap { dx in Double(y).map { dx < $0 } } ?? (x.localizedStandardCompare(y) == .orderedAscending)
                                return asc ? o : !o
                            }
                        }
                    }
                }
                .contentPanel(cornerRadius: Metrics.radius)
            } else if loading {
                Loading(text: "Reading \(table?.name ?? database)…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Empty(title: mode == .rows ? (table == nil ? "Pick a table" : "No rows") : "Run a query", icon: "tablecells",
                      text: mode == .rows ? (table == nil ? "Its rows show here, 500 at a time." : applied.isEmpty ? "This table is empty." : "No rows match the filter.") : "Its result shows here.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let r = result, problem == nil {
                Text(summary(r)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer()
            if mode == .rows, let r = result, table != nil {
                Button { offset = max(0, offset - DBBrowser.limit); Task { await loadRows() } } label: { Image(systemName: "chevron.left") }
                    .secondaryAction().disabled(offset == 0 || loading).help("Previous \(DBBrowser.limit) rows")
                Button { offset += DBBrowser.limit; Task { await loadRows() } } label: { Image(systemName: "chevron.right") }
                    .secondaryAction().disabled(r.rows.count < DBBrowser.limit || loading).help("Next \(DBBrowser.limit) rows")
            }
            if let r = result, !r.columns.isEmpty, problem == nil {
                ActionButton("Copy CSV", symbol: "doc.on.doc") { Format.copy(r.csv()) }.help("Copy these rows as CSV, with a header line")
                ActionButton("Save CSV…", symbol: "square.and.arrow.down") { save(r) }
            }
        }
        .controlSize(.small)
    }

    private func summary(_ r: DBBrowser.Result) -> String {
        var parts: [String] = []
        if mode == .rows, !r.rows.isEmpty {
            parts.append("Rows \((offset + 1).formatted())–\((offset + r.rows.count).formatted())" + (total.map { " of \($0.formatted())" } ?? ""))
        } else {
            parts.append("\(r.rows.count.formatted()) \(r.rows.count == 1 ? "row" : "rows")" + (r.truncated ? " (the first \(DBBrowser.limit))" : ""))
        }
        if let took { parts.append(took < 1 ? "\(Int(took * 1000)) ms" : String(format: "%.1f s", took)) }
        return parts.joined(separator: " · ")
    }

    private func save(_ r: DBBrowser.Result) {
        let p = NSSavePanel()
        p.nameFieldStringValue = (table?.name ?? "query") + ".csv"
        p.allowedContentTypes = [.commaSeparatedText]
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try r.csv().write(to: url, atomically: true, encoding: .utf8) } catch { problem = error.localizedDescription }
    }

    // MARK: Loading

    private func loadTables() async {
        loading = true; defer { loading = false }
        let s = self.s, db = database
        do {
            let found = try await Task.detached { try DBBrowser.tables(s, db) }.value
            guard db == database else { return } // another database was chosen meanwhile
            tables = found
            if table == nil, let first = tables.first { pick(first) }
        } catch { if db == database { problem = error.localizedDescription } }
    }

    private func applyFilter() { applied = filter; offset = 0; total = nil; Task { await loadRows() } }

    private func loadRows() async {
        guard mode == .rows, let t = table else { return }
        generation += 1
        let mine = generation
        loading = true; problem = nil
        // Sorting is by the column's position in the last result, so two columns with one name stay apart.
        let column = sort.flatMap { s in result.flatMap { s.index < $0.columns.count ? $0.columns[s.index] : nil }.map { ($0, s.ascending) } }
        let s = self.s, db = database, f = applied, offset = self.offset, start = Date(), wantTotal = total == nil
        let outcome = await Task.detached { Result { try DBBrowser.rows(s, db, table: t, filter: f, sort: column, offset: offset) } }.value
        let count = wantTotal ? (try? await Task.detached { try DBBrowser.count(s, db, table: t, filter: f) }.value) : nil
        guard mine == generation else { return } // a newer table, page or sort is on its way
        loading = false
        switch outcome {
        case .success(let r): took = Date().timeIntervalSince(start); result = r; if wantTotal { total = count }
        case .failure(let e): result = nil; problem = e.localizedDescription
        }
    }

    private func runQuery() async {
        generation += 1
        let mine = generation
        loading = true; problem = nil; sort = nil
        let s = self.s, db = database, q = sql, start = Date()
        let outcome = await Task.detached { Result { try DBBrowser.query(s, db, q) } }.value
        guard mine == generation else { return }
        loading = false
        switch outcome {
        case .success(let r): took = Date().timeIntervalSince(start); result = r
        case .failure(let e): result = nil; problem = e.localizedDescription
        }
    }
}

/// Rows and columns that come from the database: any number of columns, wide values cut short, NULL shown as NULL.
/// Click a column's title to sort by it; right-click a cell to copy it or its row.
struct DataGrid: NSViewRepresentable {
    let result: DBBrowser.Result
    var sortIndex: Int?
    var ascending = true
    var onSort: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .clear
        table.gridStyleMask = [.solidVerticalGridLineMask]
        table.gridColor = Theme.divider
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.allowsColumnReordering = true
        table.allowsMultipleSelection = true
        table.rowHeight = 22
        table.style = .plain
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        let menu = NSMenu(); menu.delegate = context.coordinator; table.menu = menu
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        context.coordinator.table = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.onSort = onSort
        guard let table = c.table else { return }
        let reshaped = c.result?.columns != result.columns
        c.result = result
        if reshaped {
            for col in table.tableColumns { table.removeTableColumn(col) }
            for (i, name) in result.columns.enumerated() {
                let col = NSTableColumn(identifier: .init("\(i)"))
                col.title = name
                col.headerToolTip = name
                col.width = Self.width(name, values: result.rows.prefix(60).map { i < $0.count ? $0[i] : nil })
                col.minWidth = 40
                table.addTableColumn(col)
            }
        }
        for col in table.tableColumns {
            table.setIndicatorImage(Int(col.identifier.rawValue) == sortIndex ? NSImage(named: ascending ? "NSAscendingSortIndicator" : "NSDescendingSortIndicator") : nil, in: col)
        }
        table.reloadData()
    }

    /// Wide enough for the title and typical values, never wider than 320.
    static func width(_ title: String, values: [String?]) -> CGFloat {
        let font = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .regular)
        let longest = values.map { ($0 ?? "NULL").prefix(60).count }.max() ?? 4
        let chars = CGFloat(max(title.count, longest))
        return min(320, max(60, chars * ("0" as NSString).size(withAttributes: [.font: font]).width + 18))
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        weak var table: NSTableView?
        var result: DBBrowser.Result?
        var onSort: (Int) -> Void = { _ in }
        private let font = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .regular)

        func numberOfRows(in tableView: NSTableView) -> Int { result?.rows.count ?? 0 }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let col = tableColumn, let i = Int(col.identifier.rawValue), let rows = result?.rows, row < rows.count else { return nil }
            let id = NSUserInterfaceItemIdentifier("cell")
            let field = (tableView.makeView(withIdentifier: id, owner: nil) as? NSTextField) ?? {
                let f = NSTextField(labelWithString: ""); f.identifier = id; f.lineBreakMode = .byTruncatingTail; f.font = font
                f.cell?.usesSingleLineMode = true; return f
            }()
            let v = i < rows[row].count ? rows[row][i] : nil
            if let v {
                field.stringValue = v.count > 400 ? String(v.prefix(400)) + "…" : v.replacingOccurrences(of: "\n", with: " ⏎ ")
                field.textColor = .labelColor
                field.toolTip = v.count > 30 ? String(v.prefix(2000)) : nil
            } else {
                field.stringValue = "NULL"; field.textColor = .tertiaryLabelColor; field.toolTip = nil
            }
            return field
        }

        func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) { if let i = Int(tableColumn.identifier.rawValue) { onSort(i) } }

        // Right-click: copy the cell, or the selected rows.
        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let t = table, t.clickedRow >= 0 else { return }
            if t.clickedColumn >= 0 { menu.addItem(withTitle: "Copy Value", action: #selector(copyValue), keyEquivalent: "").target = self }
            let n = t.selectedRowIndexes.contains(t.clickedRow) ? t.selectedRowIndexes.count : 1
            menu.addItem(withTitle: n > 1 ? "Copy \(n) Rows as CSV" : "Copy Row as CSV", action: #selector(copyRows), keyEquivalent: "").target = self
        }
        @objc private func copyValue() {
            guard let t = table, let r = result, t.clickedRow >= 0, t.clickedColumn >= 0,
                  let i = Int(t.tableColumns[t.clickedColumn].identifier.rawValue) else { return }
            Format.copy(r.rows[t.clickedRow][i] ?? "NULL")
        }
        @objc private func copyRows() {
            guard let t = table, let r = result, t.clickedRow >= 0 else { return }
            let idx = t.selectedRowIndexes.contains(t.clickedRow) ? Array(t.selectedRowIndexes) : [t.clickedRow]
            Format.copy(DBBrowser.Result(columns: r.columns, rows: idx.map { r.rows[$0] }).csv())
        }
    }
}
