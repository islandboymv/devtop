import Foundation

extension DevtopTools {
    /// Domains, mail and .env: what an assistant needs to set a project up the way the app does.
    static func setupTools(_ env: Env) -> [MCPTool] {
        let project: [String: any Sendable] = ["type": "string", "description": "The project's folder name, such as shop. Leave out to use the project the folder below is in."]
        let folder: [String: any Sendable] = ["type": "string", "description": "The folder you are working in; Devtop picks the project (and the part) it belongs to."]
        let part: [String: any Sendable] = ["type": "string", "description": "One part of the project: its name in Devtop (web, api) or its folder (backend). Leave out for all of them."]
        let domain: [String: any Sendable] = ["type": "string", "description": "The local domain, such as shop.test or *.shop.test."]
        return [
            MCPTool("add_domain", "Give a local port a domain such as shop.test, served by Devtop with HTTPS (or HTTP only). Name a project, and its part, to show it on that project's card; the part's port is used when no port or url is given. Several at once: `domains`, a list of {domain, port or url, part, http_only} (project and folder apply to all). Says whether each port answers, and which env settings (names only) still point at that port, in this part and the project's other parts.",
                    changes: true, properties: ["domain": domain,
                                                "domains": ["type": "array", "description": "Several domains in one call, instead of `domain`.",
                                                            "items": ["type": "object", "properties": ["domain": domain,
                                                                                                       "port": ["type": "integer"], "url": ["type": "string"],
                                                                                                       "part": ["type": "string"], "http_only": ["type": "boolean"]],
                                                                      "required": ["domain"]]],
                                                "port": ["type": "integer", "description": "The port on this Mac it sends to."],
                                                "url": ["type": "string", "description": "Instead of a port: where it sends to, such as http://127.0.0.1:8000."],
                                                "http_only": ["type": "boolean", "description": "Serve it over plain HTTP. HTTPS from Devtop's own certificate authority is the default."],
                                                "project": project, "folder": folder,
                                                "part": ["type": "string", "description": "The part of the project the domain is for, such as web or api."]]) { a in
                try addDomains(a, env)
            },
            MCPTool("remove_domain", "Remove a local domain from Devtop. The app it pointed at keeps running.",
                    changes: true, properties: ["domain": domain], required: ["domain"]) { a in
                try removeDomain(a)
            },
            MCPTool("test_domain", "Check a local domain end to end: whether the name resolves, its certificate, whether the app behind it answers, and Devtop's proxy, with a fix for whatever fails.",
                    properties: ["domain": domain], required: ["domain"]) { a in
                try testDomain(a, env)
            },
            MCPTool("connect_mail", "Send a project's email to Devtop's mail catcher (SMTP 127.0.0.1:8135), so sign-up and password-reset mail can be read with read_mail and nothing reaches real inboxes. Laravel gets MAIL_MAILER=smtp and MAIL_* in .env. Other apps keep the names they use (MAIL_*, SMTP_*, EMAIL_*, a MAILER_DSN-style URL), changed in the env file that wins (.env.development.local, .env.local, .env.development, .env); with none set, the names come from the code. When it can't tell, nothing is written and it says what it found: then give `keys` and `file`. A transport setting that isn't SMTP (MAIL_TRANSPORT=graph, MAILER_DSN=resend+api://…, EMAIL_BACKEND…) is reported with the key to switch, and changed only with switch_transport. An app that only sends through a provider's HTTP API (Microsoft Graph, Resend, Postmark, SendGrid, Mailgun, SES…, found from key and package names) is told so, with that provider's usual way to test without real inboxes. Values are never shown. Devtop keeps a copy of each file. Restart the part afterwards.",
                    changes: true, properties: ["project": project, "folder": folder, "part": part,
                                                "file": ["type": "string", "description": "The env file in the part's folder to write, such as .env.local. Leave out to use the one that holds the settings."],
                                                "keys": ["type": "object", "description": "The setting names the app reads, when Devtop can't tell: host, port, and optionally secure, url (an smtp:// URL setting) and transport.",
                                                         "properties": ["host": ["type": "string"], "port": ["type": "string"], "secure": ["type": "string"], "url": ["type": "string"], "transport": ["type": "string"]]],
                                                "switch_transport": ["type": "boolean", "description": "Also set a transport setting that isn't SMTP (MAIL_TRANSPORT, MAIL_DRIVER, MAILER, EMAIL_BACKEND…) to SMTP."]]) { a in
                try connectMail(a, env)
            },
            MCPTool("check_env", "Is the project's .env complete? For each part: settings its .env.example names that .env lacks, empty settings, ones still holding the example's placeholder, and runtime versions (node, php…) that don't match what the project asks for. Only key names are shown, never values.",
                    properties: ["project": project, "folder": folder, "part": part]) { a in
                try checkEnv(a, env)
            },
            MCPTool("fill_env_from_example", "Create a part's .env from its .env.example, or add the settings .env lacks with the example's values, like the Fix button on the project's Health card. Existing settings are never changed; Devtop keeps a copy of the old .env. Fill in real values afterwards.",
                    changes: true, properties: ["project": project, "folder": folder, "part": part]) { a in
                try fillEnv(a, env)
            },
        ]
    }

