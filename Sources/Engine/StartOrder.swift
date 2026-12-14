import Foundation

/// The order a project's parts start in: a part named in another's `after` starts first, and the other waits until it
/// is ready (its port answers, or its health path when it has one) before starting.
public enum StartOrder {
    /// How long a part waits for what it starts after before it starts anyway.
    public static let timeout: TimeInterval = 60

    /// One step of a start: parts that start together, each with the names it waits for first.
    public struct Step: Equatable, Sendable {
        public var parts: [StackPart]
        /// Part name → the parts (started in an earlier step) it waits for.
        public var waits: [String: [String]]
    }

    /// Why a project's `after` lists can't be used: a name that isn't one of its parts, a part that names itself, or
    /// parts that wait for each other. Nil when they are fine. Names of other projects' parts are left to
    /// `problem(_:among:)`.
    public static func problem(_ parts: [StackPart]) -> String? {
        let names = Set(parts.map { $0.name.lowercased() })
        for p in parts {
            // "project:part" names a part of another project: problem(_:among:) checks those.
            for a in p.after ?? [] where !isReference(a) {
                if a.lowercased() == p.name.lowercased() { return "\(p.name) can't start after itself." }
                if !names.contains(a.lowercased()) {
                    return "\(p.name) starts after \(a), but there is no part called \(a). Parts: \(parts.map(\.name).joined(separator: ", "))"
                }
            }
        }
        // Parts left once every part that can start has been taken away wait for each other.
        let steps = plan(parts)
        if let stuck = steps.flatMap({ s in s.parts.filter { p in Set(deps(p, in: parts)) != Set(s.waits[p.name] ?? []) } }).first {
            let loop = cycle(from: stuck, parts) ?? [stuck.name]
            return "These parts wait for each other, so none could start: " + (loop + [loop[0]]).joined(separator: " → ") + "."
        }
        return nil
    }

    /// The steps to start `parts` in. Names in `after` that aren't among the parts being started are left out (a part
    /// started on its own doesn't wait for anything). Parts that wait for each other in a loop (a file edited by hand)
    /// still start, in the order they are listed, with the loop broken.
    public static func plan(_ parts: [StackPart]) -> [Step] {
        var placed = Set<String>(), left = parts, steps: [Step] = []
        while !left.isEmpty {
            var ready = left.filter { deps($0, in: parts).allSatisfy(placed.contains) }
            // A loop: the first part left starts with what it can wait for.
            if ready.isEmpty { ready = [left[0]] }
            var waits: [String: [String]] = [:]
            for p in ready {
                let w = deps(p, in: parts).filter(placed.contains)
                if !w.isEmpty { waits[p.name] = w }
            }
            steps.append(Step(parts: ready, waits: waits))
            let names = Set(ready.map(\.name))
            placed.formUnion(names)
            left.removeAll { names.contains($0.name) }
        }
        return steps
    }

    /// The parts in the order they start.
    public static func sorted(_ parts: [StackPart]) -> [StackPart] { plan(parts).flatMap(\.parts) }

    /// The names `p` waits for that are among `parts`, spelled as the parts spell them.
    static func deps(_ p: StackPart, in parts: [StackPart]) -> [String] {
        (p.after ?? []).compactMap { a in parts.first { $0.name.lowercased() == a.lowercased() && $0.name != p.name }?.name }
    }

    private static func cycle(from start: StackPart, _ parts: [StackPart]) -> [String]? {
        var path: [String] = []
        func walk(_ p: StackPart) -> [String]? {
            if let i = path.firstIndex(of: p.name) { return Array(path[i...]) }
            path.append(p.name)
            for d in deps(p, in: parts) { if let q = parts.first(where: { $0.name == d }), let c = walk(q) { return c } }
            path.removeLast()
            return nil
        }
        return walk(start)
    }

    /// Whether a started part is ready for the parts that wait for it: its port answers (its health path too, when
    /// it has one, with any answer below 500). A part without a port is ready once it has started.
    public static func isReady(_ part: StackPart) -> Bool {
        guard let port = part.port else { return true }
        guard Health.connects(port, timeout: 0.3) else { return false }
        guard let path = part.health else { return true }
        return answers(port: port, path: path)
    }

    /// Whether every port in `ports` accepts connections.
    public static func open(_ ports: [UInt16]) -> Bool { ports.allSatisfy { Health.connects($0, timeout: 0.3) } }

    /// An HTTP request to the health path that gets any answer below 500.
    static func answers(port: UInt16, path: String) -> Bool {
        let p = path.hasPrefix("/") ? path : "/" + path
        guard let url = URL(string: "http://127.0.0.1:\(port)\(p)") else { return false }
        var req = URLRequest(url: url, timeoutInterval: 2)
        req.setValue("Devtop start check", forHTTPHeaderField: "User-Agent")
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 2
        let session = URLSession(configuration: c)
        defer { session.finishTasksAndInvalidate() }
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var status = 0
        session.dataTask(with: req) { _, r, _ in status = (r as? HTTPURLResponse)?.statusCode ?? 0; done.signal() }.resume()
        _ = done.wait(timeout: .now() + 3)
        return status > 0 && status < 500
    }

    /// Waits (blocking) until `ready` says yes or `timeout` passes. Returns whether it got ready in time.
    public static func wait(timeout: TimeInterval = timeout, every: TimeInterval = 0.5, _ ready: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while true {
            if ready() { return true }
            if Date() >= end { return false }
            Thread.sleep(forTimeInterval: every)
        }
    }

    /// Starts parts in order from a background thread (devtopd at login): each step's parts start together, each
    /// after the parts it waits for are ready and its `waitFor` ports answer, or after `timeout` with a note.
    /// `start` starts one part and says whether it did.
    public static func run(_ parts: [StackPart], timeout: TimeInterval = timeout, start: (StackPart) -> Bool,
                           ready: (StackPart) -> Bool = isReady, portsOpen: ([UInt16]) -> Bool = open, note: (StackPart, String) -> Void) {
        var started = Set<String>()
        for step in plan(parts) {
            let begun = Date()
            for p in step.parts {
                let wanted = (step.waits[p.name] ?? []).compactMap { n in parts.first { $0.name == n } }.filter { started.contains($0.name) }
                let left = max(0, timeout - Date().timeIntervalSince(begun))
                var late: String?
                if !wanted.isEmpty || !(p.waitFor ?? []).isEmpty {
                    let ok = wait(timeout: left) { wanted.allSatisfy(ready) && portsOpen(p.waitFor ?? []) }
                    if !ok { late = waitedNote(p, wanted: wanted, ready: ready, portsOpen: portsOpen, timeout: timeout) }
                }
                // Said after the start, so a note written to the part's log isn't moved aside with the old log.
                if start(p) { started.insert(p.name) }
                if let late { note(p, late) }
            }
        }
    }

    /// What a part waited for in vain, for logs and the app: "web started anyway: logto wasn't ready after 60 seconds".
    public static func waitedNote(_ p: StackPart, wanted: [StackPart], ready: (StackPart) -> Bool = isReady,
                                  portsOpen: ([UInt16]) -> Bool = open, timeout: TimeInterval = timeout) -> String {
        let late = wanted.filter { !ready($0) }.map(\.name) + (p.waitFor ?? []).filter { !portsOpen([$0]) }.map { ":\($0)" }
        return "\(p.name) started anyway: \(late.isEmpty ? "what it waits for" : late.joined(separator: ", ")) wasn't ready after \(Int(timeout)) seconds."
    }
}
