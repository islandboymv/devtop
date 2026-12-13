import Foundation

/// Why a project's requests don't reach its domain: its own settings name the raw port instead.
/// Devtop only sees requests that go through a domain, so an app whose frontend calls `127.0.0.1:8010`
/// while `api.shop.test` points at 8010 shows no traffic even though it is busy.
public struct TrafficBypass: Sendable, Equatable, Identifiable {
    /// The settings file relative to the project (portal-frontend/.env.local), the key, and the address it names.
    public let file: String, key: String, address: String
    public let port: UInt16
    /// The domain that already answers for that port, if one is on.
    public let domain: String?
    public var id: String { file + "|" + key }

    /// Every setting in the project's .env files that names a local port one of these domains points at.
    /// `domains` maps a port to its domain name (on) or nil (a domain exists but is off).
    public static func find(root: String, domains: [UInt16: String?]) -> [TrafficBypass] {
        guard !domains.isEmpty, let re = try? NSRegularExpression(pattern: #"(?:localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1\]):(\d{2,5})"#) else { return [] }
        var out: [TrafficBypass] = []
        for path in EnvFolders.envFiles(root) {
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let rel = path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
            for raw in text.split(whereSeparator: \.isNewline) {
                let l = raw.trimmingCharacters(in: .whitespaces)
                guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
                let key = l[..<eq].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "export ", with: "")
                let value = l[l.index(after: eq)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                let ns = value as NSString
                for m in re.matches(in: value, range: NSRange(location: 0, length: ns.length)) {
                    guard let port = UInt16(ns.substring(with: m.range(at: 1))), let d = domains[port] else { continue }
                    out.append(.init(file: rel, key: key, address: value, port: port, domain: d))
                    break
                }
            }
        }
        return out
    }
}