    // MARK: - Domains

    static let domainsOff = "Devtop's local domains aren't set up or devtopd isn't running. The developer has to run setup in Devtop › Domains (it asks for their admin password); don't try to set it up yourself."

    /// "shop.test", "https://Shop.test/", "shop.test:443/path" all mean shop.test.
    static func domainName(_ raw: String) -> String {
        var h = raw.trimmingCharacters(in: .whitespaces)
        if let r = h.range(of: "://") { h = String(h[r.upperBound...]) }
        if let slash = h.firstIndex(of: "/") { h = String(h[..<slash]) }
        return DomainName.normalize(h)
    }

    /// Runs a devtopd call, turning "not running" into words an assistant can pass on.
    static func daemon<T>(_ work: () throws -> T) throws -> T {
        do { return try work() } catch DaemonClient.Failure.offline { throw ToolFailure(domainsOff) } catch let e as DaemonClient.Failure { throw ToolFailure(e.localizedDescription) }
    }

    /// The route add_domain would save, checked the way the app and `devtop domains add` check it. No network.
    static func domainRoute(_ a: [String: Any], _ env: Env) throws -> DomainRoute {
        guard let raw = a.string("domain") else { throw ToolFailure("Give the domain, such as shop.test.") }
        let name = domainName(raw)
        guard DomainName.valid(name, wildcard: true) else { throw ToolFailure("\(raw) isn't a domain Devtop can serve. Use letters, digits and hyphens with at least two labels, such as shop.test or *.shop.test.") }
        var port = a.int("port").flatMap(UInt16.init(exactly:))
        if a.int("port") != nil, port == nil || port == 0 { throw ToolFailure("\(a.int("port")!) isn't a port number.") }
        var root: String?, partName: String?
        if a.string("project") != nil || a.string("folder") != nil || a.string("part") != nil {
            let st = try stack(a, env)
            root = st.root
            if let p = a.string("part") {
                guard let sp = st.parts.first(where: { $0.name.lowercased() == p.lowercased() }) ?? st.parts.first(where: { $0.folder == p }) else {
                    throw ToolFailure("\(st.name) has no part called \(p). Parts: \(st.parts.map(\.name).joined(separator: ", "))")
                }
                partName = sp.name
                if port == nil, a.string("url") == nil { port = sp.port }
            } else if let port {
                partName = st.parts.first { $0.port == port }?.name
            } else if a.string("url") == nil {
                let withPorts = st.parts.filter { $0.port != nil }
                guard withPorts.count == 1 else {
                    throw ToolFailure(withPorts.isEmpty ? "\(st.name) has no part with a port. Give the port." : "\(st.name) has several parts (\(withPorts.map { "\($0.name) :\($0.port!)" }.joined(separator: ", "))). Say which one with `part`, or give the port.")
                }
                partName = withPorts[0].name; port = withPorts[0].port
            }
        }
        let target: String
        if let u = a.string("url") {
            target = u.trimmingCharacters(in: .whitespaces)
        } else if let port {
            target = "http://127.0.0.1:\(port)"
        } else {
            throw ToolFailure("Give the port it sends to, or a url.")
        }
        // Linked to a project, the app keeps the Host header, as the project's card does.
        let r = DomainRoute(domain: name, target: target, tls: a.bool("http_only") ? .none : .local, preserveHost: root != nil, project: root, part: partName)
        if let problem = r.problems().first { throw ToolFailure(problem) }
        return r
    }

    static func addDomain(_ a: [String: Any], _ env: Env, client: DaemonClient = DaemonClient()) throws -> String {
        let r = try domainRoute(a, env)
        let routes = try daemon { try client.routes() }
        return try addRoute(r, existing: routes, env, client: client)
    }

