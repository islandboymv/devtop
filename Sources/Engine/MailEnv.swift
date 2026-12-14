import Foundation

/// Pointing a non-Laravel app's existing mail settings at Devtop's mail catcher: in the env file that holds them now,
/// with the names the app already uses (MAIL_*, SMTP_*, EMAIL_*, a MAILER_DSN-style URL…), learned from its env files
/// or, when none set them, from its source. Nothing is guessed: when it can't tell, nothing is written.
enum MailEnv {
    static let host = "127.0.0.1"

    /// The env files a part reads, the one that wins first (Next.js and Vite in development; others read .env).
    static func files(laravel: Bool) -> [String] {
        laravel ? [".env"] : [".env.development.local", ".env.local", ".env.development", ".env"]
    }

    /// Keys that hold the whole SMTP address as a URL.
    static let urlKeys: Set<String> = ["MAILER_DSN", "MAIL_DSN", "MAIL_URL", "SMTP_URL", "SMTP_DSN", "EMAIL_URL", "EMAIL_SERVER", "SMTP_CONNECTION_URL"]
    /// Keys that choose how mail is sent, where only some values mean SMTP.
    static let transportKeys = ["MAIL_TRANSPORT", "MAIL_DRIVER", "MAIL_MAILER", "MAILER", "MAILER_TRANSPORT", "EMAIL_BACKEND", "EMAIL_TRANSPORT", "MAIL_PROVIDER", "EMAIL_PROVIDER"]

    /// One existing env file's keys and values.
    struct File { let name: String; let values: [String: String]; let keys: [String] }

    static func read(_ dir: String, laravel: Bool) -> [File] {
        files(laravel: laravel).compactMap { n in
            guard let t = try? String(contentsOfFile: dir + "/" + n, encoding: .utf8) else { return nil }
            return File(name: n, values: EnvSecrets.values(t), keys: EnvSecrets.keys(t))
        }
    }
    /// The file whose value for the key wins, and that value.
    static func effective(_ files: [File], _ key: String) -> (file: String, value: String)? {
        for f in files { if let v = f.values[key] { return (f.name, v) } }
        return nil
    }

    static func mailish(_ name: String) -> Bool {
        (name.contains("MAIL") || name.contains("SMTP")) && !name.contains("IMAP") && !name.contains("POP3")
    }
    /// "MAIL_" for MAIL_HOST or MAIL_PORT; nil for anything else.
    static func prefix(_ name: String) -> String? {
        guard mailish(name), !transportKeys.contains(name) else { return nil }
        // MAIL_HOST, not MAIL_TRANSPORT.
        for end in ["_HOST", "_PORT"] where name.hasSuffix(end) && name.count > end.count { return String(name.dropLast(end.count - 1)) }
        return nil
    }
    static func isURLKey(_ name: String, value: String?) -> Bool {
        if urlKeys.contains(name) { return true }
        guard mailish(name), name.hasSuffix("_URL") || name.hasSuffix("_DSN") else { return false }
        return value.map { $0.lowercased().hasPrefix("smtp") } ?? true
    }
    static func smtpTransport(_ value: String) -> Bool { value.isEmpty || value.lowercased().contains("smtp") }

    /// The same URL sent to the catcher: smtp(s)://user:pass@host:port/x → smtp://user:pass@127.0.0.1:8135/x. nil
    /// when it isn't an SMTP URL (ses+api://…, null://null).
    static func catcherURL(_ url: String, port: UInt16) -> String? {
        guard let r = url.range(of: "://") else { return nil }
        let scheme = url[..<r.lowerBound].lowercased()
        guard scheme == "smtp" || scheme == "smtps" else { return nil }
        let rest = url[r.upperBound...]
        let end = rest.firstIndex { $0 == "/" || $0 == "?" || $0 == "#" } ?? rest.endIndex
        let authority = rest[..<end], tail = rest[end...]
        let user = authority.lastIndex(of: "@").map { String(authority[...$0]) } ?? ""
        return "smtp://\(user)\(host):\(port)\(tail)"
    }

