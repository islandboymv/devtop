import Foundation

/// A project's own description of how it runs, in `.devtop.yaml` (or LocalDock's `.localdock.yaml`) at its root:
///
///     name: shop
///     command: npm
///     args: [run, dev, --, --port, "4000"]
///     env:
///       APP_ENV: local
///     port: 4000
///     domain: shop.test
///     domains: [api.shop.test, admin.shop.test]
///     ssl_enabled: true          # or https: true
///     auto_start: true
///     restart_on_change: true    # restart when the code changes, for a process that loads it once
///     secrets:                   # 1Password references for .env (Health > Fill from 1Password)
///       STRIPE_SECRET: op://Dev/Stripe/secret key
///
/// A project of several apps lists them instead, each with the same settings and its folder:
///
///     name: shop
///     https: true
///     parts:
///       api:
///         folder: api
///         command: php artisan serve --port=8100
///         port: 8100
///         domain: api.shop.test
///       web:
///         folder: web
///         command: npm run dev
///         port: 4000
///         domain: shop.test
///         after: [api]
///       worker:
///         folder: api
///         command: php artisan queue:work
///         restart_on_change: true
///
/// Otherwise only this flat shape is read: scalars, `[inline, lists]`, `- block` lists and one level of `key: value` maps.
public struct ProjectConfig: Equatable, Sendable {
    public var name: String?
    public var command: String?
    public var args: [String] = []
    public var env: [String: String] = [:]
    public var port: UInt16?
    public var domains: [String] = []
    public var https: Bool?
    public var autoStart: Bool?
    /// Becomes the part's `watch`. Each app of a project with several says it for itself.
    public var restartOnChange: Bool?
    /// .env keys and the 1Password references (`op://vault/item/field`) their values are read from.
    public var secrets: [String: String] = [:]

    /// The apps of a project that has several, in the file's order.
    public var apps: [App] = []
    public struct App: Equatable, Sendable { public var name: String, folder: String, after: [String], config: ProjectConfig }

    public static let files = [".devtop.yaml", ".devtop.yml", ".localdock.yaml", ".localdock.yml"]

    public static func load(_ root: String) -> ProjectConfig? {
        for f in files {
            if let t = try? String(contentsOfFile: root + "/" + f, encoding: .utf8) { return parse(t) }
        }
        return nil
    }

    /// The command line, quoted for the shell.
    public var commandLine: String? {
        guard let command, !command.isEmpty else { return nil }
        if args.isEmpty { return command } // a whole command line, as typed
        return ([command] + args).map(Shell.quote).joined(separator: " ")
    }
    /// The stack part this describes.
    public var part: StackPart? {
        commandLine.map {
            var p = StackPart(name: "app", command: $0, port: port, env: env.isEmpty ? nil : env)
            p.watch = restartOnChange == true ? true : nil // off is left out, as when a saved part is read
            return p
        }
    }

    /// Every part this describes: the apps it lists, or the one it is.
    public var parts: [StackPart] {
        apps.isEmpty ? part.map { [$0] } ?? [] : apps.compactMap { a in
            a.config.part.map { var p = $0; p.name = a.name; p.folder = a.folder; p.after = a.after.isEmpty ? nil : a.after; return p }
        }
    }
    /// Which addresses go to which part.
    public var addresses: [(part: String, port: UInt16, domains: [String], https: Bool)] {
        apps.compactMap { a in a.config.port.flatMap { a.config.domains.isEmpty ? nil : (a.name, $0, a.config.domains, a.config.https ?? https ?? true) } }
    }

    /// The `parts:` block, cut out of the file: each app's name and its own settings, moved back to the left edge.
    static func split(_ text: String) -> (rest: String, apps: [(name: String, text: String)]) {
        var rest: [String] = [], apps: [(String, [String])] = [], inside = false, depth = 0
        for raw in text.components(separatedBy: "\n") {
            let line = raw.replacingOccurrences(of: "\t", with: "  "), t = line.trimmingCharacters(in: .whitespaces), pad = line.prefix { $0 == " " }.count
            if t.isEmpty || t.hasPrefix("#") { continue }
            if pad == 0 { inside = t == "parts:"; depth = 0; if !inside { rest.append(raw) }; continue }
            guard inside else { rest.append(raw); continue }
            if depth == 0 { depth = pad }
            if pad <= depth { if t.hasSuffix(":") { apps.append((MiniYAML.unquote(t.dropLast()), [])) } }
            else if !apps.isEmpty { apps[apps.count - 1].1.append(line) }
        }
        return (rest.joined(separator: "\n"), apps.map { a in
            let cut = a.1.map { $0.prefix { $0 == " " }.count }.min() ?? 0
            return (a.0, a.1.map { String($0.dropFirst(cut)) }.joined(separator: "\n"))
        })
    }