    /// add_domain with `domains`: each checked first, then added one by one, with a line for each.
    static func addDomains(_ a: [String: Any], _ env: Env, client: DaemonClient = DaemonClient()) throws -> String {
        guard let list = a["domains"] as? [Any] else { return try addDomain(a, env, client: client) }
        if list.isEmpty { throw ToolFailure("`domains` is empty. Give at least one {domain, port}.") }
        var out: [String] = [], ready: [DomainRoute] = []
        for (i, raw) in list.enumerated() {
            guard var item = raw as? [String: Any] else { out.append("Item \(i + 1): give an object such as {\"domain\": \"shop.test\", \"port\": 4000}."); continue }
            for k in ["project", "folder", "http_only"] where item[k] == nil { item[k] = a[k] }
            let label = item.string("domain") ?? "Item \(i + 1)"
            do {
                let r = try domainRoute(item, env)
                if ready.contains(where: { $0.domain == r.domain }) { out.append("\(r.domain): given twice; added once."); continue }
                ready.append(r)
            } catch { out.append("\(label): not added. \(error.localizedDescription)") }
        }
        if ready.isEmpty { throw ToolFailure(out.joined(separator: "\n")) }
        let routes: [DomainRoute]
        do { routes = try daemon { try client.routes() } } catch { throw ToolFailure(([error.localizedDescription] + out).joined(separator: "\n")) }
        var results: [String] = []
        for r in ready {
            do { results.append(try addRoute(r, existing: routes, env, client: client)) } catch { results.append("\(r.domain): not added. \(error.localizedDescription)") }
        }
        return (results + out).joined(separator: "\n")
    }

    static func addRoute(_ r: DomainRoute, existing routes: [DomainRoute], _ env: Env, client: DaemonClient) throws -> String {
        if let old = routes.first(where: { $0.domain == r.domain }) {
            throw ToolFailure("\(r.domain) already exists and goes to \(old.target)\(old.project.map { " for \(($0 as NSString).lastPathComponent)" } ?? ""). Remove it first with remove_domain to point it elsewhere.")
        }
        let made = try daemon { try client.add(r) }
        let settings = (try? client.status())?.settings ?? .load()
        let forwarded = (try? LocalDomainsHelper.status()).map { $0.aliased && $0.forwarding } ?? false
        let url = made.url(settings, forwarded: forwarded)
        var out = "Added \(url) → \(made.target)"
        if let p = made.project { out += " for \((p as NSString).lastPathComponent)\(made.part.map { " · \($0)" } ?? "")" }
        out += "."
        if let port = made.localPort {
            out += SystemLookup.connects(host: "127.0.0.1", port: port, timeout: 0.3)
                ? " Port \(port) answers."
                : " Nothing answers on port \(port) yet; start the app, then open the address."
            if let root = made.project, let st = env.stacks().first(where: { $0.root == root }),
               let refs = portReferences(st, port: port, part: made.part, url: url) { out += " " + refs }
        }
        if made.secure, made.project != nil { out += " Browsers trust it; a part whose own server code calls https://\(made.domain) (an SSO issuer, a webhook) needs update_project trust_devtop_ca for Node." }
        if made.secure, LocalDomainsInstaller.trusted() == false { out += " The browser won't trust its HTTPS until the developer trusts Devtop's certificate authority in Devtop › Domains." }
        return out
    }

    /// The env settings (names only) in the project's parts whose values still point at this port on this Mac
    /// (NEXTAUTH_URL=http://localhost:4000, APP_URL, LOGTO_ENDPOINT…): the part the domain is for first, then the others.
    static func portReferences(_ st: Stack, port: UInt16, part: String?, url: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: #"(?i)(?:localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1\]):\#(port)(?![0-9])"#) else { return nil }
        let own = part.flatMap { p in st.parts.first { $0.name == p }?.folder }
        let folders = Array(Set(ProjectPart.read(st.root).map(\.folder) + st.parts.map(\.folder))).sorted { ($0 == own ? 0 : 1, $0) < ($1 == own ? 0 : 1, $1) }
        var mine: [String] = [], others: [String] = []
        for f in folders {
            let d = dir(st, f)
            var perFile: [String] = []
            for name in [".env.development.local", ".env.local", ".env.development", ".env"] {
                guard let text = try? String(contentsOfFile: d + "/" + name, encoding: .utf8) else { continue }
                let values = EnvSecrets.values(text)
                let keys = EnvSecrets.keys(text).filter { k in
                    let v = values[k] ?? ""
                    return re.firstMatch(in: v, range: NSRange(v.startIndex..., in: v)) != nil
                }
                if !keys.isEmpty { perFile.append("\(keys.joined(separator: ", ")) (\(name))") }
            }
            guard !perFile.isEmpty else { continue }
            let where_ = (f.isEmpty ? "the project's root" : f) + ": " + perFile.joined(separator: "; ")
            if f == own || own == nil { mine.append(where_) } else { others.append(where_) }
        }
        if mine.isEmpty && others.isEmpty { return nil }
        var out = "Settings that still point at port \(port) on this Mac (names only):"
        if !mine.isEmpty { out += " " + mine.joined(separator: "; ") + "." }
        if !others.isEmpty { out += " In \(st.name)'s other parts: " + others.joined(separator: "; ") + "." }
        out += " The app still works on its port; a real switch to \(url) would mean changing those, and the redirect URIs registered with any sign-in provider. Devtop didn't change them."
        return out
    }

