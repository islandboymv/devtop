import Foundation

/// Known security problems and outdated packages in a project, from its package manager's own audit.
public struct PackageAudit: Sendable, Equatable {
    public var manager: String
    /// Advisories by severity: critical, high, moderate, low.
    public var advisories: [String: Int] = [:]
    public var outdated: Int?
    /// Each outdated package, for updating one at a time.
    public var packages: [Outdated] = []
    public struct Outdated: Sendable, Equatable, Identifiable {
        public let name: String, current: String, wanted: String, latest: String, manager: String
        public var id: String { manager + ":" + name }
        public var major: Bool { current.split(separator: ".").first != latest.split(separator: ".").first }
        /// Within the range the project allows, or to the newest release.
        public func command(latest toLatest: Bool) -> String {
            switch manager {
            case "composer": return toLatest ? "composer require \(name):^\(latest) --with-all-dependencies" : "composer update \(name) --with-dependencies"
            case "pnpm": return "pnpm add \(name)@\(toLatest ? latest : wanted)"
            default: return "npm install \(name)@\(toLatest ? latest : wanted)"
            }
        }
        /// Where its releases are listed.
        public var page: URL? {
            manager == "composer" ? URL(string: "https://packagist.org/packages/\(name)") : URL(string: "https://www.npmjs.com/package/\(name)?activeTab=versions")
        }
        public init(name: String, current: String, wanted: String, latest: String, manager: String) {
            self.name = name; self.current = current; self.wanted = wanted; self.latest = latest; self.manager = manager
        }
    }
    /// A command that fixes what it safely can, when the manager has one.
    public var fix: String?
    public var serious: Int { (advisories["critical"] ?? 0) + (advisories["high"] ?? 0) }
    public var total: Int { advisories.values.reduce(0, +) }

    /// Runs the audit in the project's folder. Nil when the project has nothing to audit.
    public static func run(_ root: String) -> PackageAudit? {
        let fm = FileManager.default
        func has(_ f: String) -> Bool { fm.fileExists(atPath: root + "/" + f) }
        var found: [PackageAudit] = []
        if has("package.json") && (has("package-lock.json") || has("pnpm-lock.yaml")) {
            let pnpm = has("pnpm-lock.yaml")
            var a = PackageAudit(manager: pnpm ? "pnpm" : "npm")
            a.advisories = npmSeverities(shell(pnpm ? "pnpm audit --json" : "npm audit --json", root))
            let o = shell(pnpm ? "pnpm outdated --format json" : "npm outdated --json", root)
            a.outdated = jsonCount(o)
            a.packages = npmOutdated(o, manager: pnpm ? "pnpm" : "npm")
            if a.total > 0 && !pnpm { a.fix = "npm audit fix" }
            found.append(a)
        }
        if has("composer.lock") {
            var a = PackageAudit(manager: "composer")
            a.advisories = composerSeverities(shell("composer audit --format=json --no-interaction", root))
            let o = shell("composer outdated --direct --format=json --no-interaction", root)
            if let d = object(o) { a.outdated = (d["installed"] as? [Any])?.count }
            a.packages = composerOutdated(o)
            found.append(a)
        }
        guard var out = found.first else { return nil }
        for a in found.dropFirst() {
            out.manager += " and " + a.manager
            out.advisories.merge(a.advisories, uniquingKeysWith: +)
            if let o = a.outdated { out.outdated = (out.outdated ?? 0) + o }
            out.fix = out.fix ?? a.fix
            out.packages += a.packages
        }
        return out
    }

    static func npmOutdated(_ json: String, manager: String) -> [Outdated] {
        guard let d = object(json) else { return [] }
        return d.compactMap { name, v in
            guard let v = v as? [String: Any], let cur = v["current"] as? String, let latest = v["latest"] as? String else { return nil }
            return Outdated(name: name, current: cur, wanted: v["wanted"] as? String ?? cur, latest: latest, manager: manager)
        }.sorted { $0.name < $1.name }
    }
    static func composerOutdated(_ json: String) -> [Outdated] {
        guard let d = object(json), let list = d["installed"] as? [[String: Any]] else { return [] }
        return list.compactMap { v in
            guard let name = v["name"] as? String, let cur = v["version"] as? String, let latest = v["latest"] as? String else { return nil }
            let semver = (v["latest-status"] as? String) == "semver-safe-update"
            return Outdated(name: name, current: cur, wanted: semver ? latest : cur, latest: latest, manager: "composer")
        }
    }
    static func npmSeverities(_ json: String) -> [String: Int] {
        guard let d = object(json), let meta = d["metadata"] as? [String: Any], let v = meta["vulnerabilities"] as? [String: Any] else { return [:] }
        var out: [String: Int] = [:]
        for k in ["critical", "high", "moderate", "low"] { if let n = v[k] as? Int, n > 0 { out[k] = n } }
        return out
    }
    static func composerSeverities(_ json: String) -> [String: Int] {
        guard let d = object(json), let adv = d["advisories"] as? [String: Any] else { return [:] }
        var out: [String: Int] = [:]
        for case let list as [[String: Any]] in adv.values {
            for a in list { out[(a["severity"] as? String)?.lowercased() ?? "moderate", default: 0] += 1 }
        }
        return out
    }
    static func jsonCount(_ json: String) -> Int? {
        let t = json.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return 0 }
        if let d = object(t) { return d.count }
        if let a = try? JSONSerialization.jsonObject(with: Data(t.utf8)) as? [Any] { return a.count }
        return nil
    }
    static func object(_ s: String) -> [String: Any]? {
        guard let i = s.firstIndex(of: "{") else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(s[i...].utf8)) as? [String: Any]
    }
    static func shell(_ cmd: String, _ root: String) -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = Shell.checkArgs("cd \(Shell.quote(root)) && " + Runtimes.shellPrefix(for: root) + cmd)
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let t = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: t)
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); t.cancel()
        return String(decoding: d, as: UTF8.self)
    }

    /// One line for the Health card.
    public var summary: String {
        var bits: [String] = []
        if total == 0 { bits.append("No known security problems") }
        else {
            let counts = ["critical", "high", "moderate", "low"].compactMap { k in advisories[k].map { "\($0) \(k)" } }.joined(separator: ", ")
            let source = manager.contains(" and ") ? "the \(manager) audits" : "\(manager) audit"
            bits.append(counts + " in " + source)
        }
        if let o = outdated, o > 0 { bits.append("\(o) outdated") }
        return bits.joined(separator: " · ")
    }
}
