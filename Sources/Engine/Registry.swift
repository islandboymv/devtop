import Foundation

/// Reads port ownership from Markdown tables such as a PORTS.md. Never writes to the file.
public struct PortRegistry: Sendable {
    public struct Entry: Sendable, Equatable {
        public let port: UInt16
        public let owner: String          // shown to the user
        public let projects: [String]     // folder names allowed to use it; empty = shared service
        public var service = ""           // "frontend", "Auth server", …
        public var group = ""             // the heading it is listed under
        public var index = 0              // order in the file
    }
    public struct Range: Sendable, Equatable { public let ports: ClosedRange<UInt16>; public let use: String }
    public private(set) var ranges: [Range] = []
    /// A "Next free: Web **4012** · API **8133**" line, when the file keeps one.
    public private(set) var declaredNext: [(label: String, port: UInt16)] = []
    public private(set) var entries: [UInt16: [Entry]] = [:]
    private var tolerated: [ClosedRange<UInt16>] = []
    public private(set) var scope: String? // folder the registry covers, from its title

    public init(markdown: String, home: String = NSHomeDirectory()) {
        var heading = "", header: [String]?, count = 0
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("#") {
                heading = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces); header = nil
                if line.hasPrefix("# "), let d = Self.code(line).first(where: { $0.hasPrefix("~/") }) { scope = home + d.dropFirst() }
                continue
            }
            if line.lowercased().hasPrefix("next free:") {
                for part in line.dropFirst(10).components(separatedBy: "·") {
                    let words = Self.plain(part).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
                    if let n = words.split(separator: " ").last.flatMap({ UInt16($0) }) {
                        declaredNext.append((String(words.dropLast(String(n).count)).trimmingCharacters(in: .whitespaces), n))
                    }
                }
            }
            guard line.hasPrefix("|") else { header = nil; continue }
            let cells = line.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let h = header else { header = cells.map { $0.lowercased() }; continue }
            if cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { continue }
            func cell(_ n: String) -> String? { h.firstIndex(of: n).flatMap { $0 < cells.count ? cells[$0] : nil } }
            if let r = cell("range"), let use = cell("use") {
                let parts = Self.plain(r).components(separatedBy: CharacterSet(charactersIn: "–-")).map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2, let a = UInt16(parts[0]), let b = UInt16(parts[1]), a <= b { ranges.append(Range(ports: a...b, use: Self.plain(use))) }
                continue
            }
            let project = cell("project"), service = cell("service")
            let names = project.map(Self.names) ?? Self.code(heading)
            let owner = project.map { Self.names($0).last ?? $0 } ?? (names.first ?? service.map(Self.plain) ?? heading)
            for col in ["port", "frontend", "backend"] {
                for part in (cell(col).map(Self.plain) ?? "").split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                    if part.hasSuffix("+"), let p = UInt16(part.dropLast()), p < 65_400 { tolerated.append(p...(p + 26)) }
                    else if let p = UInt16(part) {
                        entries[p, default: []].append(Entry(port: p, owner: owner, projects: names,
                                                             service: col == "port" ? Self.plain(service ?? "") : col, group: Self.plain(heading), index: count))
                        count += 1
                    }
                }
            }
        }
    }

    private static func plain(_ s: String) -> String { s.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "`", with: "") }
    private static func code(_ s: String) -> [String] { s.components(separatedBy: "`").enumerated().filter { $0.offset % 2 == 1 }.map(\.element) }
    /// "Storefront (`shop-web`)" → ["Storefront", "shop-web"]
    private static func names(_ s: String) -> [String] {
        let outside = plain(s.components(separatedBy: "(").first ?? s).trimmingCharacters(in: .whitespaces)
        return ([outside] + code(s)).reduce(into: []) { if !$1.isEmpty, !$0.contains($1) { $0.append($1) } }
    }

    /// The registry Devtop keeps when there is no PORTS.md: each saved project's ports, and the ranges new ones come from.
    public static func fromStacks(_ stacks: [Stack]) -> PortRegistry { PortRegistry(markdown: markdown(stacks)) }
    /// The same list as a PORTS.md, for exporting.
    public static func markdown(_ stacks: [Stack]) -> String {
        var m = "# Local dev ports\n\nKept by Devtop from your projects. Each project has its own ports, so they can all run at once.\n\n"
        m += "## Ranges\n\n| Range | Use |\n|---|---|\n"
        m += "| \(StackSuggest.webRange.lowerBound)–\(StackSuggest.webRange.upperBound) | Web apps and frontends |\n"
        m += "| \(StackSuggest.apiRange.lowerBound)–\(StackSuggest.apiRange.upperBound) | APIs, backends and websockets |\n\n"
        m += "## Projects\n\n| Port | Project | Service |\n|---|---|---|\n"
        for st in stacks.sorted(by: { $0.name.lowercased() < $1.name.lowercased() }) {
            for p in st.parts { for (i, port) in p.ports.enumerated() { m += "| \(port) | `\(st.name)` | \(p.name)\(i == 0 && p.port != nil ? "" : " (also)") |\n" } }
        }
        return m
    }

    /// Every registered port, in file order.
    public var all: [Entry] { entries.values.flatMap { $0 }.sorted { $0.index < $1.index } }
    /// Ports registered to a project folder name, such as "payroll".
    public func ports(for project: String) -> [Entry] { all.filter { $0.projects.contains { $0.lowercased() == project.lowercased() } } }
    /// The lowest port in a range that nothing is registered on.
    public func nextFree(_ r: Range) -> UInt16? { r.ports.first { entries[$0] == nil } }

    public func owner(_ port: UInt16) -> String? { entries[port]?.map(\.owner).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", ") }

    public enum Status: Equatable { case fine, conflict(String), unregistered }
    public func status(_ p: Proc, port: UInt16) -> Status {
        // Ports published by Docker and system services have no project, so ownership can't be judged.
        guard let root = p.projectRoot, !Stop.isInteractive(p) else { return .fine }
        if let e = entries[port] {
            let parts = Set(root.lowercased().split(separator: "/").map(String.init))
            return e.contains { $0.projects.contains { parts.contains($0.lowercased()) } } ? .fine : .conflict(owner(port) ?? "another project")
        }
        guard let scope, root.hasPrefix(scope + "/"), port < 49152, !tolerated.contains(where: { $0.contains(port) }) else { return .fine }
        return .unregistered
    }
}

