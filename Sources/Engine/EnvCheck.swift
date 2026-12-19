import Foundation

/// Is a project ready to run: does its .env have every key .env.example lists, and are the installed runtimes the
/// versions it asks for? Values are never read out of .env, only its key names.
public enum EnvCheck {
    public struct Report: Sendable, Equatable {
        public var example: String?        // the example file found, such as ".env.example"
        public var hasEnv = false
        public var missing: [String] = []  // keys in the example that .env lacks, in the example's order
        public var versions: [Version] = []
        public var ok: Bool { (example == nil || hasEnv) && missing.isEmpty && versions.allSatisfy(\.ok) }
        public init(example: String? = nil, hasEnv: Bool = false, missing: [String] = [], versions: [Version] = []) {
            self.example = example; self.hasEnv = hasEnv; self.missing = missing; self.versions = versions
        }
    }
    public struct Version: Sendable, Equatable, Identifiable {
        public let tool: String, wanted: String, file: String
        public var found: String?
        public var ok: Bool { found.map { EnvCheck.satisfies($0, wanted) } ?? true }
        public var id: String { tool }
        public init(tool: String, wanted: String, file: String, found: String? = nil) { self.tool = tool; self.wanted = wanted; self.file = file; self.found = found }
    }

    public static let examples = [".env.example", ".env.sample", ".env.dist", ".env.template", "example.env", ".env.local.example", ".env.copy", ".env.defaults"]

    public static func check(_ root: String, installed: (String) -> String? = { _ in nil }) -> Report {
        var r = Report()
        let fm = FileManager.default
        r.hasEnv = fm.fileExists(atPath: root + "/.env") || fm.fileExists(atPath: root + "/.env.local")
        // An app whose .env is a link to the workspace's shares the workspace's example too.
        var exampleDir = root, prefix = ""
        if !examples.contains(where: { fm.fileExists(atPath: root + "/" + $0) }),
           let dest = try? fm.destinationOfSymbolicLink(atPath: root + "/.env") {
            let target = dest.hasPrefix("/") ? dest : ((root as NSString).appendingPathComponent(dest) as NSString).standardizingPath
            let up = (target as NSString).deletingLastPathComponent
            if examples.contains(where: { fm.fileExists(atPath: up + "/" + $0) }) {
                exampleDir = up
                prefix = (up.hasPrefix(root) ? "" : relative(from: root, to: up))
            }
        }
        if let ex = examples.first(where: { fm.fileExists(atPath: exampleDir + "/" + $0) }), let text = try? String(contentsOfFile: exampleDir + "/" + ex, encoding: .utf8) {
            r.example = prefix + ex
            if r.hasEnv {
                let have = Set(keys(read(root + "/.env")) + keys(read(root + "/.env.local")))
                r.missing = keys(text).filter { !have.contains($0) }
            }
        }
        r.versions = wanted(root).map { w in var v = w; v.found = installed(w.tool); return v }
        return r
    }
    /// "../../" from apps/web to the workspace root, with a trailing slash.
    static func relative(from a: String, to b: String) -> String {
        let x = a.split(separator: "/"), y = b.split(separator: "/")
        var i = 0; while i < min(x.count, y.count), x[i] == y[i] { i += 1 }
        return String(repeating: "../", count: x.count - i) + y[i...].map { $0 + "/" }.joined()
    }
    private static func read(_ p: String) -> String { (try? String(contentsOfFile: p, encoding: .utf8)) ?? "" }

