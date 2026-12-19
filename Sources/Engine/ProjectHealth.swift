import Foundation

/// What a project needs before it runs, checked from its files: an .env with every setting the example names,
/// installed dependencies and a Laravel app key. Each problem comes with the command or step that fixes it.
public enum ProjectHealth {
    public enum Fix: Sendable, Equatable {
        case command(String)          // run in the project folder
        case createEnv(from: String)  // copy the example
        case addKeys(example: String, keys: [String])
        case fillSecrets(keys: [String])   // read from 1Password with `op read`
        case importSecrets(file: String)   // decrypt a team secrets file, after the person picks what to write
        case moveOldBackups(files: [String]) // copies of .env earlier Devtop versions left in the project
    }
    public struct Check: Sendable, Equatable, Identifiable {
        public let id: String
        public var title: String
        public var detail: String
        public var ok: Bool
        public var fix: Fix?
        public init(id: String, title: String, detail: String, ok: Bool, fix: Fix? = nil) { self.id = id; self.title = title; self.detail = detail; self.ok = ok; self.fix = fix }
    }

    /// Values parsed from a .env file.
    public static func values(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
            let k = l[..<eq].replacingOccurrences(of: "export ", with: "").trimmingCharacters(in: .whitespaces)
            var v = l[l.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if v.count >= 2, let f = v.first, (f == "\"" || f == "'"), v.last == f { v = String(v.dropFirst().dropLast()) }
            out[k] = v
        }
        return out
    }
    /// Keys whose value is still the example's placeholder ("your-api-key", "changeme", "xxx", "<token>").
    public static func placeholders(env: String, example: String) -> [String] {
        let e = values(env), x = values(example)
        let looks = try! NSRegularExpression(pattern: #"^(your[-_ ]|change[-_ ]?me|xxx+|replace[-_ ]?me|todo|<.+>|\.\.\.|sk_test_x+|insert[-_ ])"#, options: .caseInsensitive)
        return EnvCheck.keys(example).filter { k in
            guard let v = e[k], let ex = x[k], !v.isEmpty, v == ex else { return false }
            return looks.firstMatch(in: v, range: NSRange(v.startIndex..., in: v)) != nil
        }
    }
    /// Keys set differently in two .env files, ignoring ports, addresses and keys only one of them has a value for.
    public static func drift(_ a: String, _ b: String) -> [String] {
        let x = values(a), y = values(b)
        let local = try! NSRegularExpression(pattern: #"(PORT|_URL|_HOST|URL$|DOMAIN|ORIGIN|STATEFUL)"#)
        return x.keys.sorted().filter { k in
            guard let v = x[k], let w = y[k], v != w else { return false }
            return local.firstMatch(in: k, range: NSRange(k.startIndex..., in: k)) == nil
        }
    }
    /// For a linked worktree, the main checkout's folder.
    static func mainWorktree(_ root: String) -> String? {
        guard let t = try? String(contentsOfFile: root + "/.git", encoding: .utf8), t.hasPrefix("gitdir: ") else { return nil }
        let gitdir = t.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let r = gitdir.range(of: "/.git/worktrees/") else { return nil }
        return String(gitdir[..<r.lowerBound])
    }

    /// A Laravel app's views load built assets (@vite, mix(), Inertia's @inertia), or it has built them before.
    static func usesAssets(_ root: String) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: root + "/public/build") || fm.fileExists(atPath: root + "/public/mix-manifest.json") { return true }
        guard let e = fm.enumerator(atPath: root + "/resources/views") else { return false }
        var seen = 0
        while let f = e.nextObject() as? String, seen < 2000 {
            guard f.hasSuffix(".blade.php") else { continue }
            seen += 1
            if let t = try? String(contentsOfFile: root + "/resources/views/" + f, encoding: .utf8),
               t.contains("@vite") || t.contains("mix(") || t.contains("@inertia") { return true }
        }
        return false
    }