    static func removeDomain(_ a: [String: Any], client: DaemonClient = DaemonClient()) throws -> String {
        guard let raw = a.string("domain") else { throw ToolFailure("Give the domain, such as shop.test.") }
        let name = domainName(raw)
        let routes = try daemon { try client.routes() }
        guard let r = routes.first(where: { $0.domain == name }) else {
            throw ToolFailure("There's no local domain called \(name).\(routes.isEmpty ? "" : " Domains: " + routes.map(\.domain).joined(separator: ", "))")
        }
        try daemon { try client.remove(r.id) }
        return "Removed \(r.domain). It no longer sends to \(r.target)."
    }

    static func testDomain(_ a: [String: Any], _ env: Env, client: DaemonClient = DaemonClient()) throws -> String {
        guard let raw = a.string("domain") else { throw ToolFailure("Give the domain, such as shop.test.") }
        let t = try daemon { try client.test(domainName(raw)) }
        var text = domainTestText(t)
        // The domain sends the browser to localhost: name the settings that still hold that address.
        if let port = t.redirectPort {
            let route = (try? client.routes())?.first { $0.domain == t.domain }
            let st = env.stacks().first { $0.root == route?.project } ?? env.stacks().first { $0.parts.contains { $0.ports.contains(port) } }
            if let st, let refs = portReferences(st, port: port, part: nil, url: "https://" + t.domain) { text += "\n" + refs }
        }
        return text
    }