    /// Mail-ish settings the app's code reads (process.env.MAIL_HOST, env('SMTP_PORT'), os.environ["EMAIL_HOST"]…, or an
    /// env schema's keys), from at most `cap` source files, skipping dependencies and build output.
    static func sourceKeys(_ dir: String, cap: Int = 2000) -> (keys: [String], files: [String]) {
        let skip: Set<String> = ["node_modules", "vendor", ".next", ".nuxt", "dist", "build", ".build", ".git", ".turbo", "coverage", ".venv", "venv", "__pycache__", "storage", "target", ".svelte-kit", "out"]
        let exts: Set<String> = ["js", "mjs", "cjs", "jsx", "ts", "mts", "cts", "tsx", "vue", "svelte", "py", "rb", "php", "go", "ex", "exs"]
        guard let re = try? NSRegularExpression(pattern: #"\b([A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+)\b"#) else { return ([], []) }
        let fm = FileManager.default
        var found: [String] = [], seen = Set<String>(), files: [String] = [], scanned = 0
        var queue = [""]
        while let rel = queue.first, scanned < cap {
            queue.removeFirst()
            let here = rel.isEmpty ? dir : dir + "/" + rel
            for name in ((try? fm.contentsOfDirectory(atPath: here)) ?? []).sorted() where scanned < cap {
                let r = rel.isEmpty ? name : rel + "/" + name, p = dir + "/" + r
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: p, isDirectory: &isDir) else { continue }
                if isDir.boolValue {
                    if !skip.contains(name), !name.hasPrefix(".") { queue.append(r) }
                    continue
                }
                guard exts.contains((name as NSString).pathExtension.lowercased()) else { continue }
                scanned += 1
                guard let size = (try? fm.attributesOfItem(atPath: p))?[.size] as? NSNumber, size.intValue < 512_000,
                      let text = try? String(contentsOfFile: p, encoding: .utf8), text.contains("MAIL") || text.contains("SMTP") else { continue }
                var hit = false
                for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    guard let rg = Range(m.range(at: 1), in: text) else { continue }
                    let k = String(text[rg])
                    guard prefix(k) != nil || isURLKey(k, value: nil) || transportKeys.contains(k)
                            || (mailish(k) && ["_SECURE", "_USE_TLS", "_USE_SSL"].contains { k.hasSuffix($0) }) else { continue }
                    hit = true
                    if seen.insert(k).inserted { found.append(k) }
                }
                if hit { files.append(r) }
            }
        }
        return (found, files)
    }

    /// What connect_mail would write, and what it has to say.
    struct Plan {
        var writes: [(file: String, key: String, value: String)] = []
        /// A transport key whose value isn't SMTP, so the SMTP settings aren't used.
        var transport: (key: String, file: String?, value: String)?
        /// Where the names came from: "env", "source" or "given".
        var learned = "env"
        var sourceFiles: [String] = []
        /// Every mail-ish key the env files set, with its file (names only).
        var seen: [String] = []
        var files: [String] = []
        var unchanged = false
        /// The SMTP settings (host, port, an smtp:// URL) it found or was given, whatever the transport says.
        var smtpKeys: [String] = []
    }

    /// Plans pointing the app in `dir` at the catcher. `keys` (host, port, secure, url, transport) names the settings;
    /// `file` the env file to write; `switchTransport` sets a non-SMTP transport key to SMTP.
    static func plan(_ dir: String, port: UInt16, file given: String? = nil, keys: [String: String] = [:], switchTransport: Bool = false, packageJSON: String? = nil) -> Plan {
        let files = read(dir, laravel: false)
        var p = Plan()
        p.files = files.map(\.name)
        for f in files { for k in f.keys where mailish(k) || transportKeys.contains(k) { p.seen.append("\(k) (\(f.name))") } }
        let all = Set(files.flatMap(\.keys))

        var fromSource = Set<String>()
        var prefixes: [String] = [], urls: [String] = [], transports: [String] = [], secures: [String] = []
        func learn(_ names: [String], values: (String) -> String?) {
            for k in names {
                if let pre = prefix(k), !prefixes.contains(pre) { prefixes.append(pre) }
                if isURLKey(k, value: values(k)), !urls.contains(k) { urls.append(k) }
                if transportKeys.contains(k), !transports.contains(k) { transports.append(k) }
            }
        }
        if !keys.isEmpty {
            p.learned = "given"
            for (role, k) in keys {
                switch role {
                case "url": urls.append(k)
                case "transport": transports.append(k)
                case "secure": secures.append(k)
                default: break
                }
            }
        } else {
            learn(files.flatMap(\.keys)) { effective(files, $0)?.value }
            if prefixes.isEmpty && urls.isEmpty {
                let s = sourceKeys(dir)
                learn(s.keys) { effective(files, $0)?.value }
                if !prefixes.isEmpty || !urls.isEmpty { p.learned = "source"; p.sourceFiles = s.files; fromSource = Set(s.keys) }
            }
        }

        // Where a key not set anywhere yet goes: the file asked for, else the one that wins, else a new one.
        let fallback: String = given ?? files.first?.name ?? {
            let pkg = packageJSON ?? (try? String(contentsOfFile: dir + "/package.json", encoding: .utf8)) ?? ""
            return pkg.contains("\"next\"") || pkg.contains("\"vite\"") ? ".env.local" : ".env"
        }()
        var targets: [(key: String, value: String, anchor: String?)] = []
        if !keys.isEmpty {
            if let h = keys["host"] { targets.append((h, host, nil)) }
            if let pt = keys["port"] { targets.append((pt, String(port), keys["host"])) }
            for s in secures { targets.append((s, "false", keys["host"] ?? keys["port"])) }
        }
        for pre in prefixes {
            let h = pre + "HOST", pt = pre + "PORT"
            let anchor = all.contains(h) ? h : pt
            targets.append((h, host, anchor)); targets.append((pt, String(port), anchor))
            for (s, v) in [("SECURE", "false"), ("USE_TLS", "False"), ("USE_SSL", "False")] where all.contains(pre + s) || fromSource.contains(pre + s) {
                targets.append((pre + s, v, anchor))
            }
        }
        p.smtpKeys = targets.map(\.key)
        for u in urls {
            let current = effective(files, u)?.value ?? ""
            if current.isEmpty || current.lowercased().hasPrefix("smtp") {
                p.smtpKeys.append(u)
                targets.append((u, catcherURL(current, port: port) ?? "smtp://\(host):\(port)", nil))
            } else if p.transport == nil {
                p.transport = (u, effective(files, u)?.file, current.components(separatedBy: "://").first ?? current)
                if switchTransport { targets.append((u, "smtp://\(host):\(port)", nil)) }
            }
        }
        for t in transports {
            guard let (f, v) = effective(files, t).map({ ($0.file, $0.value) }), !smtpTransport(v) else { continue }
            if p.transport == nil { p.transport = (t, f, v) }
            if switchTransport { targets.append((t, t == "EMAIL_BACKEND" ? "django.core.mail.backends.smtp.EmailBackend" : "smtp", nil)) }
        }

        var unchanged = !targets.isEmpty
        for t in targets {
            let now = effective(files, t.key)
            let file = given ?? now?.file ?? t.anchor.flatMap { effective(files, $0)?.file } ?? fallback
            if now?.value == t.value, given == nil || now?.file == given { continue }
            unchanged = false
            if !p.writes.contains(where: { $0.key == t.key && $0.file == file }) { p.writes.append((file, t.key, t.value)) }
        }
        p.unchanged = unchanged && (p.transport == nil || switchTransport)
        return p
    }
}
