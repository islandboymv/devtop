import Foundation

/// Start order across saved projects: a part's `after` can name a part of another saved project as "project:part"
/// (an app after the identity server another project runs). Starting the app starts that part first when it isn't
/// running, and waits until it is ready.
extension StartOrder {
    /// One part of one saved project.
    public struct Node: Hashable, Sendable {
        public let root: String
        public let part: StackPart
        public init(root: String, part: StackPart) { self.root = root; self.part = part }
        /// The project's name, as list_projects shows it (its folder's name).
        public var project: String { (root as NSString).lastPathComponent }
        /// "root|part", the key the app and the runner keep parts by.
        public var key: String { root + "|" + part.name }
        /// "orchard:auth".
        public var label: String { project + ":" + part.name }
    }

    /// Why an `after` name of another project can't be used.
    public struct Unresolved: Error, Sendable, Equatable {
        public let reason: String
    }

    /// "orchard:auth" → ("orchard", "auth"); nil for a plain part name. Split at the last colon, as a part's name
    /// can't have one, so the project can also be given by its folder ("/Users/x/dev/orchard:auth").
    public static func reference(_ s: String) -> (project: String, part: String)? {
        guard let i = s.lastIndex(of: ":") else { return nil }
        return (s[..<i].trimmingCharacters(in: .whitespaces), s[s.index(after: i)...].trimmingCharacters(in: .whitespaces))
    }

    /// Whether an `after` name names a part of another project.
    public static func isReference(_ s: String) -> Bool { s.contains(":") }

    /// The saved part `ref` ("orchard:auth") names, seen from the project at `root`. The project is the saved one whose
    /// folder name is exactly that (in any case), as list_projects names it, or whose folder is that path.
    public static func resolve(_ ref: String, from root: String, stacks: [Stack]) -> Result<Node, Unresolved> {
        guard let r = reference(ref), !r.project.isEmpty, !r.part.isEmpty else {
            return .failure(Unresolved(reason: "\(ref) isn't a part of another project: write it as project:part, such as shop:api"))
        }
        let path = r.project.hasPrefix("/") || r.project.hasPrefix("~")
            ? URL(fileURLWithPath: (r.project as NSString).expandingTildeInPath).standardizedFileURL.path : nil
        let matches = stacks.filter { $0.root == path || (path == nil && $0.name.lowercased() == r.project.lowercased()) }
        if matches.isEmpty {
            return .failure(Unresolved(reason: "there is no saved project called \(r.project) (saved: \(Set(stacks.map(\.name)).sorted().joined(separator: ", ")))"))
        }
        if matches.count > 1 {
            return .failure(Unresolved(reason: "\(matches.count) saved projects are called \(r.project) (\(matches.map(\.root).sorted().joined(separator: ", "))); "
                + "name the one you mean by its folder, such as \(matches.map(\.root).sorted()[0]):\(r.part)"))
        }
        let st = matches[0]
        if st.root == root { return .failure(Unresolved(reason: "\(r.part) is a part of this project: write it as \(r.part)")) }
        guard let p = st.parts.first(where: { $0.name.lowercased() == r.part.lowercased() }) else {
            return .failure(Unresolved(reason: "\(st.name) has no part called \(r.part) (its parts: \(st.parts.map(\.name).joined(separator: ", ")))"))
        }
        return .success(Node(root: st.root, part: p))
    }

    /// How a part of another project is written in `after`: "orchard:auth", or its folder and part when another saved
    /// project has the same name.
    public static func spelled(_ n: Node, stacks: [Stack]) -> String {
        stacks.filter { $0.name.lowercased() == n.project.lowercased() }.count > 1 ? n.root + ":" + n.part.name : n.label
    }

    /// The parts `n` starts after: parts of its own project by name, and parts of other projects that can be found.
    static func edges(_ n: Node, stacks: [Stack], local: Bool = true) -> [Node] {
        var out: [Node] = []
        for a in n.part.after ?? [] {
            if isReference(a) {
                if case .success(let m) = resolve(a, from: n.root, stacks: stacks) { out.append(m) }
            } else if local, let st = stacks.first(where: { $0.root == n.root }),
                      let p = st.parts.first(where: { $0.name.lowercased() == a.lowercased() && $0.name != n.part.name }) {
                out.append(Node(root: n.root, part: p))
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.key).inserted }
    }

    /// Problems with a project's `after` lists among the saved projects: its own parts' names (see `problem(_:)`), parts of
    /// other projects that can't be found, and parts that wait for each other across projects. `stacks` are the saved
    /// projects; `stack` replaces its saved copy. Nil when they are fine.
    public static func problem(_ stack: Stack, among stacks: [Stack]) -> String? {
        if let why = problem(stack.parts) { return why }
        let all = stacks.filter { $0.root != stack.root } + [stack]
        for p in stack.parts {
            for a in p.after ?? [] where isReference(a) {
                if case .failure(let f) = resolve(a, from: stack.root, stacks: all) { return "\(p.name) can't start after \(a): \(f.reason)." }
            }
        }
        for p in stack.parts {
            if let loop = loop(from: Node(root: stack.root, part: p), stacks: all) {
                return "These parts wait for each other across projects, so none could start: " + (loop + [loop[0]]).map(\.label).joined(separator: " → ") + "."
            }
        }
        return nil
    }

    /// A path from `start` through what it starts after back to `start`, or nil.
    static func loop(from start: Node, stacks: [Stack]) -> [Node]? {
        var path: [Node] = [], done = Set<String>()
        func walk(_ n: Node) -> [Node]? {
            if n.key == start.key, !path.isEmpty { return path }
            if path.contains(where: { $0.key == n.key }) || done.contains(n.key) { return nil }
            path.append(n)
            for m in edges(n, stacks: stacks) { if let found = walk(m) { return found } }
            path.removeLast(); done.insert(n.key)
            return nil
        }
        return walk(start)
    }

