import Foundation

/// How the developer arranges their projects: their own categories, and the order inside each. Kept by folder path, so
/// a project that isn't saved or running just now finds its place again when it is back.
public struct ProjectBoard: Codable, Equatable, Sendable {
    public struct Category: Codable, Equatable, Sendable, Identifiable {
        public var id: String, name: String, roots: [String], folded: Bool?
        public init(id: String = UUID().uuidString, name: String, roots: [String] = []) { self.id = id; self.name = name; self.roots = roots }
    }
    /// One heading on the page. `category` is nil for the projects in none.
    public struct Shelf: Equatable, Sendable {
        public let category: Category?
        /// Every project in it, in order, hidden ones too.
        public let all: [String]
        public let hidden: Set<String>
        public var roots: [String] { all.filter { !hidden.contains($0) } }
    }
    public var categories: [Category] = []
    /// The order of the projects in no category. Empty until one is dragged.
    public var loose: [String] = []
    /// Categories ("" for none) whose order is the developer's own, from the first time a card is dropped there.
    public var sorted: Set<String> = []
    /// Projects kept out of sight. Optional, so a board saved before there was hiding still reads.
    var tucked: Set<String>?
    public init() {}
    public func isHidden(_ root: String) -> Bool { tucked?.contains(root) == true }
    public mutating func hide(_ roots: [String], _ on: Bool = true) {
        let s = on ? (tucked ?? []).union(roots) : (tucked ?? []).subtracting(roots)
        tucked = s.isEmpty ? nil : s
    }

    public func category(of root: String) -> Category? { categories.first { $0.roots.contains(root) } }
    /// `roots` is every project to show, in the order Devtop would give them. A category the developer hasn't sorted
    /// keeps that order; in one they have, a project they haven't placed goes last.
    public func shelves(_ roots: [String]) -> [Shelf] {
        let filed = Set(categories.flatMap(\.roots))
        let shelf = { (c: Category?, l: [String]) in Shelf(category: c, all: l, hidden: Set(l.filter(isHidden))) }
        return categories.map { c in shelf(c, order(roots.filter(Set(c.roots).contains), c.roots, c.id)) }
            + [shelf(nil, order(roots.filter { !filed.contains($0) }, loose, ""))]
    }
    private func order(_ shown: [String], _ mine: [String], _ key: String) -> [String] {
        guard sorted.contains(key) else { return shown }
        let place = Dictionary(mine.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return shown.enumerated().sorted { (place[$0.element] ?? .max, $0.offset) < (place[$1.element] ?? .max, $1.offset) }.map(\.element)
    }

    /// Puts a project in a category (nil for none) without choosing a place in it.
    public mutating func file(_ root: String, in id: String?) {
        for i in categories.indices { categories[i].roots.removeAll { $0 == root } }
        loose.removeAll { $0 == root }
        if let i = categories.firstIndex(where: { $0.id == id }) { categories[i].roots.append(root) } else { loose.append(root) }
    }
    /// Drops a project on another: it takes that one's place, and the others move along. `shown` is the category as
    /// it was on the page, so the first drop keeps everything else where it was. Without a target it goes last.
    public mutating func drop(_ root: String, on target: String?, in id: String?, shown: [String]) {
        guard root != target else { return }
        let key = id ?? ""
        var list = shown
        let to = target.flatMap { list.firstIndex(of: $0) }
        list.removeAll { $0 == root }
        if let to { list.insert(root, at: min(to, list.count)) } else { list.append(root) }
        // Projects not on the page now (hidden by a search, or not running) keep their place after the one before them.
        let before = categories.first { $0.id == id }?.roots ?? (id == nil ? loose : [])
        for (i, r) in before.enumerated() where r != root && !list.contains(r) {
            let anchor = before[..<i].last { list.contains($0) }.flatMap { list.firstIndex(of: $0) }
            list.insert(r, at: anchor.map { $0 + 1 } ?? 0)
        }
        for i in categories.indices { categories[i].roots.removeAll { $0 == root } }
        loose.removeAll { $0 == root }
        if let i = categories.firstIndex(where: { $0.id == id }) { categories[i].roots = list } else { loose = list }
        sorted.insert(key)
    }
    /// First in its own category, when that is sorted by hand.
    public mutating func front(_ root: String) {
        if let i = categories.firstIndex(where: { $0.roots.contains(root) }) {
            categories[i].roots.removeAll { $0 == root }; categories[i].roots.insert(root, at: 0)
        } else { loose.removeAll { $0 == root }; loose.insert(root, at: 0) }
    }
    @discardableResult public mutating func add(_ name: String, with roots: [String] = []) -> Category {
        let c = Category(name: name)
        categories.append(c)
        for r in roots { file(r, in: c.id) }
        return c
    }
    /// Makes exactly these projects the category's: new ones go last, ones left out go to no category, and those that
    /// stay keep their place.
    public mutating func fill(_ id: String, with roots: [String]) {
        guard let c = categories.first(where: { $0.id == id }) else { return }
        for r in c.roots where !roots.contains(r) { file(r, in: nil) }
        for r in roots where !c.roots.contains(r) { file(r, in: id) }
    }
    public mutating func rename(_ id: String, _ name: String) { if let i = categories.firstIndex(where: { $0.id == id }) { categories[i].name = name } }
    /// The category goes; its projects stay, in no category.
    public mutating func delete(_ id: String) {
        guard let i = categories.firstIndex(where: { $0.id == id }) else { return }
        loose += categories[i].roots.filter { !loose.contains($0) }
        categories.remove(at: i); sorted.remove(id)
    }
    public mutating func shift(_ id: String, by n: Int) {
        guard let i = categories.firstIndex(where: { $0.id == id }), categories.indices.contains(i + n) else { return }
        categories.insert(categories.remove(at: i), at: i + n)
    }
    /// Back to Devtop's order: pinned, then running, then by name.
    public mutating func unsort(_ id: String?) { sorted.remove(id ?? "") }
    public func isSorted(_ id: String?) -> Bool { sorted.contains(id ?? "") }
    public mutating func fold(_ id: String) { if let i = categories.firstIndex(where: { $0.id == id }) { categories[i].folded = categories[i].folded == true ? nil : true } }

    /// A project's place over the whole page, for the shorter lists (the menu bar): nil when the developer arranged nothing.
    public func places() -> [String: Int]? {
        guard !sorted.isEmpty else { return nil }
        let all = categories.filter { sorted.contains($0.id) }.flatMap(\.roots) + (sorted.contains("") ? loose : [])
        return Dictionary(all.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
    }
}
