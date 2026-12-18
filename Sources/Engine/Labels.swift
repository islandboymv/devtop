import Darwin
import Foundation

/// Nearest git root above a directory, or else the nearest folder with a package manifest.
struct ProjectFinder {
    private var cache: [String: String?] = [:]
    private let home: String
    /// The projects you saved, read again with the rest.
    private let saved: () -> [String]
    private var roots: [String]?
    init(home: String = NSHomeDirectory(), saved: @escaping () -> [String] = { StackFile.load().map(\.root) }) { self.home = home; self.saved = saved }
    private static let manifests = ["package.json", "composer.json", "Cargo.toml", "go.mod", "pyproject.toml", "Package.swift", "Gemfile"]

    /// Folders become projects (git init, clone) and stop being ones, so answers are only kept briefly.
    private var cleared = DispatchTime.now().uptimeNanoseconds
    mutating func reset() {
        let now = DispatchTime.now().uptimeNanoseconds
        if now - cleared > 8_000_000_000 { cache.removeAll(keepingCapacity: true); roots = nil; cleared = now }
    }

    mutating func root(for dir: String) -> String? {
        // Only folders below home: avoids slow network volumes and system directories.
        guard dir.hasPrefix(home + "/"), !dir.hasPrefix(home + "/Library/") else { return nil }
        if let c = cache[dir] { return c }
        // A folder you saved is a project whatever is in it: no git or manifest needed, and repositories inside it are its parts.
        if roots == nil { roots = saved() }
        if let mine = roots?.filter({ dir == $0 || dir.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) { cache[dir] = .some(mine); return mine }
        var d = dir, manifest: String?, found: String?
        while d.count > home.count {
            if Self.exists(d + "/.git") { found = d; break }
            if manifest == nil, Self.manifests.contains(where: { Self.exists(d + "/" + $0) }) { manifest = d }
            d = (d as NSString).deletingLastPathComponent
        }
        var r = found ?? manifest.map { Self.workspace(of: $0, home: home) ?? $0 }
        // A checkout kept in a hidden folder inside another project (an agent's worktree in .claude/worktrees, a tool's
        // copy in .worktrees) is that project's work, not a project of its own.
        if let inner = r, let hidden = Self.hiddenPart(inner, below: home), let outer = root(for: hidden) { r = outer }
        cache[dir] = .some(r)
        return r
    }

    /// Files that say a folder holds one project made of several apps.
    static let workspaceMarkers = ["pnpm-workspace.yaml", "turbo.json", "nx.json", "lerna.json", "compose.yaml", "compose.yml", "docker-compose.yml",
                                   "docker-compose.yaml", ".dockerignore", "Makefile", "Procfile", "Procfile.dev", "deploy", "infra", ".devtop.yaml", ".env"]
    /// An app folder with no git of its own is part of a bigger project when its parent is a small folder holding two or
    /// more apps and something they share (a compose file, deploy/, a workspace file). A folder right inside home
    /// (~/dev, ~/Projects) never counts: that's where projects are kept, not one project.
    static func workspace(of app: String, home: String) -> String? {
        let parent = (app as NSString).deletingLastPathComponent
        guard parent.count > home.count, (parent as NSString).deletingLastPathComponent != home else { return nil }
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: parent)) ?? []).filter { !$0.hasPrefix(".") || workspaceMarkers.contains($0) }
        let dirs = names.filter { var d: ObjCBool = false; return fm.fileExists(atPath: parent + "/" + $0, isDirectory: &d) && d.boolValue && !$0.hasPrefix(".") }
        guard dirs.count <= 8 else { return nil }
        let apps = dirs.filter { d in manifests.contains { exists(parent + "/" + d + "/" + $0) } }
        guard apps.count >= 2, workspaceMarkers.contains(where: { exists(parent + "/" + $0) }) else { return nil }
        return parent
    }

    /// The folder holding the first hidden folder on the path ("/h/dev/shop" for "/h/dev/shop/.claude/worktrees/x"),
    /// when there is a folder above it below home (~/.config/tool is not inside a project).
    static func hiddenPart(_ path: String, below home: String) -> String? {
        guard path.hasPrefix(home + "/") else { return nil }
        let parts = path.dropFirst(home.count + 1).split(separator: "/")
        guard let i = parts.firstIndex(where: { $0.hasPrefix(".") }), i >= 1 else { return nil }
        return home + "/" + parts[..<i].joined(separator: "/")
    }

    private static func exists(_ p: String) -> Bool { var s = stat(); return lstat(p, &s) == 0 }
}

