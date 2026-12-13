import Foundation

/// The apps a project is made of, each with what its own settings say: a monorepo's portal-backend (Laravel, MySQL,
/// mail to SMTP 2525) beside portal-frontend (Next.js, calling the backend). A plain project has one part, its root.
public struct ProjectPart: Sendable, Equatable, Identifiable {
    /// Relative to the project; "" is the root.
    public let folder: String
    public let databases: [ProjectDB]
    public let mail: MailSetting?
    public var id: String { folder }
    public var name: String { folder.isEmpty ? "" : (folder as NSString).lastPathComponent }

    /// Folders with a manifest of their own, up to two levels down; the root alone when there are none.
    public static func read(_ root: String) -> [ProjectPart] {
        let fm = FileManager.default
        let manifests = ["package.json", "composer.json", "artisan", "manage.py", "pyproject.toml", "go.mod", "Cargo.toml", "Gemfile", "Package.swift", "pubspec.yaml"]
        func isApp(_ dir: String) -> Bool { manifests.contains { fm.fileExists(atPath: dir + "/" + $0) } }
        var folders = StackSuggest.subfolders(root).filter { isApp(root + "/" + $0) }
        // A package.json at the root that only holds the workspace tooling isn't a part of its own.
        if folders.isEmpty || (isApp(root) && !fm.fileExists(atPath: root + "/package.json")) || hasOwnApp(root) { folders.insert("", at: 0) }
        return folders.map { f in
            let dir = f.isEmpty ? root : root + "/" + f
            let text = [".env", ".env.local"].compactMap { try? String(contentsOfFile: dir + "/" + $0, encoding: .utf8) }.joined(separator: "\n")
            return ProjectPart(folder: f, databases: ProjectDB.parse(text, project: (root as NSString).lastPathComponent), mail: MailSetting.parse(text))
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
