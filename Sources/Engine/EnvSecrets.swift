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

    /// Key → value, with quotes removed and the escapes `line` writes undone. Later lines win, like dotenv.
    public static func values(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
            let k = l[..<eq].replacingOccurrences(of: "export ", with: "").trimmingCharacters(in: .whitespaces)
            guard !k.isEmpty else { continue }
            out[k] = unquote(String(l[l.index(after: eq)...]).trimmingCharacters(in: .whitespaces))
        }
        return out
    }
    static func unquote(_ v: String) -> String {
        guard v.count >= 2, let f = v.first, f == "\"" || f == "'" else {
            // An unquoted value ends at " #" (a comment).
            if let r = v.range(of: " #") { return String(v[..<r.lowerBound]).trimmingCharacters(in: .whitespaces) }
            return v
        }
        guard let close = v.dropFirst().lastIndex(of: f) else { return v }
        let inner = String(v[v.index(after: v.startIndex)..<close])
        guard f == "\"" else { return inner }
        var out = "", escaped = false
        for ch in inner {
            if escaped {
                switch ch { case "n": out.append("\n"); case "r": out.append("\r"); case "t": out.append("\t"); default: out.append(ch) }
                escaped = false
            } else if ch == "\\" { escaped = true } else { out.append(ch) }
        }
        return out
    }

    /// One .env line, quoted only when the value needs it: single quotes keep `$` and `#` literal; a value with a
    /// newline or a single quote gets double quotes with `\n`, `\"`, `\\` and `\$` escapes.
    public static func line(_ key: String, _ value: String) -> String {
        let plain = value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_./:@%+,=~^".contains($0)) }
        if plain { return "\(key)=\(value)" }
        if !value.contains("'") && !value.contains(where: \.isNewline) { return "\(key)='\(value)'" }
        var e = ""
        for ch in value {
            switch ch {
            case "\\": e += "\\\\"
            case "\"": e += "\\\""
            case "$": e += "\\$"
            case "\n": e += "\\n"
            case "\r": e += "\\r"
            case "\r\n": e += "\\r\\n"
            default: e.append(ch)
            }
        }
        return "\(key)=\"\(e)\""
    }

    /// A value as the screen may show it: never more than its last four characters, and only for long values.
    public static func mask(_ value: String) -> String {
        value.isEmpty ? "(empty)" : value.count >= 12 ? "••••" + value.suffix(4) : "••••"
    }

    /// Sets these keys in the folder's .env (see `envPath`), keeping every other line, comment and the order
    /// (`DBTools.merge`). The file keeps its permissions (a new one is readable by you alone) and a symlinked .env is
    /// written through. The old file is kept beside it as .env.devtop-backup, with the same permissions.
    public static func write(_ dir: String, _ pairs: [(key: String, value: String)]) throws {
        guard !pairs.isEmpty else { return }
        let fm = FileManager.default
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = (envPath(dir) as NSString).resolvingSymlinksInPath
        let old = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        let perms = ((try? fm.attributesOfItem(atPath: path))?[.posixPermissions] as? NSNumber)?.int16Value ?? 0o600
        if !old.isEmpty { try replace(dir + "/.env.devtop-backup", with: Data(old.utf8), permissions: perms) }
        let text = DBTools.merge(old, pairs.map { line($0.key, $0.value) })
        try replace(path, with: Data(text.utf8), permissions: perms)
    }
    /// Writes a file in one step: a temporary file created with the permissions already set, renamed over the old one.
    static func replace(_ path: String, with data: Data, permissions: Int16) throws {
        let dir = (path as NSString).deletingLastPathComponent
        let tmp = dir + "/.devtop-\(UUID().uuidString).tmp"
        guard FileManager.default.createFile(atPath: tmp, contents: data, attributes: [.posixPermissions: NSNumber(value: permissions)]) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: path])
        }
        if rename(tmp, path) != 0 {
            let e = errno
            try? FileManager.default.removeItem(atPath: tmp)
            throw POSIXError(POSIXErrorCode(rawValue: e) ?? .EIO)
        }
    }

    // MARK: 1Password references

    public struct Reference: Sendable, Equatable {
        public let key: String
        public let ref: String      // op://vault/item/field
        public let source: String   // the file it came from
        public init(key: String, ref: String, source: String) { self.key = key; self.ref = ref; self.source = source }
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
            if isReference(value), seen.insert(key).inserted { out.append(Reference(key: key, ref: value, source: source)) }
        }
        func file(_ name: String) {
            guard let t = try? String(contentsOfFile: dir + "/" + name, encoding: .utf8) else { return }
            let v = values(t)
            for k in EnvCheck.keys(t) { add(k, v[k] ?? "", name) }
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
            let t = DispatchWorkItem { if p.isRunning { p.terminate() } }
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
    public static func fill(_ dir: String, references refs: [Reference], op: String?, run: OnePassword.Runner = OnePassword.run) throws -> FillResult {
        guard !refs.isEmpty else { return FillResult() }
        guard let op else { throw FillError.notInstalled }
        var result = FillResult(), pairs: [(key: String, value: String)] = []
        for r in refs {
            let x = run(op, ["read", "--no-newline", r.ref])
            if x.status == 0 { pairs.append((r.key, x.out)); result.filled.append(r.key); continue }
            if OnePassword.signedOut(x.err) { throw FillError.signedOut(OnePassword.message(x.err)) }
            result.failed.append(.init(key: r.key, reason: OnePassword.message(x.err)))
        }
        try write(dir, pairs)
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
            return EnvCheck.keys(text).map { k in
                let value = v[k] ?? ""
                return (Entry(folder: rel, key: k, value: value), !value.isEmpty && !isReference(value) && example[k] != value)
            }
        }
    }

    public enum FileError: Error, LocalizedError, Equatable {
        case notASecretsFile, unsupportedVersion(String), wrongPassphrase, damaged
        public var errorDescription: String? {
            switch self {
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
        public enum Kind: Sendable, Equatable { case add, replace, same, noFolder }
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
            guard !e.folder.contains(".."), FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else {
                return Change(entry: e, kind: .noFolder, current: nil)
            }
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
            try write(folder.isEmpty ? root : root + "/" + folder, list.map { ($0.entry.key, $0.entry.value) })
        }
    }
}
