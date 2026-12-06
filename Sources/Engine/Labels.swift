import Darwin
import Foundation

/// Nearest git root above a directory, or else the nearest folder with a package manifest.
struct ProjectFinder {
    private var cache: [String: String?] = [:]
    private let home = NSHomeDirectory()
    private static let manifests = ["package.json", "composer.json", "Cargo.toml", "go.mod", "pyproject.toml", "Package.swift", "Gemfile"]

    /// Folders become projects (git init, clone) and stop being ones, so answers are only kept briefly.
    private var cleared = DispatchTime.now().uptimeNanoseconds
    mutating func reset() {
        let now = DispatchTime.now().uptimeNanoseconds
        if now - cleared > 8_000_000_000 { cache.removeAll(keepingCapacity: true); cleared = now }
    }

    mutating func root(for dir: String) -> String? {
        // Only folders below home: avoids slow network volumes and system directories.
        guard dir.hasPrefix(home + "/"), !dir.hasPrefix(home + "/Library/") else { return nil }
        if let c = cache[dir] { return c }
        var d = dir, manifest: String?, found: String?
        while d.count > home.count {
            if Self.exists(d + "/.git") { found = d; break }
            if manifest == nil, Self.manifests.contains(where: { Self.exists(d + "/" + $0) }) { manifest = d }
            d = (d as NSString).deletingLastPathComponent
        }
        let r = found ?? manifest
        cache[dir] = .some(r)
        return r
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
}