    /// Key names in order, without values.
    public static func keys(_ text: String) -> [String] {
        var out: [String] = [], seen = Set<String>()
        for raw in text.split(whereSeparator: \.isNewline) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
            let k = l[..<eq].replacingOccurrences(of: "export ", with: "").trimmingCharacters(in: .whitespaces)
            if !k.isEmpty, k.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }), seen.insert(k).inserted { out.append(k) }
        }
        return out
    }
    /// The example's lines for these keys, to add to .env as they are (example values are placeholders, never secrets).
    public static func exampleLines(_ root: String, _ example: String, keys wanted: [String]) -> [String] {
        let want = Set(wanted)
        return read(root + "/" + example).split(whereSeparator: \.isNewline).map(String.init).filter { l in
            keys(l).first.map(want.contains) ?? false
        }
    }

    // MARK: Runtime versions

    /// What the project asks for, from the files each ecosystem uses. One per tool; the most specific file wins.
    public static func wanted(_ root: String) -> [Version] {
        var out: [String: Version] = [:]
        func set(_ tool: String, _ spec: String?, _ file: String) {
            guard let spec = spec?.trimmingCharacters(in: .whitespacesAndNewlines), !spec.isEmpty, out[tool] == nil,
                  !spec.hasPrefix("lts"), spec != "node", spec != "latest", spec != "*", spec.contains(where: \.isNumber) else { return }
            out[tool] = Version(tool: tool, wanted: spec.hasPrefix("v") ? String(spec.dropFirst()) : spec, file: file)
        }
        func line(_ f: String) -> String? { read(root + "/" + f).split(whereSeparator: \.isNewline).first.map(String.init) }
        func json(_ f: String) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: Data(read(root + "/" + f).utf8))) as? [String: Any] }
        set("node", line(".nvmrc"), ".nvmrc"); set("node", line(".node-version"), ".node-version")
        set("node", (json("package.json")?["engines"] as? [String: Any])?["node"] as? String, "package.json")
        set("php", line(".php-version"), ".php-version")
        set("php", (json("composer.json")?["require"] as? [String: Any])?["php"] as? String, "composer.json")
        set("python", line(".python-version"), ".python-version")
        set("ruby", line(".ruby-version"), ".ruby-version")
        if let go = read(root + "/go.mod").split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("go ") }) {
            // go.mod names the oldest Go that will do, not the one to use.
            set("go", ">=" + go.dropFirst(3).trimmingCharacters(in: .whitespaces), "go.mod")
        }
        for l in read(root + "/.tool-versions").split(whereSeparator: \.isNewline) {
            let p = l.split(separator: " ")
            guard p.count >= 2 else { continue }
            let tool = p[0] == "nodejs" ? "node" : String(p[0])
            if ["node", "php", "python", "ruby", "golang", "go"].contains(tool) { set(tool == "golang" ? "go" : tool, String(p[1]), ".tool-versions") }
        }
        return out.values.sorted { $0.tool < $1.tool }
    }

    /// Does a version meet a requirement? Handles "20", "20.11.1", ">=18", ">=18 <21", "^8.2", "~3.11", "8.2.*", "^8.1|^8.2", and a space after the sign (">= 20.4").
    public static func satisfies(_ found: String, _ spec: String) -> Bool {
        let v = parts(found)
        guard !v.isEmpty else { return true }
        for alt in spec.components(separatedBy: "||").flatMap({ $0.components(separatedBy: "|") }) {
            let terms = alt.replacingOccurrences(of: #"([<>=^~])\s+"#, with: "$1", options: .regularExpression).split(separator: " ").map(String.init).filter { !$0.isEmpty }
            if !terms.isEmpty, terms.allSatisfy({ term($0, v) }) { return true }
        }
        return false
    }
    private static func term(_ t: String, _ v: [Int]) -> Bool {
        let ops = [">=", "<=", ">", "<", "^", "~", "="]
        let op = ops.first { t.hasPrefix($0) } ?? ""
        let w = parts(String(t.dropFirst(op.count)))
        guard !w.isEmpty else { return true }
        func cmp() -> Int {
            for i in 0..<max(v.count, w.count) {
                let a = i < v.count ? v[i] : 0, b = i < w.count ? w[i] : 0
                if a != b { return a < b ? -1 : 1 }
            }
            return 0
        }
        switch op {
        case ">=": return cmp() >= 0
        case ">": return cmp() > 0
        case "<=": return cmp() <= 0
        case "<": return cmp() < 0
        case "^": return v[0] == w[0] && cmp() >= 0
        case "~": return v.prefix(max(1, w.count - 1)) == w.prefix(max(1, w.count - 1)) && cmp() >= 0
        default: return Array(v.prefix(w.count)) == w // "20" matches 20.x; "3.11" matches 3.11.x
        }
    }
    public static func parts(_ s: String) -> [Int] {
        let t = s.trimmingCharacters(in: CharacterSet(charactersIn: "v "))
        var out: [Int] = []
        for p in t.split(separator: ".") {
            let digits = p.prefix { $0.isNumber }
            guard let n = Int(digits) else { break }
            out.append(n)
            if digits.count < p.count { break } // "1rc2", "*"
        }
        return out
    }

    /// The version on the command line, as a login shell in the project folder would run it (so nvm, asdf, Herd and
    /// mise shims answer), or nil if the tool isn't installed.
    /// Answers kept for a minute: each one starts a login shell, and a busy Mac checking many projects at once would
    /// otherwise run out of time and know no versions at all.
    nonisolated(unsafe) private static var seen: [String: (at: Date, v: String?)] = [:]
    private static let seenLock = NSLock()
    public static func installed(_ tool: String, in root: String) -> String? {
        let key = tool + "|" + Runtimes.shellPrefix(for: root)
        seenLock.lock(); let hit = seen[key]; seenLock.unlock()
        if let hit, Date().timeIntervalSince(hit.at) < 60 { return hit.v }
        let v = read(tool, in: root)
        seenLock.lock(); seen[key] = (Date(), v); seenLock.unlock()
        return v
    }
    private static func read(_ tool: String, in root: String) -> String? {
        let cmd: String
        switch tool {
        case "node": cmd = "node -v"
        case "php": cmd = "php -r 'echo PHP_VERSION;'"
        case "python": cmd = "python3 --version"
        case "ruby": cmd = "ruby -e 'print RUBY_VERSION'"
        case "go": cmd = "go env GOVERSION"
        default: return nil
        }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = Shell.checkArgs("cd \(Shell.quote(root)) && " + Runtimes.shellPrefix(for: root) + cmd)
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let t = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: t)
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); t.cancel()
        guard p.terminationStatus == 0 else { return nil }
        let s = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        // "Python 3.12.1", "go1.22.3", "v20.11.0"
        let v = s.replacingOccurrences(of: "Python ", with: "").replacingOccurrences(of: "go", with: "").replacingOccurrences(of: "v", with: "")
        return parts(v).isEmpty ? nil : v
    }
}
