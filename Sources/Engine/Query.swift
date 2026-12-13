import Foundation

/// Space-separated terms, all of which must match: `port:3000 project:shop cpu>20 mem>500 vite`.
public struct Query {
    private enum Term { case text(String), kind(String), port(UInt16), pid(Int32), project(String), name(String), cpu(Double, Bool), mem(Double, Bool) }
    private var terms: [Term] = []
    public var isEmpty: Bool { terms.isEmpty }

    public init(_ s: String) {
        for raw in s.lowercased().split(separator: " ").map(String.init) {
            if let t = Self.parse(raw) { terms.append(t) }
        }
    }

    private static func parse(_ s: String) -> Term? {
        if let i = s.firstIndex(of: ":") {
            let k = s[..<i], v = String(s[s.index(after: i)...])
            switch k {
            case "port": return v.isEmpty ? nil : UInt16(v).map(Term.port) ?? .text(s)
            case "pid": return v.isEmpty ? nil : Int32(v).map(Term.pid) ?? .text(s)
            case "project": return v.isEmpty ? nil : .project(v)
            case "is": return ["server", "agent", "zombie", "exposed", "orphan", "mine", "project"].contains(v) ? .kind(v) : v.isEmpty ? nil : .text(s)
            case "name": return v.isEmpty ? nil : .name(v)
            default: break
            }
        }
        for (key, op) in [("cpu", ">"), ("cpu", "<"), ("mem", ">"), ("mem", "<")] where s.hasPrefix(key + op) {
            let v = s.dropFirst(4)
            if v.isEmpty { return nil } // still typing
            if let d = Double(v) { return key == "cpu" ? .cpu(d, op == ">") : .mem(d, op == ">") }
        }
        return .text(s)
    }

    public func matches(_ p: Proc) -> Bool {
        terms.allSatisfy { t in
            func has(_ s: String, _ v: String) -> Bool { s.range(of: v, options: .caseInsensitive) != nil }
            switch t {
            case .kind(let v):
                switch v {
                case "server": return DevServer.matches(p)
                case "agent": return AgentSession.tool(p) != nil
                case "zombie": return p.zombie
                case "exposed": return p.listeners.contains { !$0.address.hasPrefix("127.") && $0.address != "::1" }
                case "orphan": return p.ppid == 1 && p.projectRoot != nil
                case "project": return p.projectRoot != nil
                default: return p.uid == getuid()
                }
            case .port(let n): return p.listeners.contains { $0.port == n }
            case .pid(let n): return p.pid == n
            case .project(let v): return has(p.project ?? "", v)
            case .name(let v): return has(p.name, v) || has(p.label, v)
            case .cpu(let d, let gt): return p.cpu.map { gt ? $0 > d : $0 < d } ?? false
            case .mem(let d, let gt): return p.memory.map { let m = Double($0) / 1_048_576; return gt ? m > d : m < d } ?? false
            case .text(let v):
                return has(p.label, v) || has(p.name, v) || has(p.project ?? "", v) || has(p.command, v)
                    || String(p.pid) == v || p.listeners.contains { String($0.port) == v }
            }
        }
    }
}