    public static func parse(_ text: String) -> ProjectConfig {
        let (text, apps) = split(text)
        let y = MiniYAML.parse(text)
        var c = ProjectConfig()
        c.name = y["name"]?.string
        c.command = y["command"]?.string
        c.args = y["args"]?.list ?? y["args"]?.string.map { $0.split(separator: " ").map(String.init) } ?? []
        c.env = y["env"]?.map ?? [:]
        c.port = y["port"]?.string.flatMap { UInt16($0) }
        var ds: [String] = []
        if let d = y["domain"]?.string { ds.append(d) }
        ds += y["domains"]?.list ?? []
        var seen = Set<String>()
        c.domains = ds.map(DomainName.normalize).filter { !$0.isEmpty && seen.insert($0).inserted }
        let ssl = (y["https"] ?? y["ssl_enabled"])?.string?.lowercased()
        c.https = ssl.map { ["true", "yes", "on", "1"].contains($0) }
        if (y["ssl_mode"]?.string).map({ $0 == "none" }) == true { c.https = false }
        c.restartOnChange = y["restart_on_change"]?.string.map { ["true", "yes", "on", "1"].contains($0.lowercased()) }
        c.secrets = y["secrets"]?.map ?? [:]
        c.apps = apps.map { a in
            let m = MiniYAML.parse(a.text), f = (m["folder"]?.string ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            // A folder outside the project is left out: the file may come from anywhere.
            return App(name: a.name, folder: f == "." || f.split(separator: "/").contains("..") ? "" : f, after: m["after"]?.list ?? [], config: parse(a.text))
        }
        for d in c.apps.flatMap(\.config.domains) where seen.insert(d).inserted { c.domains.append(d) }
        c.autoStart = (y["auto_start"] ?? y["autostart"])?.string.map { ["true", "yes", "on", "1"].contains($0.lowercased()) }
        return c
    }
}

/// Just enough YAML for project files.
enum MiniYAML {
    enum Value: Equatable {
        case scalar(String), list([String]), map([String: String])
        var string: String? { if case .scalar(let s) = self { s } else { nil } }
        var list: [String]? { if case .list(let l) = self { l } else if case .scalar(let s) = self, !s.isEmpty { [s] } else { nil } }
        var map: [String: String]? { if case .map(let m) = self { m } else { nil } }
    }

    static func unquote(_ s: Substring) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        if let hash = t.range(of: " #"), !t.hasPrefix("\"") && !t.hasPrefix("'") { t = String(t[..<hash.lowerBound]).trimmingCharacters(in: .whitespaces) }
        if t.count >= 2, let f = t.first, f == t.last, f == "\"" || f == "'" { t = String(t.dropFirst().dropLast()) }
        return t
    }
    static func inline(_ s: String) -> [String] {
        let inner = s.dropFirst().dropLast()
        var out: [String] = [], cur = "", quote: Character?
        for ch in inner {
            if let q = quote { if ch == q { quote = nil } else { cur.append(ch) }; continue }
            if ch == "\"" || ch == "'" { quote = ch; continue }
            if ch == "," { out.append(cur.trimmingCharacters(in: .whitespaces)); cur = ""; continue }
            cur.append(ch)
        }
        let last = cur.trimmingCharacters(in: .whitespaces)
        if !last.isEmpty || !out.isEmpty { out.append(last) }
        return out.filter { !$0.isEmpty }
    }

    static func parse(_ text: String) -> [String: Value] {
        var out: [String: Value] = [:]
        var key: String?
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.replacingOccurrences(of: "\t", with: "  ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indented = line.first == " "
            if indented, let k = key {
                if trimmed.hasPrefix("- ") || trimmed == "-" {
                    var l = out[k]?.list ?? []
                    if case .map = out[k] { continue }
                    l.append(unquote(trimmed.dropFirst(1)))
                    out[k] = .list(l)
                } else if let c = trimmed.firstIndex(of: ":") {
                    var m = out[k]?.map ?? [:]
                    m[unquote(trimmed[..<c])] = unquote(trimmed[trimmed.index(after: c)...])
                    out[k] = .map(m)
                }
                continue
            }
            guard let c = trimmed.firstIndex(of: ":") else { continue }
            let k = unquote(trimmed[..<c]), v = unquote(trimmed[trimmed.index(after: c)...])
            key = k
            if v.hasPrefix("[") && v.hasSuffix("]") { out[k] = .list(inline(v)) }
            else if v.hasPrefix("{") && v.hasSuffix("}") {
                var m: [String: String] = [:]
                for pair in inline("[" + v.dropFirst().dropLast() + "]") {
                    if let i = pair.firstIndex(of: ":") { m[unquote(pair[..<i])] = unquote(pair[pair.index(after: i)...]) }
                }
                out[k] = .map(m)
            } else if v.isEmpty { out[k] = .scalar("") }
            else { out[k] = .scalar(v) }
        }
        return out
    }
}
