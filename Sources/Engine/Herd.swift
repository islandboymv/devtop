import Foundation

/// A site Laravel Herd serves, read from Herd's own config files (its CLI needs the app and can hang).
public struct HerdSite: Identifiable, Hashable, Sendable {
    public let name: String, path: String, tld: String
    public let linked: Bool, secure: Bool
    public let php: String?     // isolated PHP version, nil = Herd's default
    public var id: String { name }
    public var url: URL? { URL(string: "\(secure ? "https" : "http")://\(name).\(tld)") }
    public init(name: String, path: String, tld: String, linked: Bool, secure: Bool, php: String?) {
        self.name = name; self.path = path; self.tld = tld; self.linked = linked; self.secure = secure; self.php = php
    }
}

public enum Herd {
    public static var base = NSHomeDirectory() + "/Library/Application Support/Herd"
    public static var installed: Bool { FileManager.default.fileExists(atPath: base + "/config/valet/config.json") }
    public static var cli: String { base + "/bin/herd" }

    public static func sites() -> [HerdSite] {
        let valet = base + "/config/valet", fm = FileManager.default
        guard let d = fm.contents(atPath: valet + "/config.json"), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
        let tld = j["tld"] as? String ?? "test"
        let certs = Set(((try? fm.contentsOfDirectory(atPath: valet + "/Certificates")) ?? []).filter { $0.hasSuffix(".crt") }.map { String($0.dropLast(4 + tld.count + 1)) })
        let nginx = Set((try? fm.contentsOfDirectory(atPath: valet + "/Nginx")) ?? [])
        var out: [String: HerdSite] = [:]
        func php(_ name: String) -> String? {
            // Isolated sites get their own nginx file that points at a versioned PHP-FPM socket, e.g. herd82.sock.
            guard nginx.contains("\(name).\(tld)"), let t = try? String(contentsOfFile: valet + "/Nginx/\(name).\(tld)", encoding: .utf8),
                  let r = t.range(of: #"herd(\d)(\d)\.sock"#, options: .regularExpression) else { return nil }
            let digits = t[r].dropFirst(4).prefix(2)
            return "\(digits.first!).\(digits.last!)"
        }
        // Linked sites first, so a link wins over a parked folder of the same name.
        let sitesDir = valet + "/Sites"
        for n in (try? fm.contentsOfDirectory(atPath: sitesDir)) ?? [] {
            let target = (try? fm.destinationOfSymbolicLink(atPath: sitesDir + "/" + n)) ?? (sitesDir + "/" + n)
            out[n.lowercased()] = HerdSite(name: n.lowercased(), path: target, tld: tld, linked: true, secure: certs.contains(n.lowercased()), php: php(n.lowercased()))
        }
        for p in (j["paths"] as? [String] ?? []) {
            let dir = p.hasSuffix("/") ? String(p.dropLast()) : p
            guard dir != sitesDir else { continue }
            for n in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where !n.hasPrefix(".") {
                var isDir: ObjCBool = false
                guard out[n.lowercased()] == nil, fm.fileExists(atPath: dir + "/" + n, isDirectory: &isDir), isDir.boolValue else { continue }
                out[n.lowercased()] = HerdSite(name: n.lowercased(), path: dir + "/" + n, tld: tld, linked: false, secure: certs.contains(n.lowercased()), php: php(n.lowercased()))
            }
        }
        return out.values.sorted { $0.name < $1.name }
    }

    /// Herd's default PHP version, from the `php` link in its bin folder.
    public static func defaultPHP() -> String? {
        guard let t = try? FileManager.default.destinationOfSymbolicLink(atPath: base + "/bin/php"),
              let r = t.range(of: #"php(\d)(\d)"#, options: .regularExpression) else { return nil }
        let d = t[r].dropFirst(3)
        return "\(d.first!).\(d.last!)"
    }

    public static var logs: [LogSource] {
        ["nginx-error.log", "php-fpm.log"].map { LogSource(name: "Herd " + $0, path: base + "/Log/" + $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}
