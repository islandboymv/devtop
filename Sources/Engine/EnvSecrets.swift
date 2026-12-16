import CommonCrypto
import CryptoKit
import Foundation

/// Filling a project's .env with the values that can't live in git: read from 1Password (`op://vault/item/field`
/// references in .env.example, `.env.devtop` or the `secrets:` map of `.devtop.yaml`), or from a passphrase-encrypted
/// team file (`.env.devtop.enc`). Values are only ever written to .env; nothing here prints or logs them.
public enum EnvSecrets {
    /// The team file's usual name, at the project's root.
    public static let teamFile = ".env.devtop.enc"
    /// A dotenv file of `KEY=op://…` lines that is safe to commit: references, never values.
    public static let referenceFile = ".env.devtop"

    // MARK: Reading and writing .env

    /// The file values go to in a folder: .env, else an existing .env.local, else a new .env.
    public static func envPath(_ dir: String) -> String {
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir + "/.env"), fm.fileExists(atPath: dir + "/.env.local") { return dir + "/.env.local" }
        return dir + "/.env"
    }

    /// One `KEY=value` in a .env file, with the lines it spans (a quoted value may run over several).
    struct Assignment {
        var key: String, value: String
        var start: Int, end: Int   // rows, inclusive
        var exported: Bool
        var indent: String
    }
    /// The file's rows (without line ends) and every assignment in it, in order. A quoted value runs until its closing
    /// quote, over several lines only if that quote ends its line (nothing after it but spaces or a `#` comment); one
    /// that never closes that way, such as `KEY="abc` or `KEY="abc\"`, is read as the rest of its own line, so it
    /// can't swallow the lines after it. A UTF-8 byte order mark at the start is skipped (`bom` says there was one),
    /// not read as part of the first key; `merge` drops it.
    static func parse(_ text: String) -> (rows: [String], items: [Assignment], crlf: Bool, bom: Bool) {
        let bom = text.unicodeScalars.first == "\u{FEFF}"
        let text = bom ? String(String.UnicodeScalarView(text.unicodeScalars.dropFirst())) : text
        let crlf = text.contains("\r\n")
        var rows = text.isEmpty ? [] : text.components(separatedBy: "\n")
        if crlf { rows = rows.map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 } }
        if rows.last == "" { rows.removeLast() }
        var items: [Assignment] = [], i = 0
        while i < rows.count {
            let raw = rows[i]
            let t = raw.trimmingCharacters(in: .whitespaces)
            guard !t.hasPrefix("#"), let eq = t.firstIndex(of: "=") else { i += 1; continue }
            var k = String(t[..<eq]).trimmingCharacters(in: .whitespaces), exported = false
            if k.hasPrefix("export ") { exported = true; k = String(k.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
            guard !k.isEmpty else { i += 1; continue }
            let indent = String(raw.prefix { $0 == " " || $0 == "\t" })
            let rest = String(t[t.index(after: eq)...].drop { $0 == " " || $0 == "\t" })
            var end = i, value: String
            if let q = rest.first, q == "\"" || q == "'" {
                var acc = rest, j = i
                var close = closing(acc, q)
                while close == nil, j + 1 < rows.count { j += 1; acc += "\n" + rows[j]; close = closing(acc, q) }
                // Over several lines only when the closing quote ends its line.
                if j > i, let c = close, !endsLine(acc[acc.index(after: c)...]) { close = nil }
                if let c = close {
                    let inner = String(acc[acc.index(after: acc.startIndex)..<c])
                    value = q == "\"" ? unescape(inner) : inner
                    end = j
                } else {
                    value = unquote(rest.trimmingCharacters(in: .whitespaces)) // never closed: this line only
                }
            } else {
                value = unquote(rest.trimmingCharacters(in: .whitespaces))
            }
            items.append(Assignment(key: k, value: value, start: i, end: end, exported: exported, indent: indent))
            i = end + 1
        }
        return (rows, items, crlf, bom)
    }
    /// Nothing but spaces, or spaces and a `#` comment.
    static func endsLine(_ s: Substring) -> Bool {
        let t = s.drop { $0 == " " || $0 == "\t" }
        return t.isEmpty || t.hasPrefix("#")
    }
    /// Where a value that opens with `q` closes: the next `q` not escaped by a backslash (in double quotes).
    static func closing(_ s: String, _ q: Character) -> String.Index? {
        var i = s.index(after: s.startIndex), escaped = false
        while i < s.endIndex {
            let ch = s[i]
            if escaped { escaped = false } else if q == "\"" && ch == "\\" { escaped = true } else if ch == q { return i }
            i = s.index(after: i)
        }
        return nil
    }

    /// Key → value, with quotes removed and the escapes `line` writes undone. Quoted values may span lines. Later
    /// lines win, as most dotenv loaders do (`merge` replaces every copy of a key, so the two never disagree).
    public static func values(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for a in parse(text).items { out[a.key] = a.value }
        return out
    }
    /// The keys a .env sets, each once, in the order they first appear. Continuation lines of a quoted value aren't keys.
    public static func keys(_ text: String) -> [String] {
        var seen = Set<String>()
        return parse(text).items.map(\.key).filter { isValidKey($0) && seen.insert($0).inserted }
    }
    static func unquote(_ v: String) -> String {
        guard v.count >= 2, let f = v.first, f == "\"" || f == "'" else {
            // An unquoted value ends at " #" (a comment).
            if let r = v.range(of: " #") { return String(v[..<r.lowerBound]).trimmingCharacters(in: .whitespaces) }
            return v
        }
        guard let close = v.dropFirst().lastIndex(of: f) else { return v }
        let inner = String(v[v.index(after: v.startIndex)..<close])
        return f == "\"" ? unescape(inner) : inner
    }
    static func unescape(_ inner: String) -> String {
        var out = "", escaped = false
        for ch in inner {
            if escaped {
                switch ch { case "n": out.append("\n"); case "r": out.append("\r"); case "t": out.append("\t"); default: out.append(ch) }
                escaped = false
            } else if ch == "\\" { escaped = true } else { out.append(ch) }
        }
        return out
    }

    /// One .env line, always a single line, quoted as plainly as the value allows so every dotenv loader (Laravel's
    /// phpdotenv, Node's dotenv, python-dotenv, Docker) reads it back the same:
    /// - letters, digits and a few safe signs: as they are;
    /// - otherwise single quotes, which every loader keeps literal (`$`, `#`, `\` included);
    /// - a value with a single quote or a line break: double quotes, with line breaks as `\n`;
    /// - only if it also holds `"`, `\` or `$` are those escaped (`\"`, `\\`, `\$`). phpdotenv and python-dotenv undo
    ///   these escapes; Node's dotenv undoes only `\n`, so such a value reaches a Node app with its backslashes.
    public static func line(_ key: String, _ value: String) -> String {
        let plain = value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_./:@%+,=~^".contains($0)) }
        if plain { return "\(key)=\(value)" }
        let breaks = value.contains(where: \.isNewline)
        if !value.contains("'") && !breaks { return "\(key)='\(value)'" }
        let needsEscapes = value.contains { $0 == "\"" || $0 == "\\" || $0 == "$" }
        var e = ""
        for ch in value {
            switch ch {
            case "\\" where needsEscapes: e += "\\\\"
            case "\"": e += "\\\""
            case "$" where needsEscapes: e += "\\$"
            case "\n": e += "\\n"
            case "\r": e += "\\r"
            case "\r\n": e += "\\r\\n"
            default: e.append(ch)
            }
        }
        return "\(key)=\"\(e)\""
    }

    /// Why a value can't go into a .env line, or nil if it can: a line or page separator other than a line break
    /// (U+2028, U+2029, U+0085, vertical tab, form feed). `line` can only escape `\n` and `\r` the same way for every
    /// loader, and these would split the line for some loaders and not others.
    public static func unwritable(_ value: String) -> String? {
        let odd: [Unicode.Scalar: String] = ["\u{2028}": "a line separator (U+2028)", "\u{2029}": "a paragraph separator (U+2029)",
                                             "\u{85}": "a next-line character (U+0085)", "\u{0B}": "a vertical tab", "\u{0C}": "a form feed"]
        guard let c = value.unicodeScalars.first(where: { odd[$0] != nil }) else { return nil }
        return "its value holds \(odd[c]!), which a .env line can't hold the same way for every app"
    }

    /// A value as the screen may show it: never more than its last four characters, and only for long values.
    public static func mask(_ value: String) -> String {
        value.isEmpty ? "(empty)" : value.count >= 12 ? "••••" + value.suffix(4) : "••••"
    }

    /// A name a .env key may have: `^[A-Za-z_][A-Za-z0-9_.]*$`.
    public static func isValidKey(_ k: String) -> Bool {
        guard let f = k.first, f.isASCII, f.isLetter || f == "_" else { return false }
        return k.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == ".") }
    }
    /// A folder inside the project, relative to it: no `..`, not absolute, no control characters ("" is the root).
    public static func isValidFolder(_ f: String) -> Bool {
        if f.isEmpty { return true }
        guard !f.hasPrefix("/"), !f.hasPrefix("~"), f.count <= 1024 else { return false }
        guard !f.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || $0 == "\u{7F}" }) else { return false }
        return f.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != ".." && $0 != "." }
    }
    /// Text from a file or a repository as a terminal may print it: control characters (escape sequences, line
    /// breaks) become "?".
    public static func printable(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) || $0 == "\u{7F}" ? "?" : $0 }))
    }

    /// Sets every line's key in `text`, keeping every other line, comment and the order. Each line given is `KEY=…`.
    /// A key already there is replaced wherever it appears (a key written twice would otherwise read differently in
    /// loaders where the first wins, like Laravel's, and those where the last does), keeping its `export ` and
    /// indentation; a quoted value over several lines is replaced whole. New keys go at the end. CRLF files stay CRLF.
    public static func merge(_ text: String, _ lines: [String]) -> String {
        let p = parse(text)
        var rows: [String?] = p.rows.map { $0 }
        var added: [String] = []
        for l in lines {
            guard let k = lineKey(l) else { continue }
            let hits = p.items.filter { $0.key == k }
            if hits.isEmpty { added.append(l); continue }
            let bare = l.trimmingCharacters(in: .whitespaces), plain = bare.hasPrefix("export ") ? String(bare.dropFirst(7)) : bare
            for a in hits {
                rows[a.start] = a.indent + (a.exported ? "export " : "") + plain
                if a.end > a.start { for r in (a.start + 1)...a.end { rows[r] = nil } }
            }
        }
        var out = rows.compactMap { $0 }
        if !added.isEmpty, let last = out.last, !last.isEmpty { out.append("") }
        out += added
        let nl = p.crlf ? "\r\n" : "\n"
        // A byte order mark the file began with is dropped: UTF-8 needs none, and some loaders (Node's dotenv) read it
        // as part of the first key.
        return out.isEmpty ? "" : out.joined(separator: nl) + nl
    }

    public enum WriteError: Error, LocalizedError, Equatable {
        case unreadable(String, String), notUTF8(String), outside(String, String), noFolder(String), badKey(String), badValue(String, String), exists(String)
        public var errorDescription: String? {
            switch self {
            case .unreadable(let p, let why): "Couldn't read \(p) (\(why)), so nothing was written: writing would replace what it holds."
            case .notUTF8(let p): "\(p) isn't UTF-8 text, so nothing was written: writing would replace what it holds. Save it as UTF-8 and try again."
            case .outside(let p, let t): "\(p) leads outside the project (to \(t)). Devtop doesn't write there; nothing was written."
            case .noFolder(let p): "There's no folder \(p)."
            case .badKey(let k): "“\(printable(k))” isn't a .env name: use letters, digits, _ and ., starting with a letter or _."
            case .badValue(let k, let why): "\(printable(k)) wasn't written: \(why). Nothing was written."
            case .exists(let p): "\(p) is already there, so it wasn't replaced."
            }
        }
    }

    /// The real path, with every link followed; nil if it doesn't exist.
    static func real(_ path: String) -> String? {
        guard let r = realpath(path, nil) else { return nil }
        defer { free(r) }
        return String(cString: r)
    }
    static func inside(_ path: String, _ root: String) -> Bool { path == root || path.hasPrefix(root == "/" ? "/" : root + "/") }

    /// The file to write in `dir` (see `envPath`), checked to be inside `root`: the folder itself, and the file wherever
    /// a link takes it. A .env linked outside the project is refused rather than written through.
    static func target(_ dir: String, root: String, file: String? = nil) throws -> String {
        guard let realRoot = real(root) else { throw WriteError.noFolder(root) }
        guard let realDir = real(dir) else { throw WriteError.noFolder(dir) }
        guard inside(realDir, realRoot) else { throw WriteError.outside(dir, realDir) }
        let name = file ?? (envPath(dir) as NSString).lastPathComponent
        let path = realDir + "/" + name
        if let r = real(path) {
            guard inside(r, realRoot) else { throw WriteError.outside(name, r) }
            return r
        }
        // A link to nowhere: where would it go? Refuse it rather than guess.
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil { throw WriteError.outside(path, "a link to a missing file") }
        return path
    }

    /// The file's text: "" only if it doesn't exist. Any other problem, or bytes that aren't UTF-8, is an error, so a
    /// .env that can't be read is never replaced by one with only the new keys.
    static func readExisting(_ path: String) throws -> String {
        let fd = Darwin.open(path, O_RDONLY)
        if fd < 0 {
            if errno == ENOENT { return "" }
            throw WriteError.unreadable(path, String(cString: strerror(errno)))
        }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let data: Data
        do { data = try h.readToEnd() ?? Data() } catch { throw WriteError.unreadable(path, error.localizedDescription) }
        guard let text = String(data: data, encoding: .utf8) else { throw WriteError.notUTF8(path) }
        return text
    }

    /// Sets these keys in the folder's .env (see `envPath` and `merge`), keeping every other line, comment and the
    /// order. The folder and the file (through any link) must be inside `root` (default: the folder). The file keeps
    /// its permissions (a new one is readable by you alone). The old file is kept in Devtop's own folder, never in
    /// the project (see `backupFolder`).
    public static func write(_ dir: String, _ pairs: [(key: String, value: String)], root: String? = nil) throws {
        guard !pairs.isEmpty else { return }
        if let bad = pairs.first(where: { !isValidKey($0.key) }) { throw WriteError.badKey(bad.key) }
        for p in pairs { if let why = unwritable(p.value) { throw WriteError.badValue(p.key, why) } }
        try writeLines(dir, pairs.map { line($0.key, $0.value) }, root: root ?? dir)
    }
    /// A new .env in `dir` with the text of its example file (`example`, a name in that folder). The folder, the
    /// example and the new file must all be inside `root`, wherever links take them: an app folder linked to another
    /// place is refused rather than written into. An .env already there is left alone. The new file is readable by
    /// you alone.
    public static func createEnv(_ dir: String, from example: String, root: String) throws {
        let path = try target(dir, root: root, file: ".env")
        if FileManager.default.fileExists(atPath: path) { throw WriteError.exists(path) }
        guard let realRoot = real(root) else { throw WriteError.noFolder(root) }
        guard let src = real(dir + "/" + example) else { throw WriteError.unreadable(dir + "/" + example, "it isn't there") }
        guard inside(src, realRoot) else { throw WriteError.outside(example, src) }
        let text = try readExisting(src)
        try replace(path, with: Data(text.utf8), permissions: 0o600)
    }

    /// The key a `KEY=value` (or `export KEY=value`) line sets; nil for a comment or a line without one.
    static func lineKey(_ l: String) -> String? {
        let t = l.trimmingCharacters(in: .whitespaces)
        guard !t.hasPrefix("#"), let eq = t.firstIndex(of: "=") else { return nil }
        var k = String(t[..<eq]).trimmingCharacters(in: .whitespaces)
        if k.hasPrefix("export ") { k = String(k.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
        return k
    }
    /// `write` for lines already made (`KEY=value`), as DBTools.applyEnv has them. Comments and blank lines given are
    /// skipped; a line that would set a key with a strange name, or hold a line break, is refused. `file` is the .env's
    /// name in the folder (default: see `envPath`).
    public static func writeLines(_ dir: String, _ lines: [String], root: String, file: String? = nil) throws {
        let lines = lines.filter { lineKey($0) != nil }
        guard !lines.isEmpty else { return }
        for l in lines {
            let k = lineKey(l)!
            if !isValidKey(k) || l.contains(where: \.isNewline) { throw WriteError.badKey(k) }
        }
        let path = try target(dir, root: root, file: file)
        let old = try readExisting(path)
        let perms = ((try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? NSNumber)?.int16Value ?? 0o600
        if !old.isEmpty { try backup(old, of: path) }
        try replace(path, with: Data(merge(old, lines).utf8), permissions: perms)
    }

    /// Where old .env files are kept before Devtop changes them: Devtop's own folder (never the project, where they
    /// could be committed), one folder per .env, the last few copies each, readable by you alone.
    nonisolated(unsafe) public static var backupRoot: String?
    public static var backupFolder: String { backupRoot ?? (underTests ? NSTemporaryDirectory() + "devtop-tests-\(getpid())/env-backups" : Paths.support + "/env-backups") }
    /// Under XCTest nothing is kept in the real Application Support folder.
    static var underTests: Bool { NSClassFromString("XCTestCase") != nil }
    static let backupsKept = 5
    /// The folder the copies of this .env go to: named by a hash of its path, with a `path` file saying which it is.
    public static func backups(of path: String) -> String {
        let digest = SHA256.hash(data: Data((real(path) ?? path).utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
        return backupFolder + "/" + digest
    }
    static func backup(_ text: String, of path: String) throws {
        let fm = FileManager.default, d = backups(of: path)
        try fm.createDirectory(atPath: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(backupFolder, 0o700); chmod(d, 0o700)
        try? replace(d + "/path", with: Data(((real(path) ?? path) + "\n").utf8), permissions: 0o600)
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH-mm-ss.SSS"
        try replace(d + "/" + f.string(from: Date()) + "-" + (path as NSString).lastPathComponent, with: Data(text.utf8), permissions: 0o600)
        let copies = ((try? fm.contentsOfDirectory(atPath: d)) ?? []).filter { $0 != "path" && !$0.hasPrefix(".") }.sorted()
        for old in copies.dropLast(backupsKept) { try? fm.removeItem(atPath: d + "/" + old) }
    }

    /// Writes a file in one step: a temporary file beside it, created only by us (O_EXCL) and readable by you alone
    /// from the first moment, given its permissions, then renamed over the old one. Removed on any failure.
    static func replace(_ path: String, with data: Data, permissions: Int16) throws {
        let dir = (path as NSString).deletingLastPathComponent
        let tmp = dir + "/.devtop-\(UUID().uuidString).tmp"
        let fd = Darwin.open(tmp, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var done = false
        defer { if !done { unlink(tmp) } }
        do {
            let ok = data.withUnsafeBytes { buf -> Bool in
                var off = 0
                while off < buf.count {
                    let n = Darwin.write(fd, buf.baseAddress! + off, buf.count - off)
                    if n < 0 { if errno == EINTR { continue }; return false }
                    off += n
                }
                return true
            }
            let e = errno
            guard ok, fchmod(fd, mode_t(permissions) & 0o7777) == 0, fsync(fd) == 0 else { close(fd); throw POSIXError(POSIXErrorCode(rawValue: ok ? errno : e) ?? .EIO) }
        }
        guard close(fd) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard rename(tmp, path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        done = true
    }

    // MARK: 1Password references

    public struct Reference: Sendable, Equatable {
        public let key: String
        public let ref: String      // op://vault/item/field
        public let source: String   // the file it came from
        public init(key: String, ref: String, source: String) { self.key = key; self.ref = ref; self.source = source }
        /// The vault, item and field it names (a section, if any, is part of the field: "api/secret").
        public var parts: (vault: String, item: String, field: String) {
            let path = ref.dropFirst(5).split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            let p = path[0].split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            let field = p.dropFirst(2).joined(separator: "/") + (path.count > 1 ? "?" + path[1] : "")
            return (p.first ?? "", p.count > 1 ? p[1] : "", field)
        }
        public var vault: String { parts.vault }
        /// Found only in the example file, which anyone who can commit to the project can change.
        public var fromExample: Bool { EnvCheck.examples.contains(source) }
    }

    /// `op://vault/item/field` or `op://vault/item/section/field`, optionally with `?attribute=…`. Names may hold spaces.
    public static func isReference(_ v: String) -> Bool {
        guard v.hasPrefix("op://"), !v.contains(where: \.isNewline), v.trimmingCharacters(in: .whitespaces) == v else { return false }
        let path = v.dropFirst(5).split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0]
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return (3...4).contains(parts.count) && parts.allSatisfy { !$0.isEmpty }
    }

    /// Every 1Password reference a folder names, one per key: `.env.devtop` first, then `.devtop.yaml`'s `secrets:`,
    /// then the example file. In the order they're written.
    public static func references(_ dir: String) -> [Reference] {
        var out: [Reference] = [], seen = Set<String>()
        func add(_ key: String, _ value: String, _ source: String) {
            if isValidKey(key), isReference(value), seen.insert(key).inserted { out.append(Reference(key: key, ref: value, source: source)) }
        }
        func file(_ name: String) {
            guard let t = try? String(contentsOfFile: dir + "/" + name, encoding: .utf8) else { return }
            let v = values(t)
            for k in keys(t) { add(k, v[k] ?? "", name) }
        }
        file(referenceFile)
        if let cfg = ProjectConfig.load(dir), !cfg.secrets.isEmpty {
            let name = ProjectConfig.files.first { FileManager.default.fileExists(atPath: dir + "/" + $0) } ?? ".devtop.yaml"
            for k in cfg.secrets.keys.sorted() { add(k, cfg.secrets[k]!, name) }
        }
        if let ex = EnvCheck.examples.first(where: { FileManager.default.fileExists(atPath: dir + "/" + $0) }) { file(ex) }
        return out
    }

    /// The references whose key .env doesn't have a real value for yet: missing, empty, or still the `op://` reference
    /// itself (copied over from the example).
    public static func unfilled(_ dir: String) -> [Reference] {
        let refs = references(dir)
        guard !refs.isEmpty else { return [] }
        let have = [".env.local", ".env"].reduce(into: [String: String]()) { acc, f in
            for (k, v) in values((try? String(contentsOfFile: dir + "/" + f, encoding: .utf8)) ?? "") where acc[k] == nil || !(v.isEmpty || isReference(v)) { acc[k] = v }
        }
        return refs.filter { r in have[r.key].map { $0.isEmpty || isReference($0) } ?? true }
    }

    /// Which 1Password vaults each project has been allowed to read from. A repository chooses the references, so
    /// nothing is read before the person has seen each one; a vault the project hasn't used before is pointed out.
    /// Kept in Devtop's own folder, never in the project.
    public enum Approvals {
        nonisolated(unsafe) public static var fileOverride: String?
        static var file: String {
            fileOverride ?? (underTests ? NSTemporaryDirectory() + "devtop-tests-\(getpid())/1password-vaults.json" : Paths.support + "/1password-vaults.json")
        }
        static func key(_ root: String) -> String { real(root) ?? root }
        static func load() -> [String: [String]] {
            guard let d = FileManager.default.contents(atPath: file) else { return [:] }
            return (try? JSONDecoder().decode([String: [String]].self, from: d)) ?? [:]
        }
        /// The vaults this project was allowed to read from before.
        public static func vaults(_ root: String) -> Set<String> { Set(load()[key(root)] ?? []) }
        public static func approve(_ root: String, vaults: Set<String>) {
            guard !vaults.isEmpty else { return }
            var all = load()
            all[key(root)] = Array(Set(all[key(root)] ?? []).union(vaults)).sorted()
            let dir = (file as NSString).deletingLastPathComponent
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let d = try? enc.encode(all) { try? replace(file, with: d, permissions: 0o600) }
        }
    }

    /// What a fill would read, for the person to confirm first: each key with its vault, item and field and the file
    /// that names it; vaults this project hasn't read from before; keys only the example file names.
    public struct Review: Sendable, Equatable {
        public let lines: [String]
        public let newVaults: [String]
        public let fromExample: [String]
        public var warnings: [String] {
            (newVaults.isEmpty ? [] : ["New \(newVaults.count == 1 ? "vault" : "vaults") for this project: \(newVaults.map(printable).joined(separator: ", ")). It hasn't read from \(newVaults.count == 1 ? "it" : "them") before; check the project should."])
                + (fromExample.isEmpty ? [] : ["\(fromExample.map(printable).joined(separator: ", ")) \(fromExample.count == 1 ? "is" : "are") named only in the example file, which anyone who can commit to the project can change."])
        }
    }
    public static func review(_ refs: [Reference], root: String) -> Review {
        let known = Approvals.vaults(root)
        var newVaults: [String] = []
        for r in refs where !known.contains(r.vault) && !newVaults.contains(r.vault) { newVaults.append(r.vault) }
        let lines = refs.map { r -> String in
            let p = r.parts
            return "\(printable(r.key)) ← vault \(printable(p.vault)) · item \(printable(p.item)) · field \(printable(p.field))  (\(printable(r.source)))"
        }
        return Review(lines: lines, newVaults: newVaults, fromExample: refs.filter(\.fromExample).map(\.key))
    }

    public enum OnePassword {
        /// Runs a program and gives back its exit status, output and error output. Injectable for tests.
        public typealias Runner = @Sendable (_ tool: String, _ args: [String]) -> (status: Int32, out: String, err: String)

        /// The 1Password CLI: Homebrew's places first, then the PATH.
        public static func locate(environment: [String: String] = ProcessInfo.processInfo.environment,
                                  executable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> String? {
            let path = (environment["PATH"] ?? "").split(separator: ":").map { String($0) + "/op" }
            return (["/opt/homebrew/bin/op", "/usr/local/bin/op"] + path).first(where: executable)
        }

        public static let run: Runner = { tool, args in
            let p = Process(), out = Pipe(), err = Pipe()
            p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
            p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return (127, "", "couldn't start \(tool)") }
            // Touch ID waits for the person; give up after a few minutes so nothing hangs for ever.
            let t = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 180, execute: t)
            let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit(); t.cancel()
            return (p.terminationStatus, String(decoding: o, as: UTF8.self), String(decoding: e, as: UTF8.self))
        }

        /// op's error without its "[ERROR] 2026/01/02 10:11:12" prefix, first line only.
        public static func message(_ err: String) -> String {
            let first = err.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            let cleaned = first.replacingOccurrences(of: #"^\[ERROR\]\s*(\d{4}/\d\d/\d\d \d\d:\d\d:\d\d\s*)?"#, with: "", options: .regularExpression)
            return cleaned.trimmingCharacters(in: .whitespaces).isEmpty ? "op failed" : cleaned.trimmingCharacters(in: .whitespaces)
        }
        /// The error means no account is signed in (or the app integration is off), so every other read fails too.
        public static func signedOut(_ err: String) -> Bool {
            let e = err.lowercased()
            return ["not currently signed in", "not signed in", "no accounts configured", "no account found", "sign in to", "session expired",
                    "connecting to desktop app", "authorization prompt dismissed", "authorization timeout"].contains { e.contains($0) }
        }
    }

    public enum FillError: Error, LocalizedError, Equatable {
        case notInstalled
        case signedOut(String)
        public var errorDescription: String? {
            switch self {
            case .notInstalled: "The 1Password CLI (op) isn't installed. Install it with: brew install 1password-cli"
            case .signedOut(let m): "1Password CLI isn't signed in (\(m)). Turn on Integrate with 1Password CLI in 1Password's Developer settings, or run op signin in Terminal."
            }
        }
    }
    public struct FillResult: Sendable, Equatable {
        public var filled: [String] = []
        public var failed: [Failure] = []
        public struct Failure: Sendable, Equatable { public let key: String, reason: String }
    }

    /// Reads each reference with `op read` (op asks for Touch ID itself) and writes what it read into the folder's
    /// .env. A key op can't read is reported and skipped; a signed-out CLI stops before anything is written.
    /// The caller shows the person `review(refs)` and has it confirmed first: the references come from the repository.
    public static func fill(_ dir: String, references refs: [Reference], op: String?, root: String? = nil, run: OnePassword.Runner = OnePassword.run) throws -> FillResult {
        guard !refs.isEmpty else { return FillResult() }
        guard let op else { throw FillError.notInstalled }
        var result = FillResult(), pairs: [(key: String, value: String)] = []
        for r in refs {
            let x = run(op, ["read", "--no-newline", r.ref])
            if x.status == 0 {
                // A value .env can't hold is reported for its key; the others are still written.
                if let why = unwritable(x.out) { result.failed.append(.init(key: r.key, reason: why)); continue }
                pairs.append((r.key, x.out)); result.filled.append(r.key); continue
            }
            if OnePassword.signedOut(x.err) { throw FillError.signedOut(OnePassword.message(x.err)) }
            result.failed.append(.init(key: r.key, reason: OnePassword.message(x.err)))
        }
        try write(dir, pairs, root: root ?? dir)
        return result
    }

    // MARK: The team file

    /// One setting in the team file. `folder` is relative to the project ("" is its root), so a monorepo's apps each
    /// get their own.
    public struct Entry: Codable, Sendable, Equatable, Identifiable {
        public let folder: String, key: String, value: String
        public var id: String { folder.isEmpty ? key : folder + "/" + key }
        public init(folder: String = "", key: String, value: String) { self.folder = folder; self.key = key; self.value = value }
    }

    /// Every setting in the project's .env files, root first, for choosing what to share. `suggested` is set for
    /// values someone would need to be told: not empty, not a 1Password reference and not the example's value.
    public static func shareable(_ root: String) -> [(entry: Entry, suggested: Bool)] {
        let folders = EnvFolders.folders(root)
        return (folders.isEmpty ? [root] : folders).flatMap { dir -> [(entry: Entry, suggested: Bool)] in
            let rel = dir == root ? "" : String(dir.dropFirst(root.count + 1))
            guard let text = try? String(contentsOfFile: envPath(dir), encoding: .utf8) else { return [] }
            let v = values(text)
            let example = EnvCheck.examples.lazy.compactMap { try? String(contentsOfFile: dir + "/" + $0, encoding: .utf8) }.first.map(values) ?? [:]
            return keys(text).map { k in
                let value = v[k] ?? ""
                return (Entry(folder: rel, key: k, value: value), !value.isEmpty && !isReference(value) && example[k] != value)
            }
        }
    }

    public enum FileError: Error, LocalizedError, Equatable {
        case notASecretsFile, unsupportedVersion(String), wrongPassphrase, damaged, unsafeEntry(String), duplicate(String)
        public var errorDescription: String? {
            switch self {
            case .unsafeEntry(let e): "This secrets file has a setting Devtop won't write (\(e)): names must be letters, digits, _ and ., and folders inside the project. Nothing was written."
            case .duplicate(let e): "This secrets file sets \(e) more than once, so it's unclear which value is meant. Make the file again with each setting once. Nothing was written."
            case .notASecretsFile: "This isn't a Devtop secrets file."
            case .unsupportedVersion(let v): "This secrets file is version \(v); update Devtop to open it."
            case .wrongPassphrase: "Wrong passphrase, or the file was changed. Nothing was written."
            case .damaged: "The secrets file is damaged."
            }
        }
    }

    static let magic = "DEVTOP-SECRETS"
    static let version = "1"
    /// PBKDF2-SHA256 rounds for new files; files with fewer than `minimumRounds` are refused.
    public static let rounds = 600_000
    static let minimumRounds = 310_000, maximumRounds = 10_000_000

    /// The file's text:
    ///
    ///     # Devtop encrypted .env settings. Import: devtop env import .env.devtop.enc
    ///     DEVTOP-SECRETS 1
    ///     kdf pbkdf2-sha256 600000 <salt, base64>
    ///     aes-256-gcm <nonce + ciphertext + tag, base64>
    ///
    /// The version and KDF lines are authenticated with the data, so changing them makes the file fail to open.
    public static func seal(_ entries: [Entry], passphrase: String) throws -> String {
        var salt = Data(count: 16)
        let ok = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        guard ok == errSecSuccess else { throw FileError.damaged }
        let header = "\(magic) \(version)\nkdf pbkdf2-sha256 \(rounds) \(salt.base64EncodedString())\n"
        let key = try deriveKey(passphrase, salt: salt, rounds: rounds)
        let payload = try JSONEncoder().encode(Payload(entries: entries))
        let box = try AES.GCM.seal(payload, using: key, nonce: AES.GCM.Nonce(), authenticating: Data(header.utf8))
        guard let combined = box.combined else { throw FileError.damaged }
        return "# Devtop encrypted .env settings. Import: devtop env import \(teamFile)\n" + header + "aes-256-gcm " + combined.base64EncodedString() + "\n"
    }

    public static func open(_ text: String, passphrase: String) throws -> [Entry] {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        guard let first = lines.first, first.hasPrefix(magic + " ") else { throw FileError.notASecretsFile }
        let v = String(first.dropFirst(magic.count + 1))
        guard v == version else { throw FileError.unsupportedVersion(v) }
        guard lines.count >= 3 else { throw FileError.damaged }
        let kdf = lines[1].split(separator: " ").map(String.init), data = lines[2].split(separator: " ").map(String.init)
        guard kdf.count == 4, kdf[0] == "kdf", kdf[1] == "pbkdf2-sha256", let n = Int(kdf[2]), (minimumRounds...maximumRounds).contains(n),
              let salt = Data(base64Encoded: kdf[3]), salt.count >= 16,
              data.count == 2, data[0] == "aes-256-gcm", let combined = Data(base64Encoded: data[1]) else { throw FileError.damaged }
        let header = first + "\n" + lines[1] + "\n"
        let box: AES.GCM.SealedBox
        do { box = try AES.GCM.SealedBox(combined: combined) } catch { throw FileError.damaged }
        let plain: Data
        do { plain = try AES.GCM.open(box, using: try deriveKey(passphrase, salt: salt, rounds: n), authenticating: Data(header.utf8)) }
        catch { throw FileError.wrongPassphrase }
        guard let p = try? JSONDecoder().decode(Payload.self, from: plain) else { throw FileError.damaged }
        // Names and folders come from whoever made the file: a name with a line break would add lines to .env, a
        // folder with ".." would write outside the project, escape codes would act on a terminal.
        if let bad = p.entries.first(where: { !isValidKey($0.key) || !isValidFolder($0.folder) }) {
            throw FileError.unsafeEntry(printable(bad.folder.isEmpty ? bad.key : bad.folder + "/" + bad.key))
        }
        // The same setting twice would put two values in one .env: refuse the file rather than pick one.
        var seen = Set<String>()
        if let dup = p.entries.first(where: { !seen.insert($0.id).inserted }) { throw FileError.duplicate(printable(dup.id)) }
        return p.entries
    }
    struct Payload: Codable { var entries: [Entry] }

    /// A 256-bit key from the passphrase (Unicode-normalised, so the same words typed differently still match).
    static func deriveKey(_ passphrase: String, salt: Data, rounds: Int) throws -> SymmetricKey {
        let pass = Array(passphrase.precomposedStringWithCanonicalMapping.utf8)
        var key = [UInt8](repeating: 0, count: 32)
        let status = pass.withUnsafeBufferPointer { p in
            salt.withUnsafeBytes { s in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                     p.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self) }, pass.count,
                                     s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &key, key.count)
            }
        }
        guard status == kCCSuccess else { throw FileError.damaged }
        defer { _ = key.withUnsafeMutableBytes { memset_s($0.baseAddress, $0.count, 0, $0.count) } }
        return SymmetricKey(data: key)
    }

    // MARK: Importing

    public struct Change: Sendable, Equatable, Identifiable {
        /// `unwritable`: the value can't go into a .env line (see `EnvSecrets.unwritable`), so it's skipped.
        public enum Kind: Sendable, Equatable { case add, replace, same, noFolder, unwritable }
        public let entry: Entry
        public let kind: Kind
        public let current: String?
        public var id: String { entry.id }
        /// Ticked to begin with: only settings .env doesn't have a value for.
        public var preselected: Bool { kind == .add }
        public var writable: Bool { kind == .add || kind == .replace }
    }

    /// What importing these entries would do to each folder's .env: add a key it lacks (or has empty), replace one
    /// it sets differently, or nothing.
    public static func plan(_ root: String, _ entries: [Entry]) -> [Change] {
        var cache: [String: [String: String]] = [:]
        return entries.map { e in
            let dir = e.folder.isEmpty ? root : root + "/" + e.folder
            var isDir: ObjCBool = false
            // Only a real folder inside the project: a linked folder that leads elsewhere counts as missing.
            guard isValidKey(e.key), isValidFolder(e.folder), FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue,
                  let rr = real(root), let rd = real(dir), inside(rd, rr) else {
                return Change(entry: e, kind: .noFolder, current: nil)
            }
            if unwritable(e.value) != nil { return Change(entry: e, kind: .unwritable, current: nil) }
            let have = cache[dir] ?? values((try? String(contentsOfFile: envPath(dir), encoding: .utf8)) ?? "")
            cache[dir] = have
            let cur = have[e.key]
            let kind: Change.Kind = cur.map { $0.isEmpty || isReference($0) ? .add : $0 == e.value ? .same : .replace } ?? .add
            return Change(entry: e, kind: kind, current: cur)
        }
    }

    /// Writes the chosen changes, each folder's .env once. Only writable changes are applied.
    public static func apply(_ root: String, _ changes: [Change]) throws {
        let byFolder = Dictionary(grouping: changes.filter(\.writable), by: \.entry.folder)
        for (folder, list) in byFolder.sorted(by: { $0.key < $1.key }) {
            try write(folder.isEmpty ? root : root + "/" + folder, list.map { ($0.entry.key, $0.entry.value) }, root: root)
        }
    }
}

// MARK: Passphrases for a team file

extension EnvSecrets {
    /// The shortest passphrase a team file takes: the file is meant to be committed, so it can be guessed at offline.
    public static let minimumPassphrase = 12

    /// Why this passphrase won't do for a new team file, or nil if it will.
    public static func passphraseProblem(_ p: String) -> String? {
        if p.count < minimumPassphrase { return "Use \(minimumPassphrase) characters or more." }
        let chars = Array(p.lowercased())
        if Set(chars).count <= 2 { return "That's the same character over and over: choose something harder to guess." }
        if chars.allSatisfy(\.isNumber) { return "Digits alone are quick to guess: add words or letters." }
        // A run like "abcdefghijkl" or "123456789012", up or down.
        let codes = chars.compactMap { $0.unicodeScalars.first.map { Int($0.value) } }
        let steps = Set(zip(codes, codes.dropFirst()).map { $1 - $0 })
        if steps.count == 1, let d = steps.first, abs(d) <= 1 { return "That's a simple run of characters: choose something harder to guess." }
        let common = ["password", "passphrase", "qwertyuiop", "letmein", "changeme", "secret", "devtop"]
        let letters = String(chars.filter(\.isLetter))
        // A common word padded with digits or signs ("password1234!").
        if common.contains(where: { letters.hasPrefix($0) && letters.count <= $0.count + 3 }) { return "That's a common passphrase: choose something harder to guess." }
        return nil
    }

    /// A strong random passphrase: 20 characters from letters and digits that are hard to mix up, in four groups of
    /// five ("k7mq2-…"), about 100 bits.
    public static func suggestPassphrase() -> String {
        let alphabet = Array("abcdefghijkmnpqrstuvwxyzACDEFGHJKLMNPQRTUVWXY2346789")
        var out = ""
        while out.filter({ $0 != "-" }).count < 20 {
            var b: UInt8 = 0
            guard SecRandomCopyBytes(kSecRandomDefault, 1, &b) == errSecSuccess else { continue }
            // Rejection sampling, so every character is equally likely.
            guard Int(b) < 256 - 256 % alphabet.count else { continue }
            if out.count % 6 == 5 { out.append("-") }
            out.append(alphabet[Int(b) % alphabet.count])
        }
        return out
    }
}
