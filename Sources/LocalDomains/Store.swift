import Engine
import Foundation

/// The domains devtopd answers, kept in routes.json (mode 0600). Only devtopd writes the file; the app and the command-line
/// tool change it through the control API.
public final class RouteStore: @unchecked Sendable {
    public enum Failure: Error, LocalizedError, Equatable {
        case invalid([String]), duplicate(String), missing, reserved
        public var errorDescription: String? {
            switch self {
            case .invalid(let p): p.joined(separator: " ")
            case .duplicate(let d): "\(d) is already set up in Devtop."
            case .missing: "That domain no longer exists."
            case .reserved: "\(LocalDomainsConfig.statusDomain) is Devtop's own status page."
            }
        }
    }
    private let path: String
    private let lock = NSLock()
    private var routes: [DomainRoute]
    /// Called after every change, outside the lock.
    public var changed: (@Sendable ([DomainRoute]) -> Void)?

    public init(path: String = LocalDomainsConfig.routesFile) {
        self.path = path
        routes = FileManager.default.contents(atPath: path).flatMap { try? JSONDecoder.devtop.decode([DomainRoute].self, from: $0) } ?? []
    }

    public var all: [DomainRoute] { lock.lock(); defer { lock.unlock() }; return routes }
    public func get(_ id: String) -> DomainRoute? { all.first { $0.id == id } }
    public func match(_ host: String) -> DomainRoute? { DomainName.match(host, in: all) }

    @discardableResult
    public func add(_ r: DomainRoute) throws -> DomainRoute {
        var r = r
        r.domain = DomainName.normalize(r.domain); r.created = Date(); r.updated = Date()
        if r.id.isEmpty { r.id = UUID().uuidString.lowercased() }
        try check(r)
        try mutate { list in
            guard !list.contains(where: { $0.domain == r.domain }) else { throw Failure.duplicate(r.domain) }
            list.append(r)
        }
        return r
    }
    @discardableResult
    public func update(_ r: DomainRoute) throws -> DomainRoute {
        var r = r
        r.domain = DomainName.normalize(r.domain); r.updated = Date()
        try check(r)
        try mutate { list in
            guard let i = list.firstIndex(where: { $0.id == r.id }) else { throw Failure.missing }
            guard !list.contains(where: { $0.domain == r.domain && $0.id != r.id }) else { throw Failure.duplicate(r.domain) }
            r.created = list[i].created
            list[i] = r
        }
        return r
    }
    public func remove(_ id: String) throws {
        try mutate { list in
            guard list.contains(where: { $0.id == id }) else { throw Failure.missing }
            list.removeAll { $0.id == id }
        }
    }
    /// Adds routes in one go, skipping names that already exist (used by the LocalDock import).
    public func merge(_ new: [DomainRoute]) -> Int {
        var added = 0
        try? mutate { list in
            for r in new where !list.contains(where: { $0.domain == r.domain }) && (try? check(r)) != nil { list.append(r); added += 1 }
        }
        return added
    }

    private func check(_ r: DomainRoute) throws {
        if r.domain == LocalDomainsConfig.statusDomain { throw Failure.reserved }
        let p = r.problems()
        if !p.isEmpty { throw Failure.invalid(p) }
    }
    private func mutate(_ change: (inout [DomainRoute]) throws -> Void) throws {
        lock.lock()
        var copy = routes
        do { try change(&copy) } catch { lock.unlock(); throw error }
        copy.sort { $0.domain < $1.domain }
        routes = copy
        try? JSONFile.write(copy, to: path)
        lock.unlock()
        changed?(copy)
    }
}
