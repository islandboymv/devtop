import Engine
import SwiftUI

/// The developer's categories and the order of their projects, saved with Devtop's preferences (and so in a backup).
@MainActor final class BoardStore: ObservableObject {
    @Published private(set) var board = ProjectBoard()
    private static let key = "projectBoard"
    init() {
        if Demo.on {
            if UserDefaults.standard.bool(forKey: "demoCategories") { board.add("Client work", with: [Demo.shop, Demo.api]); board.add("Experiments"); if UserDefaults.standard.bool(forKey: "demoHidden") { board.hide([Demo.api]) } }
            return
        }
        if let t = UserDefaults.standard.string(forKey: Self.key), let b = try? JSONDecoder().decode(ProjectBoard.self, from: Data(t.utf8)) { board = b }
    }
    func change(_ c: (inout ProjectBoard) -> Void) {
        var b = board; c(&b)
        guard b != board else { return }
        withAnimation(Motion.content) { board = b }
        guard !Demo.on else { return }
        // Text, so a settings backup can write the home folder as ~/.
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if let d = try? e.encode(b) { UserDefaults.standard.set(String(decoding: d, as: UTF8.self), forKey: Self.key) }
    }
}

/// A category to make (with the projects ticked to begin with), or one to change.
struct CategoryEdit: Identifiable { var id: String?; var name = ""; var roots: [String] = [] }

