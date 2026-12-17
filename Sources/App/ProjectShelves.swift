import Engine
import SwiftUI

/// The developer's categories and the order of their projects, saved with Devtop's preferences (and so in a backup).
@MainActor final class BoardStore: ObservableObject {
    @Published private(set) var board = ProjectBoard()
    private static let key = "projectBoard"
    init() {
        if Demo.on {
            if UserDefaults.standard.bool(forKey: "demoCategories") { board.add("Client work", with: [Demo.shop, Demo.api]); board.add("Experiments") }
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

/// A category to name: a new one (with the projects to put in it), or one to rename.
struct CategoryEdit: Identifiable { var id: String?; var name = ""; var roots: [String] = []; var key: String { id ?? "new" } }

struct CategorySheet: View {
    let edit: CategoryEdit, store: BoardStore
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss
    private var clean: String { name.trimmingCharacters(in: .whitespaces) }
    private var taken: Bool { store.board.categories.contains { $0.id != edit.id && $0.name.lowercased() == clean.lowercased() } }
    var body: some View {
        SheetFrame(title: edit.id == nil ? "New Category" : "Rename \(edit.name)", symbol: "square.grid.2x2",
                   subtitle: edit.id == nil ? "A heading on Projects to keep some of them together: a client, a team, things you are trying out." : nil) {
            TextField("Name, such as Client work", text: $name).inputField()
            if taken { Text("There is a category called \(clean) already.").font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)) }
        } footer: {
            Button("Cancel") { dismiss() }.secondaryAction().keyboardShortcut(.cancelAction)
            Button(edit.id == nil ? "Create" : "Rename") {
                store.change { b in if let id = edit.id { b.rename(id, clean) } else { b.add(clean, with: edit.roots) } }
                dismiss()
            }.primaryAction().keyboardShortcut(.defaultAction).disabled(clean.isEmpty || taken)
        }
        .frame(width: 420)
        .onAppear { name = edit.name }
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
                Spacer(minLength: 8)
                trailing
                if c != nil || store.board.isSorted(nil) { menu(c) }
            }
            .controlSize(.small)
            if !folded {
                if shelf.roots.isEmpty {
                    Text("Drag a project here, or choose Move to Category in its menu.").font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 22)
                        .background(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                } else {
                    FillGrid(count: widest, minimum: 320) {
                        InSteps(items: shelf.roots.map(Root.init), first: 3, step: 3) { r in
                            DropCard(root: r.id, drop: { drop($0, on: r.id) }) { tile(r.id) }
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
        .overlay { if over, shelf.roots.isEmpty || folded { RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2).padding(-6).allowsHitTesting(false) } }
    }
    /// Text dragged from elsewhere is not a project and is left alone.
    private func drop(_ root: String, on target: String?) -> Bool {
        guard known.contains(root), root != target else { return false }
        store.change { $0.drop(root, on: target, in: shelf.category?.id, shown: shelf.roots) }
        return true
    }
    private func step(_ root: String, _ n: Int) {
        guard let i = shelf.roots.firstIndex(of: root), shelf.roots.indices.contains(i + n) else { return }
        _ = drop(root, on: shelf.roots[i + n])
    }
    @ViewBuilder private func menu(_ c: ProjectBoard.Category?) -> some View {
        MoreMenu(help: c.map { "More for \($0.name)" } ?? "Order") {
            if store.board.isSorted(c?.id) { Button("Sort Automatically") { store.change { $0.unsort(c?.id) } }.help("Pinned first, then running, then by name") }
            if let c {
                Button("Rename…") { edit(CategoryEdit(id: c.id, name: c.name)) }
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