public enum RuntimeLabel {
    private static let hosts: Set<String> = ["node", "bun", "deno", "php", "ruby", "python", "java", "tsx"]
    private static let tools: [String: String] = [
        "next": "Next", "vite": "Vite", "nuxt": "Nuxt", "nuxi": "Nuxt", "astro": "Astro", "webpack": "webpack",
        "tsc": "TypeScript", "tsserver.js": "TypeScript server", "tsserver": "TypeScript server", "expo": "Expo",
        "wrangler": "Wrangler", "artisan": "artisan", "uvicorn": "Uvicorn", "gunicorn": "Gunicorn",
        "streamlit": "Streamlit", "manage.py": "Django", "flask": "Flask", "rails": "Rails", "jest": "Jest",
        "vitest": "Vitest", "playwright": "Playwright", "turbo": "Turborepo", "nodemon": "nodemon", "npm": "npm",
        "npm-cli.js": "npm", "npx": "npx", "npx-cli.js": "npx", "pnpm": "pnpm", "yarn": "yarn", "composer": "Composer",
        "eslint": "ESLint", "esbuild": "esbuild", "celery": "Celery", "pytest": "pytest",
        "expose": "Expose", "lt": "localtunnel", "lt.js": "localtunnel",
    ]
    private static let verbs: Set<String> = ["dev", "start", "build", "serve", "run", "test", "watch", "runserver", "worker", "share"]

    public static func isRuntime(_ name: String) -> Bool {
        guard let c = name.utf8.first, "nbdprjtNBDPRJT".utf8.contains(c) else { return false }
        let base = name.lowercased()
        return hosts.contains { base == $0 || (base.hasPrefix($0) && base.dropFirst($0.count).allSatisfy { $0.isNumber || $0 == "." }) }
    }

    public static func label(name: String, args: [String], path: String = "") -> String {
        // Some CLIs install as a binary named after its version; argv[0] has the real name.
        if name.first?.isNumber == true, name.allSatisfy({ $0.isNumber || $0 == "." }), let a = args.first {
            return (a as NSString).lastPathComponent
        }
        let base = name.lowercased()
        // An app's main program: "Warp" reads better than its binary name, "stable".
        if !isRuntime(name), path.hasSuffix(".app/Contents/MacOS/" + name), args.count <= 1 || path.hasPrefix("/Applications/") {
            let app = path.dropLast(("/Contents/MacOS/" + name).count)
            return ((String(app) as NSString).lastPathComponent as NSString).deletingPathExtension
        }
        // Helpers named in reverse-domain form (com.apple.WebKit.WebContent) read as "WebKit Web Content".
        if let friendly = reverseDomain(name) { return friendly }
        // Tunnel agents: the bare binary names say little about what they do.
        if base == "cloudflared", args.contains("tunnel") { return "Cloudflare Tunnel" }
        // Ollama runs one server and a runner per loaded model, all named "ollama".
        if base == "ollama", let verb = args.dropFirst().first, ["serve", "runner"].contains(verb) { return "ollama \(verb)" }
        if base == "ngrok", let verb = args.dropFirst().first, ["http", "tls", "tcp"].contains(verb) { return "ngrok \(verb)" }
        guard isRuntime(name), let first = args.first else { return name }
        // Next.js and others rewrite argv[0], for example "next-server (v16)".
        if first.hasPrefix("next-server") { return "Next server" }
        var rest = Array(args.dropFirst())
        if base.hasPrefix("python"), rest.first == "-m" { rest.removeFirst() }
        while let f = rest.first, f.hasPrefix("-") { rest.removeFirst() }
        guard let script = rest.first else { return name }
        if base.hasPrefix("php"), args.contains("-S") {
            // `php artisan serve` hands the port to PHP's built-in server running Laravel's server.php.
            if args.contains(where: { $0.contains("laravel/framework") }) { return "artisan serve" }
            if script.contains(":") { return "PHP server \(script)" }
        }
        if name == "deno" || name == "bun", verbs.contains(script) {
            return ([name, script] + rest.dropFirst().prefix(1)).joined(separator: " ")
        }
        let file = (script as NSString).lastPathComponent
        let stem = (file as NSString).deletingPathExtension
        guard let tool = tools[file] ?? tools[stem] else {
            return file.isEmpty ? name : "\(name) \(file)"
        }
        if let next = rest.dropFirst().first(where: { !$0.hasPrefix("-") }) {
            if file == "artisan" || next.contains(":") && !next.contains("/") || verbs.contains(next) { return "\(tool) \(next)" }
        }
        return tool
    }

    /// "com.apple.WebKit.WebContent" → "WebKit Web Content"; nil for names that aren't reverse-domain.
    static func reverseDomain(_ name: String) -> String? {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }),
              let tld = parts.first, tld.count >= 2, tld.count <= 6, tld.allSatisfy({ $0.isLowercase }) else { return nil }
        // Drop the domain, and the organisation too when two or more parts are left after it.
        var words = parts.dropFirst(parts.count >= 4 ? 2 : 1).map(String.init)
        var last = "", prev: Character = " "
        for c in words.removeLast() { if c.isUppercase, prev.isLowercase { last.append(" ") }; last.append(c); prev = c }
        return (words + [last]).joined(separator: " ").replacingOccurrences(of: "_", with: " ")
    }
}