/// A category's name and its projects, ticked in one list: several at once, without dragging each.
struct CategorySheet: View {
    let edit: CategoryEdit, store: BoardStore
    let projects: [String], stacks: [Stack]
    @State private var name = ""
    @State private var picked: Set<String> = []
    @State private var away: Set<String> = []   // hidden ones
    @State private var find = ""
    @State private var listed: [String] = []
    @FocusState private var naming: Bool
    @Environment(\.dismiss) private var dismiss
    private var clean: String { name.trimmingCharacters(in: .whitespaces) }
    private var taken: Bool { store.board.categories.contains { $0.id != edit.id && $0.name.lowercased() == clean.lowercased() } }
    var body: some View {
        let q = find.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = q.isEmpty ? listed : listed.filter { ($0 as NSString).abbreviatingWithTildeInPath.lowercased().contains(q) }
        let all = !shown.isEmpty && shown.allSatisfy(picked.contains)
        SheetFrame(title: edit.id == nil ? "New Category" : "Edit \(edit.name)", symbol: "square.grid.2x2",
                   subtitle: "A heading on Projects to keep some of them together: a client, a team, things you are trying out.") {
            TextField("Name, such as Client work", text: $name).inputField().focused($naming)
            if taken { Text("There is a category called \(clean) already.").font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)) }
            HStack(spacing: 8) {
                Text("Projects").fontWeight(.semibold)
                Text("\(listed.filter(picked.contains).count) of \(listed.count)").foregroundStyle(.secondary).monospacedDigit()
                Spacer(minLength: 8)
                TextField("Find a project", text: $find).inputField().frame(width: 170)
                Button(all ? "Untick All" : "Tick All") { if all { picked.subtract(shown) } else { picked.formUnion(shown) } }
                    .secondaryAction().disabled(shown.isEmpty).help(q.isEmpty ? "Every project" : "The projects found")
            }.controlSize(.small)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown, id: \.self) { r in row(r, last: r == shown.last) }
                }
            }
            .frame(height: 340)
            .overlay { if shown.isEmpty { Text(listed.isEmpty ? "No projects yet" : "No project matches \(find)").foregroundStyle(.secondary) } }
            .contentPanel(cornerRadius: 10)
        } footer: {
            Button("Cancel") { dismiss() }.secondaryAction().keyboardShortcut(.cancelAction)
            Button(edit.id == nil ? "Create" : "Save") {
                // In the list's order; ones that aren't on the page just now (a folder that is away) stay as they were.
                let roots = listed.filter(picked.contains) + picked.subtracting(listed).sorted()
                store.change { b in
                    if let id = edit.id { b.rename(id, clean); b.fill(id, with: roots) } else { b.add(clean, with: roots) }
                    b.hide(listed, false); b.hide(listed.filter(away.contains))
                }
                dismiss()
            }.primaryAction().keyboardShortcut(.defaultAction).disabled(clean.isEmpty || taken)
        }
        .frame(width: 520)
        .onAppear {
            name = edit.name
            let b = store.board, mine = edit.id.flatMap { id in b.categories.first { $0.id == id }?.roots } ?? []
            picked = Set(mine + edit.roots); away = Set(projects.filter(b.isHidden))
            // This category's first, then the ones in none, then those in another.
            let rank: (String) -> Int = { picked.contains($0) ? 0 : b.category(of: $0) == nil ? 1 : 2 }
            listed = projects.sorted { (rank($0), ($0 as NSString).lastPathComponent.lowercased()) < (rank($1), ($1 as NSString).lastPathComponent.lowercased()) }
            naming = edit.name.isEmpty
        }
    }
    private func row(_ r: String, last: Bool) -> some View {
        let on = picked.contains(r), flip = { if on { picked.remove(r) } else { picked.insert(r) } }
        let other = store.board.category(of: r).flatMap { $0.id == edit.id ? nil : $0 }
        return HoverRow(selected: on, last: last, action: { flip() }) {
            Toggle((r as NSString).lastPathComponent, isOn: Binding(get: { on }, set: { _ in flip() })).toggleStyle(.checkbox).labelsHidden()
            ProjectLogo(root: r, side: 22, stack: stacks.first { $0.root == r })
            Text((r as NSString).lastPathComponent).lineLimit(1)
            Text(((r as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            if let other { Text(on ? "moves from \(other.name)" : "in \(other.name)").font(.caption).foregroundStyle(on ? Color.accentColor : .secondary).lineLimit(1) }
            if on || away.contains(r) {
                let hid = away.contains(r)
                IconButton(hid ? "eye.slash" : "eye", hid ? "Hidden on Projects. Click to show it" : "Hide it on Projects; it stays in the category") { if hid { away.remove(r) } else { away.insert(r) } }
            }
        }
    }
}

/// One category on Projects: its heading with what can be done to it, and its cards, which can be dragged into any
/// order and from one category to another.
struct ProjectShelf<Tile: View, Trailing: View>: View {
    let shelf: ProjectBoard.Shelf
    let alone: Bool      // no categories yet: the heading is just "Your projects"
    let searching: Bool
    let widest: Int      // cards in the fullest category, so every category's cards are the same width
    let store: BoardStore
    let known: Set<String>
    let edit: (CategoryEdit) -> Void
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let tile: (String) -> Tile
    private struct Root: Identifiable { let id: String }
    @State private var over = false
    /// Hidden projects are shown for now, dimmed.
    @State private var peeking = false
    /// A search finds hidden projects too.
    private var shown: [String] { peeking || searching ? shelf.all : shelf.roots }
    var body: some View {
        let c = shelf.category, folded = c?.folded == true && !searching
        VStack(alignment: .leading, spacing: Metrics.inner) {
            HStack(spacing: 8) {
                if let c {
                    Button { store.change { $0.fold(c.id) } } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(folded ? -90 : 0))
                            Text(c.name).font(.headline)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help(folded ? "Show \(c.name)" : "Fold \(c.name)")
                } else { Text(alone ? "Your projects" : "Other projects").font(.headline) }
                Text("\(shelf.roots.count)").foregroundStyle(.secondary).monospacedDigit()
                if !shelf.hidden.isEmpty, !searching {
                    Button { withAnimation(Motion.content) { peeking.toggle() } } label: {
                        Label("\(shelf.hidden.count) hidden", systemImage: peeking ? "eye" : "eye.slash").font(.callout).foregroundStyle(peeking ? Color.accentColor : .secondary).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(peeking ? "Put them out of sight again" : "Show them: \(shelf.all.filter(shelf.hidden.contains).map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))")
                }
                Spacer(minLength: 8)
                trailing
                if let c { Button("Add Projects…") { edit(CategoryEdit(id: c.id, name: c.name)) }.secondaryAction().help("Tick the projects that belong in \(c.name)") }
                if c != nil || store.board.isSorted(nil) || !shelf.hidden.isEmpty { menu(c) }
            }
            .controlSize(.small)
            if !folded {
                if shown.isEmpty {
                    Text(shelf.all.isEmpty ? "Drag projects here, or tick several with Add Projects…" : "Every project here is hidden.").font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 22)
                        .background(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                } else {
                    FillGrid(count: widest, minimum: 320) {
                        InSteps(items: shown.map(Root.init), first: 3, step: 3) { r in
                            DropCard(root: r.id, drop: { drop($0, on: r.id) }) { tile(r.id) }
                                .opacity(shelf.hidden.contains(r.id) ? 0.55 : 1)
                                .accessibilityAction(named: "Move earlier") { step(r.id, -1) }
                                .accessibilityAction(named: "Move later") { step(r.id, 1) }
                        }
                    }
                }
            }
        }
        // Anywhere else in the category: last in it.
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in items.first.map { drop($0, on: nil) } ?? false } isTargeted: { over = $0 }
        .overlay { if over, shown.isEmpty || folded { RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2).padding(-6).allowsHitTesting(false) } }
    }
    /// Text dragged from elsewhere is not a project and is left alone.
    private func drop(_ root: String, on target: String?) -> Bool {
        guard known.contains(root), root != target else { return false }
        store.change { $0.drop(root, on: target, in: shelf.category?.id, shown: shown) }
        return true
    }
    private func step(_ root: String, _ n: Int) {
        guard let i = shown.firstIndex(of: root), shown.indices.contains(i + n) else { return }
        _ = drop(root, on: shown[i + n])
    }
    @ViewBuilder private func menu(_ c: ProjectBoard.Category?) -> some View {
        MoreMenu(help: c.map { "More for \($0.name)" } ?? "Order") {
            if store.board.isSorted(c?.id) { Button("Sort Automatically") { store.change { $0.unsort(c?.id) } }.help("Pinned first, then running, then by name") }
            if !shelf.hidden.isEmpty { Button("Show All Hidden Projects") { store.change { $0.hide(shelf.all, false) } }.help("None in here stays hidden") }
            if let c {
                Button("Edit Category…") { edit(CategoryEdit(id: c.id, name: c.name)) }.help("Its name, and which projects are in it")
                if store.board.categories.first?.id != c.id { Button("Move Up") { store.change { $0.shift(c.id, by: -1) } } }
                if store.board.categories.last?.id != c.id { Button("Move Down") { store.change { $0.shift(c.id, by: 1) } } }
                Divider()
                Button("Delete Category") { store.change { $0.delete(c.id) } }.help("Its projects stay, under Other projects")
            }
        }
    }
}

/// A card that can be picked up, and outlined while another is held over it.
private struct DropCard<C: View>: View {
    let root: String, drop: (String) -> Bool
    @ViewBuilder let content: C
    @State private var over = false
    var body: some View {
        content
            .draggable(root) {
                Label((root as NSString).lastPathComponent, systemImage: "folder.fill").font(.headline)
                    .padding(.horizontal, 14).padding(.vertical, 10).background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            }
            .dropDestination(for: String.self) { items, _ in items.first.map(drop) ?? false } isTargeted: { over = $0 }
            .overlay { if over { RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2).allowsHitTesting(false) } }
    }
}

/// "Move to Category" in a project's menu.
struct CategoryMenu: View {
    let root: String, model: Model
    var body: some View {
        let b = model.board.board, now = b.category(of: root)
        Menu("Move to Category") {
            ForEach(b.categories.filter { $0.id != now?.id }) { c in Button(c.name) { model.board.change { $0.file(root, in: c.id) } } }
            if now != nil { Button("No Category") { model.board.change { $0.file(root, in: nil) } } }
            if !b.categories.isEmpty { Divider() }
            Button("New Category…") { model.categoryRequest = CategoryEdit(roots: [root]) }
        }
    }
}