/// Problems worth fixing in the port registry itself. Read-only: it suggests rows, never edits the file.
public struct RegistryIssue: Identifiable, Sendable, Equatable {
    public enum Kind: String, Sendable { case unregistered, missingProject, shared }
    public let kind: Kind, port: UInt16, title: String, text: String
    public var row: String? // a Markdown row to paste in
    public var id: String { "\(kind.rawValue):\(port):\(title)" }
}

public enum RegistryCheck {
    public static func run(_ r: PortRegistry, procs: [Proc], scope: String? = nil) -> [RegistryIssue] {
        var out: [RegistryIssue] = [], seen = Set<String>()
        for p in procs where !p.listeners.isEmpty {
            for port in Set(p.listeners.map(\.port)).sorted() where r.status(p, port: port) == .unregistered {
                guard seen.insert("\(port)").inserted else { continue }
                out.append(.init(kind: .unregistered, port: port, title: "\(p.project ?? p.label) uses :\(port) without a row",
                                 text: "\(p.label) is listening on it now.", row: "| \(port) | \(p.project ?? "") | \(p.label) |"))
            }
        }
        if let scope = scope ?? r.scope {
            let fm = FileManager.default
            // Projects can also sit a folder deeper, kept together by client or team. Looked up only when one isn't at the top.
            lazy var deeper: Set<String> = Set(((try? fm.contentsOfDirectory(atPath: scope)) ?? []).filter { !$0.hasPrefix(".") }
                .flatMap { (try? fm.contentsOfDirectory(atPath: scope + "/" + $0)) ?? [] })
            for e in r.all where !e.projects.isEmpty && seen.insert("m\(e.port)").inserted {
                guard !e.projects.contains(where: { fm.fileExists(atPath: scope + "/" + $0) || deeper.contains($0) }) else { continue }
                out.append(.init(kind: .missingProject, port: e.port, title: ":\(e.port) belongs to \(e.owner), which isn't in \((scope as NSString).lastPathComponent)",
                                 text: "No folder named \(e.projects.joined(separator: " or ")) was found. The project may have moved or been archived, so the port could be freed."))
            }
        }
        for (port, list) in r.entries where Set(list.map(\.owner)).count > 1 {
            out.append(.init(kind: .shared, port: port, title: ":\(port) is listed for \(Set(list.map(\.owner)).sorted().joined(separator: " and "))",
                             text: "Two projects can't listen on the same port at once."))
        }
        return out.sorted { ($0.kind.rawValue, $0.port) < ($1.kind.rawValue, $1.port) }
    }
}