    /// The folders to check: the project's own, each app found in it, and wherever its saved parts run.
    public static func folders(_ root: String, parts: [StackPart]) -> [String] {
        var seen = Set<String>()
        return ([""] + ProjectPart.read(root).map(\.folder) + parts.map(\.folder)).filter { f in
            seen.insert(f).inserted && FileManager.default.fileExists(atPath: f.isEmpty ? root : root + "/" + f)
        }
    }
    /// Every file check of a project, each with the folder it's about. The card's badge, the Health page and the tools
    /// all count these, so they agree.
    public static func all(_ root: String, parts: [StackPart]) -> [(check: Check, folder: String)] {
        folders(root, parts: parts).flatMap { f -> [(check: Check, folder: String)] in
            let dir = f.isEmpty ? root : root + "/" + f
            let here = parts.filter { $0.folder == f }
            // Settings a saved part gives its command count as set: Devtop passes them when it starts the part.
            var env = EnvCheck.check(dir) { EnvCheck.installed($0, in: dir) }
            var given = Set(here.flatMap { $0.env?.keys.map { $0 } ?? [] })
            // A workspace's example at the root lists what all its apps need, and each app keeps its own share in its
            // own .env or .env.local: a key set there isn't missing.
            if f.isEmpty {
                for app in ProjectPart.read(root).map(\.folder) where !app.isEmpty {
                    for file in [".env", ".env.local", ".env.development", ".env.development.local"] {
                        if let t = try? String(contentsOfFile: root + "/" + app + "/" + file, encoding: .utf8) { given.formUnion(EnvCheck.keys(t)) }
                    }
                }
            }
            var covered: String?
            if !given.isEmpty, let ex = env.example {
                env.missing.removeAll(where: given.contains)
                let wanted = (try? String(contentsOfFile: dir + "/" + ex, encoding: .utf8)).map(EnvCheck.keys) ?? []
                if !env.hasEnv, !wanted.isEmpty, wanted.allSatisfy(given.contains) { covered = ex; env.example = nil }
            }
            var checks = files(dir, env: env, project: root)
            if let ex = covered {
                checks.insert(Check(id: "env", title: ".env", detail: "None needed: its part in Devtop sets everything \(ex) names", ok: true), at: 0)
            }
            // Run in containers, an app uses the packages and versions inside them, not this Mac's.
            if !here.isEmpty, here.allSatisfy({ $0.command.hasPrefix("docker ") || $0.command.hasPrefix("docker-compose ") }) {
                checks.removeAll { ["node", "composer", "python", "ruby"].contains($0.id) || $0.id.hasPrefix("version-") }
            }
            checks += partChecks(dir, here)
            return checks.map { ($0, f) }
        }
    }
    /// Saved parts whose command won't do what it seems to.
    static func partChecks(_ dir: String, _ parts: [StackPart]) -> [Check] {
        var out: [Check] = []
        let fm = FileManager.default
        for p in parts {
            let c = p.command
            // `npm run dev` that also starts a database server of its own, which fails beside the one this Mac runs.
            if let name = c.range(of: #"(?:npm|pnpm|yarn|bun) run ([\w:.-]+)"#, options: .regularExpression).map({ String(c[$0]).split(separator: " ").last.map(String.init) ?? "" }),
               let script = StackSuggest.script(dir, name), let web = StackSuggest.webOnly(dir, script) {
                out.append(Check(id: "devdb-" + p.name, title: "\(p.name)'s command", detail: "`\(name)` also starts a database server of its own, which stops the app when that port is taken. Its web server alone is `run \(web)`: change the part's command in Edit", ok: false))
            }
            // The port twice: the script pins it and the command adds it again.
            if let r = c.range(of: #" -- (?:-p|--port)[ =]?(\d+)"#, options: .regularExpression), let port = UInt16(String(c[r]).filter(\.isNumber)),
               let name = c.range(of: #"run ([\w:.-]+)"#, options: .regularExpression).map({ String(c[$0]).dropFirst(4) }),
               let script = StackSuggest.script(dir, String(name)), StackSuggest.pinned(script) == port {
                out.append(Check(id: "port2-" + p.name, title: "\(p.name)'s command", detail: "The script already sets port \(port); the command gives it again (\(c)). It works, but `\(c.components(separatedBy: " -- ").first ?? c)` is enough", ok: true))
            }
            // Containers from a published image don't run the code checked out here.
            if c.hasPrefix("docker compose up") || c.hasPrefix("docker-compose up"), fm.fileExists(atPath: dir + "/Dockerfile") {
                let compose = ["compose.yaml", "compose.yml", "docker-compose.yml", "docker-compose.yaml"].compactMap { try? String(contentsOfFile: dir + "/" + $0, encoding: .utf8) }.first ?? ""
                if !compose.isEmpty, !compose.contains("build:") {
                    out.append(Check(id: "image-" + p.name, title: "\(p.name) runs a published image", detail: "The compose file pulls a ready-made image and has no build:, so changes to the code here don't run. Add build: . to run this checkout", ok: false))
                }
            }
            // Vercel Functions in api/ are served by `vercel dev`, not by the framework's own dev server.
            if fm.fileExists(atPath: dir + "/vercel.json") || fm.fileExists(atPath: dir + "/.vercel/project.json"),
               (((try? fm.contentsOfDirectory(atPath: dir + "/api")) ?? []).contains { $0.hasSuffix(".ts") || $0.hasSuffix(".js") }),
               !c.contains("vercel dev"), p.port != nil {
                out.append(Check(id: "vercelapi-" + p.name, title: "Functions in api/", detail: "api/ holds Vercel Functions, which \(c) doesn't serve, so those routes fail here. `npx vercel dev --listen \(p.port.map(String.init) ?? "")` serves the site and them", ok: false))
            }
        }
        return out
    }

    /// package.json names something to install, or a workspace whose packages do.
    static func needsPackages(_ dir: String) -> Bool {
        guard let j = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: dir + "/package.json")))) as? [String: Any] else { return true }
        return ["dependencies", "devDependencies", "optionalDependencies"].contains { !((j[$0] as? [String: Any]) ?? [:]).isEmpty } || isWorkspace(dir)
    }
    /// package.json lists packages the app itself loads while it runs (puppeteer for PDFs, say), not only build tools.
    static func runtimePackages(_ dir: String) -> Bool {
        guard let j = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: dir + "/package.json")))) as? [String: Any] else { return false }
        return !((j["dependencies"] as? [String: Any]) ?? [:]).isEmpty
    }
    static func isWorkspace(_ dir: String) -> Bool {
        if FileManager.default.fileExists(atPath: dir + "/pnpm-workspace.yaml") { return true }
        return ((try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: dir + "/package.json")))) as? [String: Any])?["workspaces"] != nil
    }
    static let locks = ["pnpm-lock.yaml", "yarn.lock", "bun.lockb", "bun.lock", "package-lock.json"]
    /// The app is a package of a workspace further up in the project, which installs for all of them at once. One with a
    /// lock file of its own installs for itself.
    static func inWorkspace(_ dir: String, project: String) -> Bool {
        guard dir.hasPrefix(project + "/"), !locks.contains(where: { FileManager.default.fileExists(atPath: dir + "/" + $0) }) else { return false }
        var up = (dir as NSString).deletingLastPathComponent
        while up == project || up.hasPrefix(project + "/") {
            if isWorkspace(up) { return true }
            up = (up as NSString).deletingLastPathComponent
        }
        return false
    }

    /// ".env.devtop-backup", ".env.local.bak.pre-devtop-mail": names only earlier Devtop versions used.
    public static func isOldBackup(_ name: String) -> Bool {
        name.hasPrefix(".env") && (name.hasSuffix(".devtop-backup") || name.contains(".bak.pre-devtop"))
    }
    /// Moves them into Devtop's backup folder (beside the .env they copied), then removes them from the project.
    public static func moveOldBackups(_ dir: String, _ files: [String]) -> String? {
        for f in files where isOldBackup(f) {
            let path = dir + "/" + f
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let original = dir + "/" + (f.components(separatedBy: ".bak.").first ?? f).replacingOccurrences(of: ".devtop-backup", with: "")
            do { try EnvSecrets.backup(text, of: original); try FileManager.default.removeItem(atPath: path) } catch { return error.localizedDescription }
        }
        return nil
    }
    public static func files(_ root: String, env: EnvCheck.Report, project: String? = nil) -> [Check] {
        let fm = FileManager.default
        func has(_ p: String) -> Bool { fm.fileExists(atPath: root + "/" + p) }
        var out: [Check] = []

        if let ex = env.example {
            if !env.hasEnv {
                out.append(Check(id: "env", title: ".env", detail: "Missing; \(ex) shows what it needs", ok: false, fix: .createEnv(from: ex)))
            } else if !env.missing.isEmpty {
                let k = env.missing
                out.append(Check(id: "env", title: ".env", detail: "\(k.count) \(k.count == 1 ? "setting" : "settings") from \(ex) missing: " + k.prefix(3).joined(separator: ", ") + (k.count > 3 ? "…" : ""),
                                 ok: false, fix: .addKeys(example: ex, keys: k)))
            } else {
                out.append(Check(id: "env", title: ".env", detail: "Has every setting \(ex) names", ok: true))
            }
            if env.hasEnv, let e = Optional([".env", ".env.local"].compactMap { try? String(contentsOfFile: root + "/" + $0, encoding: .utf8) }.joined(separator: "\n")), let x = try? String(contentsOfFile: root + "/" + ex, encoding: .utf8) {
                let left = placeholders(env: e, example: x)
                if !left.isEmpty {
                    out.append(Check(id: "env-values", title: "Settings to fill in",
                                     detail: left.prefix(3).joined(separator: ", ") + (left.count > 3 ? " and \(left.count - 3) more" : "") + " still \(left.count == 1 ? "has its" : "have their") example value",
                                     ok: false))
                }
            }
        }
        // Values that live in 1Password, and a team secrets file that can fill what's missing.
        let refs = EnvSecrets.unfilled(root)
        if !refs.isEmpty {
            let k = refs.map(\.key)
            out.append(Check(id: "secrets", title: "1Password",
                             detail: "\(k.count) \(k.count == 1 ? "setting" : "settings") to fill: " + k.prefix(3).joined(separator: ", ") + (k.count > 3 ? "…" : ""),
                             ok: false, fix: .fillSecrets(keys: k)))
        }
        if has(EnvSecrets.teamFile), !env.hasEnv || !env.missing.isEmpty {
            out.append(Check(id: "secrets-file", title: "Team secrets", detail: "\(EnvSecrets.teamFile) can fill missing settings",
                             ok: false, fix: .importSecrets(file: EnvSecrets.teamFile)))
        }
        // A branch preview (a worktree) whose .env has drifted from the main copy's.
        if let main = mainWorktree(root), let a = try? String(contentsOfFile: root + "/.env", encoding: .utf8), let b = try? String(contentsOfFile: main + "/.env", encoding: .utf8) {
            let d = drift(a, b)
            out.append(Check(id: "env-drift", title: "Settings compared with \((main as NSString).lastPathComponent)",
                             detail: d.isEmpty ? "The same apart from ports and addresses" : "Different: " + d.prefix(4).joined(separator: ", ") + (d.count > 4 ? "…" : ""), ok: true))
        }

        // A Laravel API keeps the stock package.json even when no page loads its assets: only count it when a view does.
        if has("package.json"), !has("artisan") || usesAssets(root) || runtimePackages(root), needsPackages(root), !inWorkspace(root, project: project ?? root) {
            let tool = StackSuggest.runner(root)
            let ok = has("node_modules")
            // A setup step the project documents in its scripts runs right after the install.
            let prep = ["dev:prepare", "prepare:dev", "setup:dev"].first { StackSuggest.script(root, $0) != nil }.map { " && \(tool) run \($0)" } ?? ""
            out.append(Check(id: "node", title: "JavaScript packages", detail: ok ? "Installed" : "node_modules is missing", ok: ok, fix: ok ? nil : .command("\(tool) install" + prep)))
        }
        if has("composer.json") {
            let ok = has("vendor/autoload.php")
            out.append(Check(id: "composer", title: "PHP packages", detail: ok ? "Installed" : "vendor is missing", ok: ok, fix: ok ? nil : .command("composer install")))
        }
        if has("requirements.txt") || has("pyproject.toml") {
            let ok = has(".venv") || has("venv")
            let cmd = has("uv.lock") ? "uv sync" : has("poetry.lock") ? "poetry install"
                : has("requirements.txt") ? "python3 -m venv .venv && .venv/bin/pip install -r requirements.txt" : "python3 -m venv .venv && .venv/bin/pip install -e ."
            out.append(Check(id: "python", title: "Python environment", detail: ok ? "Virtual environment present" : "No .venv yet", ok: ok, fix: ok ? nil : .command(cmd)))
        }
        if has("Gemfile") {
            let ok = !has("Gemfile.lock") || has("vendor/bundle") || has(".bundle")
            out.append(Check(id: "ruby", title: "Ruby gems", detail: ok ? "Installed" : "Not installed for this project", ok: ok, fix: ok ? nil : .command("bundle install")))
        }
        if has("artisan"), env.hasEnv {
            let text = (try? String(contentsOfFile: root + "/.env", encoding: .utf8)) ?? ""
            let key = text.components(separatedBy: "\n").first { $0.hasPrefix("APP_KEY=") }?.dropFirst(8).trimmingCharacters(in: .whitespaces) ?? ""
            let ok = !key.isEmpty
            out.append(Check(id: "appkey", title: "Laravel app key", detail: ok ? "Set" : "APP_KEY is empty, so every request fails", ok: ok, fix: ok ? nil : .command("php artisan key:generate")))
        }
        // Copies of .env that earlier versions of Devtop kept beside it. Git sees them, and they hold the same secrets.
        let old = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).filter(Self.isOldBackup).sorted()
        if !old.isEmpty {
            out.append(Check(id: "oldbackups", title: "Old .env copies", detail: "\(old.joined(separator: ", ")) \(old.count == 1 ? "was" : "were") left here by an earlier Devtop. Moving \(old.count == 1 ? "it" : "them") to Devtop's own backups keeps secrets out of the repository",
                             ok: false, fix: .moveOldBackups(files: old)))
        }
        for v in env.versions {
            let fix = v.ok ? nil : Runtimes.installCommand(v.tool, v.wanted).map(Fix.command)
            out.append(Check(id: "version-" + v.tool, title: (["php": "PHP", "node": "Node.js", "python": "Python", "ruby": "Ruby", "go": "Go", "java": "Java"][v.tool.lowercased()] ?? v.tool.capitalized) + " version",
                             detail: v.ok ? "\(v.found ?? "The version installed") matches \(v.file)\(Runtimes.best(v.tool, v.wanted) != nil ? ", used for this project" : "")"
                                          : "\(v.file) wants \(v.wanted), found \(v.found ?? "none")", ok: v.ok, fix: fix))
        }
        return out
    }
}