    static func domainTestText(_ t: DomainTest) -> String {
        var lines = ["\(t.domain): \(t.ok ? "everything works" : "needs attention")\(t.target.map { " (goes to \($0))" } ?? "")"]
        for k in t.checks {
            lines.append("\(k.state == .ok ? "OK" : k.state == .skipped ? "SKIPPED" : "FAILED") \(k.name): \(k.message)")
            if k.state == .failed, let f = k.fix { lines.append("  Fix: \(f)") }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Parts' folders

    /// The project's app folders (relative; "" is the root) the arguments pick: a part named by its Devtop name or
    /// its folder, else the part `folder` is inside, else every part.
    static func partFolders(_ st: Stack, _ a: [String: Any]) throws -> [String] {
        let found = ProjectPart.read(st.root).map(\.folder)
        if let p = a.string("part") {
            let want = p.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")).lowercased()
            if let sp = st.parts.first(where: { $0.name.lowercased() == want }) { return [sp.folder] }
            if let f = found.first(where: { $0.lowercased() == want || ($0 as NSString).lastPathComponent.lowercased() == want }) { return [f] }
            if want.isEmpty || want == "." { return [""] }
            let names = Array(Set(st.parts.map(\.name) + found.filter { !$0.isEmpty })).sorted()
            throw ToolFailure("\(st.name) has no part called \(p). Parts: \(names.joined(separator: ", "))")
        }
        if let f = a.string("folder").map({ URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL.path }), f.hasPrefix(st.root + "/") {
            let rel = String(f.dropFirst(st.root.count + 1))
            let folders = Set(found + st.parts.map(\.folder)).filter { !$0.isEmpty }
            if let inside = folders.filter({ rel == $0 || rel.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) { return [inside] }
        }
        return found
    }
    static func dir(_ st: Stack, _ folder: String) -> String { folder.isEmpty ? st.root : st.root + "/" + folder }
    static func label(_ st: Stack, _ folder: String) -> String { folder.isEmpty ? st.name : st.name + " · " + folder }

    // MARK: - Mail

    /// The .env lines that send an app's mail to Devtop's inbox, as the app writes them: Laravel's MAIL_* (switching a
    /// log or array mailer to smtp), else the common SMTP_* ones. A non-Laravel app whose .env already uses MAIL_* or
    /// Django's EMAIL_* gets those pointed here too, so the names it reads change.
    public static func mailLines(laravel: Bool, existing: String = "") -> [String] {
        let port = mailPort
        if laravel { return ["MAIL_MAILER=smtp", "MAIL_HOST=127.0.0.1", "MAIL_PORT=\(port)", "MAIL_USERNAME=null", "MAIL_PASSWORD=null", "MAIL_ENCRYPTION=null"] }
        var lines = ["SMTP_HOST=127.0.0.1", "SMTP_PORT=\(port)", "SMTP_SECURE=false"]
        let have = Set(EnvCheck.keys(existing))
        for (host, portKey) in [("MAIL_HOST", "MAIL_PORT"), ("EMAIL_HOST", "EMAIL_PORT")] where have.contains(host) || have.contains(portKey) {
            lines += ["\(host)=127.0.0.1", "\(portKey)=\(port)"]
        }
        if have.contains("MAIL_MAILER") { lines.append("MAIL_MAILER=smtp") }
        return lines
    }
    static let mailPort: UInt16 = 8135

    /// Where an app's mail goes, from the .env files it reads.
    static func mailSetting(_ dir: String) -> MailSetting? {
        MailSetting.parse([".env", ".env.development", ".env.local", ".env.development.local"].compactMap { try? String(contentsOfFile: dir + "/" + $0, encoding: .utf8) }.joined(separator: "\n"))
    }
    static func describe(_ m: MailSetting?) -> String {
        guard let m else { return "no mail settings" }
        if m.sendsTo(port: mailPort) { return "Devtop's mail catcher (127.0.0.1:\(mailPort))" }
        switch m.mailer {
        case "log": return "the log (mailer log)"
        case "array": return "memory only (mailer array)"
        case "smtp": return "SMTP \(m.host ?? "?"):\(m.port.map(String.init) ?? "?")"
        default: return "\(m.mailer)\(m.host.map { " (\($0))" } ?? "")"
        }
    }

    /// The window's Send Its Mail to Devtop for an app that isn't Laravel: the same edit connect_mail makes (the
    /// settings it already reads, in the env file that wins). The answer says what changed, or why nothing did.
    public static func sendAppMailToDevtop(root: String, folder dir: String, name: String) -> (changed: Bool, message: String) {
        do {
            let text = try connectAppMail([:], st: Stack(root: root, parts: []), dir: dir, name: name)
            // Worded for the window: no tool names.
            let shown = text.replacingOccurrences(of: "; read it with read_mail", with: "").replacingOccurrences(of: " (restart_project)", with: "")
                .replacingOccurrences(of: "Call connect_mail again with `keys` naming them", with: "Set them by hand")
            return (!text.contains("nothing was written") && !text.contains("Nothing changed"), shown)
        } catch { return (false, error.localizedDescription) }
    }

    static func connectMail(_ a: [String: Any], _ env: Env) throws -> String {
        let st = try stack(a, env)
        var folders = try partFolders(st, a)
        if folders.count > 1 {
            // The part that sends mail: a Laravel app, else the one with mail settings.
            var senders = folders.filter { FileManager.default.fileExists(atPath: dir(st, $0) + "/artisan") || mailSetting(dir(st, $0)) != nil }
            // Else the one that sends through a provider's API, to say so.
            if senders.isEmpty { senders = folders.filter { !MailAPI.detect(dir(st, $0), files: MailEnv.read(dir(st, $0), laravel: false)).found.isEmpty } }
            guard senders.count == 1 else {
                throw ToolFailure("\(st.name) has several parts (\(folders.map { $0.isEmpty ? "(root)" : $0 }.joined(separator: ", "))). Say which one sends the mail with `part`.")
            }
            folders = senders
        }
        guard let f = folders.first else { throw ToolFailure("\(st.name) has no app folder to set up.") }
        let d = dir(st, f), name = label(st, f)
        let laravel = FileManager.default.fileExists(atPath: d + "/artisan")
        if !laravel { return try connectAppMail(a, st: st, dir: d, name: name) }
        let before = mailSetting(d)
        if before?.sendsTo(port: mailPort) == true { return "\(name) already sends its mail to Devtop's mail catcher. Nothing changed." }
        let existing = (try? String(contentsOfFile: d + "/.env", encoding: .utf8)) ?? ""
        let lines = mailLines(laravel: laravel, existing: existing)
        do { try DBTools.applyEnv(root: st.root, lines: lines, folder: d) } catch { throw ToolFailure("Couldn't write \(name)'s .env: \(error.localizedDescription)") }
        let after = mailSetting(d)
        var out = "\(name) sent its mail to \(describe(before)); its .env now sets \(lines.compactMap { $0.split(separator: "=").first.map(String.init) }.joined(separator: ", "))."
        if let m = before?.mailer, let api = MailAPI.provider(forValue: m) {
            out += " MAIL_MAILER picked \(api.name)'s API before, which Devtop's catcher can't receive; it is smtp now. Set it back to \(MailAPI.shown(m) ?? api.id) to send real mail again."
        }
        if after?.sendsTo(port: mailPort) == true {
            out += " Mail now goes to Devtop's mail catcher; read it with read_mail."
        } else {
            out += " Its settings still say \(describe(after)): a setting such as MAILER_DSN wins, so check how the app reads its mail settings."
        }
        out += " Devtop kept a copy of the old .env. Restart \(name) (restart_project) to pick it up."
        return out
    }

    /// connect_mail for anything but Laravel: the names the app already uses, in the file that holds them.
    static func connectAppMail(_ a: [String: Any], st: Stack, dir d: String, name: String) throws -> String {
        var file: String?
        if let raw = a.string("file") {
            let n = raw.trimmingCharacters(in: .whitespaces)
            guard n.hasPrefix(".env"), !n.hasSuffix(".example"), !n.contains("/"), n != ".env.devtop", n != EnvSecrets.teamFile else {
                throw ToolFailure("`file` is the env file in the part's folder to write, such as .env.local.")
            }
            file = n
        }
        var keys: [String: String] = [:]
        if let given = a["keys"] as? [String: Any] {
            for (role, v) in given {
                guard ["host", "port", "secure", "url", "transport"].contains(role), let k = v as? String, !k.isEmpty else { continue }
                guard EnvSecrets.isValidKey(k) else { throw ToolFailure("\(k) isn't a setting name.") }
                keys[role] = k
            }
            if keys.isEmpty { throw ToolFailure("`keys` names the settings, such as {\"host\": \"MAIL_HOST\", \"port\": \"MAIL_PORT\"}.") }
        }
        let before = mailSetting(d)
        let p = MailEnv.plan(d, port: mailPort, file: file, keys: keys, switchTransport: a.bool("switch_transport"))
        let api = MailAPI.detect(d, files: MailEnv.read(d, laravel: false))
        func isURL(_ k: String) -> Bool { MailEnv.urlKeys.contains(k) || k.hasSuffix("_URL") || k.hasSuffix("_DSN") }
        /// "graph (Microsoft Graph's API)", or only the provider when the value isn't a plain word.
        func through(_ value: String) -> String {
            let provider = MailAPI.provider(forValue: value).map { $0.name + "'s API" }
            switch (MailAPI.shown(value), provider) {
            case let (v?, p?): return "\(v) (\(p))"
            case let (v?, nil): return v
            case let (nil, p?): return p
            default: return "something other than SMTP"
            }
        }
        func transportNote(_ t: (key: String, file: String?, value: String)) -> String {
            let set = t.key == "EMAIL_BACKEND" ? "django.core.mail.backends.smtp.EmailBackend" : isURL(t.key) ? "smtp://127.0.0.1:\(mailPort)" : "smtp"
            return " \(t.key)\(t.file.map { " (in \($0))" } ?? "") says mail goes through \(through(t.value)), not SMTP, so the app doesn't use these SMTP settings. To send to Devtop, \(t.key) has to be \(set): call connect_mail again with switch_transport: true to set it (Devtop keeps a copy), or change it yourself."
        }
        /// Provider settings no transport setting picks: maybe left over, maybe what the app really sends through.
        func apiNote() -> String {
            let loose = api.found.filter { $0.pickedBy == nil && $0.provider.name != p.transport.flatMap({ MailAPI.provider(forValue: $0.value) })?.name }
            guard !loose.isEmpty else { return "" }
            return " It also has settings or packages for " + loose.map { "\($0.provider.name) (\($0.evidence.prefix(3).joined(separator: ", ")))" }.joined(separator: "; ")
                + ": mail the app sends through that API doesn't reach Devtop's catcher."
        }
        if p.unchanged {
            return "\(name) already sends its mail to Devtop's mail catcher. Nothing changed." + apiNote()
        }
        // A switch that picks an API, but no SMTP host and port to send to once it says SMTP.
        if let t = p.transport, !isURL(t.key), p.smtpKeys.isEmpty {
            return "\(name): \(t.key)\(t.file.map { " (in \($0))" } ?? "") says mail goes through \(through(t.value)), not SMTP, so Devtop's catcher can't receive it as it is. "
                + "\(t.key) is the setting to switch, to \(t.key == "EMAIL_BACKEND" ? "django.core.mail.backends.smtp.EmailBackend" : "smtp"), but Devtop can't tell which SMTP host and port settings the app reads then. "
                + "Call connect_mail again with switch_transport: true and `keys` naming them, such as {\"host\": \"SMTP_HOST\", \"port\": \"SMTP_PORT\", \"transport\": \"\(t.key)\"}. Nothing was written."
        }
        if p.writes.isEmpty {
            if let t = p.transport { return "\(name): its SMTP settings already point at Devtop's mail catcher." + transportNote(t) + " Nothing changed." }
            // Nothing SMTP at all: an app that sends through a provider's API.
            if !api.found.isEmpty {
                let evidence = api.found.flatMap { $0.evidence }.prefix(6).joined(separator: ", ")
                let switches = MailEnv.transportKeys.filter { MailEnv.effective(MailEnv.read(d, laravel: false), $0) != nil }
                if api.apiOnly && switches.isEmpty {
                    var out = "\(name) sends its mail through \(api.names) (\(evidence)), not SMTP, so Devtop's mail catcher can't receive it. Nothing was written."
                    let options = api.found.compactMap { f in f.provider.devOption.map { "\(f.provider.name): \($0)" } }
                    out += options.isEmpty ? " There is no SMTP setting to point here; to catch its mail locally the app would need an SMTP option (nodemailer, or a transport setting) for development." : " For development: " + options.joined(separator: ". ") + "."
                    return out
                }
                var out = "\(name) has settings or packages for \(api.names) (\(evidence)), which Devtop's catcher can't receive"
                if !switches.isEmpty { out += ", and \(switches.joined(separator: ", ")) to choose how mail is sent: that is the setting to switch to smtp" }
                if !api.smtpPackages.isEmpty { out += ", and \(api.smtpPackages.joined(separator: ", ")), which can send over SMTP" }
                out += ". Devtop can't tell which SMTP host and port settings the app reads, so nothing was written. Call connect_mail again with `keys` naming them, such as {\"host\": \"SMTP_HOST\", \"port\": \"SMTP_PORT\"}"
                out += switches.isEmpty ? "" : ", with switch_transport: true and \"transport\": \"\(switches[0])\""
                return out + ", and `file` for the env file to write (such as .env.local)."
            }
            var out = "\(name): Devtop can't tell which settings this app reads for its SMTP server, so nothing was written."
            out += p.files.isEmpty ? " It has no env file (\(MailEnv.files(laravel: false).joined(separator: ", ")))." : " Env files: \(p.files.joined(separator: ", "))."
            out += p.seen.isEmpty ? " None of them has mail settings, and its source doesn't read any (MAIL_HOST, SMTP_PORT…)." : " Mail settings in them: \(p.seen.joined(separator: ", "))."
            out += " Call connect_mail again with `keys` naming them, such as {\"host\": \"MAIL_HOST\", \"port\": \"MAIL_PORT\", \"secure\": \"MAIL_SECURE\"}, and `file` for the env file to write (such as .env.local)."
            return out
        }
        var byFile: [String: [String]] = [:], order: [String] = []
        for w in p.writes {
            if byFile[w.file] == nil { order.append(w.file) }
            byFile[w.file, default: []].append(EnvSecrets.line(w.key, w.value))
        }
        let created = order.filter { !FileManager.default.fileExists(atPath: d + "/" + $0) }
        for fn in order {
            do { try EnvSecrets.writeLines(d, byFile[fn]!, root: st.root, file: fn) } catch { throw ToolFailure("Couldn't write \(name)'s \(fn): \(error.localizedDescription)") }
        }
        var out = "\(name) sent its mail to \(describe(before)). Set "
        out += order.map { fn in "\(byFile[fn]!.compactMap(EnvSecrets.lineKey).joined(separator: ", ")) in \(fn)\(created.contains(fn) ? " (new)" : "")" }.joined(separator: "; ")
        switch p.learned {
        case "source": out += ", the names its code reads (\(p.sourceFiles.prefix(3).joined(separator: ", ")))"
        case "given": out += ", the names you gave"
        default: out += ", where the app reads them from"
        }
        out += "."
        // Whatever wins now, after writing.
        let files = MailEnv.read(d, laravel: false)
        let lost = p.writes.compactMap { w -> String? in
            guard let e = MailEnv.effective(files, w.key), e.value != w.value else { return nil }
            return "\(w.key) (\(e.file) wins)"
        }
        if !lost.isEmpty {
            out += " These are set again in a file the app reads first, so they don't take effect: \(lost.joined(separator: ", "))."
        } else if let t = p.transport, !a.bool("switch_transport") {
            out += transportNote(t)
        } else {
            out += " Mail now goes to Devtop's mail catcher (127.0.0.1:\(mailPort)); read it with read_mail. Username and password are left as they are; the catcher accepts any."
            out += apiNote()
        }
        out += " Devtop kept a copy of each file it changed. Restart \(name) (restart_project) to pick it up."
        return out
    }

    // MARK: - .env

    struct EnvReport: Equatable {
        var folder: String
        var example: String?
        var hasEnv: Bool
        var missing: [String] = []
        /// Empty in .env though the example gives a value.
        var empty: [String] = []
        /// Empty in both, usually fine (optional services, passwords for local servers).
        var emptyToo: [String] = []
        var placeholders: [String] = []
        var versions: [EnvCheck.Version] = []
        var ok: Bool { (example == nil || hasEnv) && missing.isEmpty && empty.isEmpty && placeholders.isEmpty && versions.allSatisfy(\.ok) }
    }

    static func envReport(_ dir: String, folder: String, installed: (String) -> String?) -> EnvReport {
        let c = EnvCheck.check(dir, installed: installed)
        var r = EnvReport(folder: folder, example: c.example, hasEnv: c.hasEnv, missing: c.missing, versions: c.versions)
        let envText = (try? String(contentsOfFile: EnvSecrets.envPath(dir), encoding: .utf8)) ?? ""
        let exText = c.example.flatMap { try? String(contentsOfFile: dir + "/" + $0, encoding: .utf8) } ?? ""
        let values = EnvSecrets.values(envText), example = EnvSecrets.values(exText)
        for k in EnvSecrets.keys(envText) where (values[k] ?? "").isEmpty {
            if !(example[k] ?? "").isEmpty { r.empty.append(k) } else { r.emptyToo.append(k) }
        }
        if !envText.isEmpty, !exText.isEmpty { r.placeholders = ProjectHealth.placeholders(env: envText, example: exText) }
        return r
    }

    static func checkEnv(_ a: [String: Any], _ env: Env, installed: ((String, String) -> String?)? = nil) throws -> String {
        let st = try stack(a, env)
        let ask = installed ?? { tool, dir in EnvCheck.installed(tool, in: dir) }
        var out: [String] = []
        for f in try partFolders(st, a) {
            let d = dir(st, f)
            let r = envReport(d, folder: f, installed: { ask($0, d) })
            var lines = ["\(label(st, f)):"]
            if r.example == nil { lines.append("  No .env.example to compare with.") }
            if !r.hasEnv {
                lines.append(r.example.map { "  No .env yet. fill_env_from_example creates it from \($0)." } ?? "  No .env.")
            }
            if !r.missing.isEmpty { lines.append("  Missing from .env (\(r.example ?? "example") has them): " + r.missing.joined(separator: ", ")) }
            if !r.empty.isEmpty { lines.append("  Empty, though the example gives a value: " + r.empty.joined(separator: ", ")) }
            if !r.placeholders.isEmpty { lines.append("  Still the example's placeholder: " + r.placeholders.joined(separator: ", ")) }
            if !r.emptyToo.isEmpty { lines.append("  Empty here and in the example (often fine): " + r.emptyToo.joined(separator: ", ")) }
            for v in r.versions where !v.ok { lines.append("  \(v.tool) \(v.found ?? "?") is installed, but \(v.file) asks for \(v.wanted).") }
            if r.ok, r.hasEnv { lines.append(r.example.map { "  Has every setting \($0) names." } ?? "  Has a .env.") }
            out.append(lines.joined(separator: "\n"))
        }
        if out.isEmpty { throw ToolFailure("\(st.name) has no app folder to check.") }
        return out.joined(separator: "\n") + "\n(Key names only; values are never shown.)"
    }

    static func fillEnv(_ a: [String: Any], _ env: Env) throws -> String {
        let st = try stack(a, env)
        var out: [String] = []
        for f in try partFolders(st, a) {
            let d = dir(st, f), name = label(st, f)
            let c = EnvCheck.check(d)
            guard let ex = c.example else { out.append("\(name): no .env.example, so nothing to fill from."); continue }
            if !c.hasEnv {
                do { try EnvSecrets.createEnv(d, from: ex, root: st.root) } catch { throw ToolFailure("Couldn't create \(name)'s .env: \(error.localizedDescription)") }
                out.append("\(name): created .env from \(ex) with \(EnvCheck.keys((try? String(contentsOfFile: d + "/.env", encoding: .utf8)) ?? "").count) settings.")
            } else if c.missing.isEmpty {
                out.append("\(name): .env already has every setting \(ex) names.")
            } else {
                do { try DBTools.applyEnv(root: st.root, lines: EnvCheck.exampleLines(d, ex, keys: c.missing), folder: d) } catch { throw ToolFailure("Couldn't write \(name)'s .env: \(error.localizedDescription)") }
                out.append("\(name): added \(c.missing.joined(separator: ", ")) from \(ex). Devtop kept a copy of the old .env.")
            }
        }
        if out.isEmpty { throw ToolFailure("\(st.name) has no app folder to fill.") }
        return out.joined(separator: "\n") + "\nThe new settings hold the example's values: fill in real ones (check_env lists placeholders) and restart the project."
    }
}
