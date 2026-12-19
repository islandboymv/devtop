import Foundation

/// The apps a project is made of, each with what its own settings say: a monorepo's portal-backend (Laravel, MySQL,
/// mail to SMTP 2525) beside portal-frontend (Next.js, calling the backend). A plain project has one part, its root.
public struct ProjectPart: Sendable, Equatable, Identifiable {
    /// Relative to the project; "" is the root.
    public let folder: String
    public let databases: [ProjectDB]
    public let mail: MailSetting?
    /// The addresses its settings point at (API_URL=http://127.0.0.1:8010, NEXT_PUBLIC_API_URL=https://api.shop.test…),
    /// so a front end can be linked to the back end it calls.
    public var calls: [Call] = []
    public var id: String { folder }

    public struct Call: Sendable, Equatable, Hashable {
        /// The setting it came from, such as API_URL.
        public let key: String
        public let host: String
        /// The port in the URL, or 80/443 from its scheme.
        public let port: UInt16
        public var local: Bool { ["localhost", "127.0.0.1", "::1", "[::1]", "0.0.0.0"].contains(host) }
        public init(key: String, host: String, port: UInt16) { self.key = key; self.host = host; self.port = port }
    }

    /// The http(s) URLs in a part's settings that it calls. Comments, keys without a URL and addresses that point back
    /// (FRONTEND_URL, APP_URL, redirects) are skipped.
    public static func calls(_ text: String) -> [Call] {
        var out: [Call] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
            let key = l[..<eq].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "export ", with: "")
            let value = l[l.index(after: eq)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            // Settings that point back at whoever calls this app aren't calls: a back end's FRONTEND_URL, APP_URL (its own
            // address), redirect and callback addresses, allowed origins.
            let upper = key.uppercased()
            if upper == "APP_URL" || ["FRONTEND", "CLIENT", "REDIRECT", "CALLBACK", "ORIGIN", "CORS", "STATEFUL", "RETURN", "LOGOUT"].contains(where: upper.contains) { continue }
            // Web sockets are calls too (a collaboration server at ws://localhost:4007).
            guard ["http://", "https://", "ws://", "wss://"].contains(where: value.hasPrefix), let c = URLComponents(string: value),
                  let host = c.host?.lowercased(), !host.isEmpty else { continue }
            let port = c.port.map { UInt16(clamping: $0) } ?? (c.scheme == "https" || c.scheme == "wss" ? 443 : 80)
            let call = Call(key: key, host: host, port: port)
            // The files are read in the order the framework applies them: a later value for the same key wins.
            if let i = out.firstIndex(where: { $0.key == key }) { out[i] = call } else if !out.contains(call) { out.append(call) }
        }
        return out
    }
    public var name: String { folder.isEmpty ? "" : (folder as NSString).lastPathComponent }

    /// A JavaScript package with nothing to run (no dev, start or serve script): code that other parts import, such as
    /// a monorepo's shared folder. It never "runs", so it isn't shown as stopped.
    public static func isLibrary(_ dir: String) -> Bool {
        guard let d = FileManager.default.contents(atPath: dir + "/package.json"),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return false }
        let fm = FileManager.default
        for other in ["composer.json", "manage.py", "pyproject.toml", "requirements.txt", "go.mod", "Cargo.toml", "Gemfile", "app.json", "app.config.ts", "app.config.js"] where fm.fileExists(atPath: dir + "/" + other) { return false }
        let scripts = (j["scripts"] as? [String: Any] ?? [:]).keys
        return !scripts.contains { ["dev", "start", "serve", "develop", "preview", "web", "ios", "android"].contains($0) }
    }

    /// Folders with a manifest of their own, up to two levels down; the root alone when there are none.
    public static func read(_ root: String) -> [ProjectPart] {
        let fm = FileManager.default
        func isApp(_ dir: String) -> Bool { StackSuggest.isApp(dir) }
        // Shared code (a workspace package with nothing to run) isn't a part: other parts import it.
        var folders = StackSuggest.subfolders(root).filter { isApp(root + "/" + $0) && !isLibrary(root + "/" + $0) }
        // A package.json at the root that only holds the workspace tooling isn't a part of its own.
        if folders.isEmpty || (isApp(root) && !fm.fileExists(atPath: root + "/package.json")) || hasOwnApp(root) { folders.insert("", at: 0) }
        return folders.map { f in
            let dir = f.isEmpty ? root : root + "/" + f
            // The development files too, in the order Next.js and Vite apply them (a later one wins): front ends keep the API's address there.
            let text = [".env", ".env.development", ".env.local", ".env.development.local"].compactMap { try? String(contentsOfFile: dir + "/" + $0, encoding: .utf8) }.joined(separator: "\n")
            var part = ProjectPart(folder: f, databases: ProjectDB.parse(text, project: (root as NSString).lastPathComponent, redisInCode: RedisInCode.found(dir)), mail: MailSetting.parse(text))
            part.calls = calls(text)
            return part
        }
    }
    /// The root runs an app itself, not only scripts that start its parts.
    static func hasOwnApp(_ root: String) -> Bool {
        let fm = FileManager.default
        if ["artisan", "manage.py", "go.mod", "Cargo.toml", "Gemfile"].contains(where: { fm.fileExists(atPath: root + "/" + $0) }) { return true }
        guard let dev = StackSuggest.script(root, "dev") ?? StackSuggest.script(root, "start") else { return false }
        return !StackSuggest.orchestrates(dev) && !dev.contains("cd ")
    }
}

/// Where an app sends its mail, from Laravel's MAIL_*, the common SMTP_* or Django's EMAIL_* settings.
public struct MailSetting: Sendable, Equatable {
    /// "smtp", "log", "array", "sendmail", "ses"…
    public let mailer: String
    public let host: String?, port: UInt16?

    public static func parse(_ text: String) -> MailSetting? {
        var v: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
            let k = l[..<eq].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "export ", with: "")
            v[k] = l[l.index(after: eq)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        }
        func val(_ keys: [String]) -> String? { keys.lazy.compactMap { v[$0] }.first { !$0.isEmpty && $0 != "null" } }
        let host = val(["MAIL_HOST", "SMTP_HOST", "EMAIL_HOST", "MAILER_HOST"]), port = val(["MAIL_PORT", "SMTP_PORT", "EMAIL_PORT", "MAILER_PORT"]).flatMap { UInt16($0) }
        if let m = val(["MAIL_MAILER", "MAIL_DRIVER"]) { return MailSetting(mailer: m.lowercased(), host: host, port: port) }
        if let u = val(["MAILER_DSN", "MAIL_URL", "SMTP_URL"]), let c = URLComponents(string: u) {
            return MailSetting(mailer: c.scheme ?? "smtp", host: c.host, port: c.port.flatMap { UInt16(exactly: $0) })
        }
        if host != nil || port != nil { return MailSetting(mailer: "smtp", host: host, port: port) }
        return nil
    }
    /// Whether mail reaches this port on this Mac (Devtop's inbox listens on one).
    public func sendsTo(port p: UInt16) -> Bool {
        mailer == "smtp" && port == p && ["127.0.0.1", "localhost", nil].contains(host)
    }
}