    /// The order to start parts of one project in, with the parts of other projects they start after.
    public struct Ordered: @unchecked Sendable {
        /// Parts that start together, step by step.
        public var steps: [[Node]]
        /// Node key → the nodes (placed in earlier steps) it waits for.
        public var waits: [String: [Node]]
        /// Names in `after` that couldn't be followed, by the part naming them: "web doesn't wait for orchard:auth: there
        /// is no saved project called orchard".
        public var unresolved: [(node: Node, text: String)]
        public var nodes: [Node] { steps.flatMap { $0 } }
    }

    /// The steps to start `chosen` (parts of `stack`) in, across projects. A chosen part waits for the chosen parts of
    /// its project it names (as `plan(_:)`), and for the parts of other projects it names, which are started first
    /// along with everything they start after themselves. `stacks` are the saved projects; `stack` replaces its copy.
    public static func plan(_ chosen: [StackPart], of stack: Stack, stacks: [Stack]) -> Ordered {
        let all = stacks.filter { $0.root != stack.root } + [stack]
        var included = chosen.map { Node(root: stack.root, part: $0) }
        var keys = Set(included.map(\.key)), full = Set<String>(), unresolved: [(node: Node, text: String)] = []
        // A chosen part follows only names of other projects; what another project's part needs is all followed.
        var queue = included.map { ($0, false) }
        while !queue.isEmpty {
            let (n, followLocal) = queue.removeFirst()
            for a in n.part.after ?? [] where isReference(a) {
                if case .failure(let f) = resolve(a, from: n.root, stacks: all) { unresolved.append((n, "\(n.part.name) doesn't wait for \(a): \(f.reason)")) }
            }
            for m in edges(n, stacks: all, local: followLocal) {
                if keys.insert(m.key).inserted { included.append(m) }
                if full.insert(m.key).inserted { queue.append((m, true)) }
            }
        }
        func deps(_ n: Node) -> [Node] { edges(n, stacks: all).filter { keys.contains($0.key) } }
        var placed = Set<String>(), left = included, steps: [[Node]] = [], waits: [String: [Node]] = [:]
        while !left.isEmpty {
            var ready = left.filter { deps($0).allSatisfy { placed.contains($0.key) } }
            if ready.isEmpty { ready = [left[0]] } // a loop in a file edited by hand: broken at the first part left
            for n in ready {
                let w = deps(n).filter { placed.contains($0.key) }
                if !w.isEmpty { waits[n.key] = w }
            }
            steps.append(ready)
            let k = Set(ready.map(\.key))
            placed.formUnion(k)
            left.removeAll { k.contains($0.key) }
        }
        return Ordered(steps: steps, waits: waits, unresolved: unresolved)
    }

    /// Starts an `Ordered` plan from a background thread (devtopd at login): as `run(_:)`, across projects. `start`
    /// starts one part, or says it is already running, and says whether it is (or will be) running.
    public static func run(_ order: Ordered, timeout: TimeInterval = timeout, start: (Node) -> Bool,
                           ready: (Node) -> Bool = { isReady($0.part) }, portsOpen: ([UInt16]) -> Bool = open, note: (Node, String) -> Void) {
        var started = Set<String>()
        for step in order.steps {
            let begun = Date()
            for n in step {
                let wanted = (order.waits[n.key] ?? []).filter { started.contains($0.key) }
                let left = max(0, timeout - Date().timeIntervalSince(begun))
                var late: String?
                if !wanted.isEmpty || !(n.part.waitFor ?? []).isEmpty {
                    let ok = wait(timeout: left) { wanted.allSatisfy(ready) && portsOpen(n.part.waitFor ?? []) }
                    if !ok { late = waitedNote(n, wanted: wanted, ready: ready, portsOpen: portsOpen, timeout: timeout) }
                }
                if start(n) { started.insert(n.key) }
                if let late { note(n, late) }
            }
        }
    }

    /// waitedNote for parts that can belong to other projects: those are named "orchard:auth".
    public static func waitedNote(_ n: Node, wanted: [Node], ready: (Node) -> Bool = { isReady($0.part) },
                                  portsOpen: ([UInt16]) -> Bool = open, timeout: TimeInterval = timeout) -> String {
        let late = wanted.filter { !ready($0) }.map { $0.root == n.root ? $0.part.name : $0.label }
            + (n.part.waitFor ?? []).filter { !portsOpen([$0]) }.map { ":\($0)" }
        return "\(n.part.name) started anyway: \(late.isEmpty ? "what it waits for" : late.joined(separator: ", ")) wasn't ready after \(Int(timeout)) seconds."
    }

    /// Parts of other saved projects that name a part of the project at `root` in `after` (only the parts named in
    /// `parts`, when given): each with the name it uses.
    public static func dependents(of root: String, parts: [String]? = nil, stacks: [Stack]) -> [(node: Node, on: Node, name: String)] {
        var out: [(Node, Node, String)] = []
        for st in stacks where st.root != root {
            for p in st.parts {
                for a in p.after ?? [] where isReference(a) {
                    guard case .success(let m) = resolve(a, from: st.root, stacks: stacks), m.root == root else { continue }
                    if let parts, !parts.contains(where: { $0.lowercased() == m.part.name.lowercased() }) { continue }
                    out.append((Node(root: st.root, part: p), m, a))
                }
            }
        }
        return out
    }
}
