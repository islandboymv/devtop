import Foundation

/// Where a project goes live, read from its own files: GitHub Actions workflows that deploy, platform config files
/// (Vercel, Railway, Fly, Netlify, Render, Firebase, EAS…), and deploy scripts with the addresses their web server
/// config names. Never reads secrets: a host kept in a secret is named by the secret.
public enum DeployTargets {
    public struct Target: Sendable, Equatable, Identifiable {
        /// "A server over SSH", "Vercel", "Expo EAS".
        public let name: String
        /// How it gets there: "GitHub Actions · Deploy production", "vercel.json in admin".
        public let via: String
        /// The app it deploys, when it's one folder: "admin". "" for the project or unknown.
        public var folder: String = ""
        /// Public addresses it serves, when its config names them: "shop.example.com".
        public var addresses: [String] = []
        public var id: String { name + "|" + via + "|" + folder }
    }

    /// Platform config files and what they mean.
    static let files: [(file: String, name: String)] = [
        ("vercel.json", "Vercel"), ("railway.json", "Railway"), ("railway.toml", "Railway"), ("fly.toml", "Fly.io"),
        ("netlify.toml", "Netlify"), ("render.yaml", "Render"), ("app.yaml", "Google App Engine"), ("firebase.json", "Firebase"),
        ("eas.json", "Expo EAS"), ("wrangler.toml", "Cloudflare Workers"), ("wrangler.jsonc", "Cloudflare Workers"), ("wrangler.json", "Cloudflare Workers"),
        ("amplify.yml", "AWS Amplify"), ("Procfile", "Heroku"), ("serverless.yml", "Serverless (AWS)"), ("envoy.blade.php", "Laravel Envoy"),
        // Linked with the CLI (`vercel link`), or deployed by Forge's own script.
        (".vercel/project.json", "Vercel"), (".forge/deploy.sh", "Laravel Forge"),
    ]
    /// Words in a workflow step that say where it deploys.
    static let steps: [(words: [String], name: String)] = [
        (["appleboy/ssh-action", "ssh -", "ssh ", "rsync "], "A server over SSH"),
        (["vercel deploy", "amondnet/vercel-action", "vercel --prod", "vercel/"], "Vercel"),
        (["railway up", "railwayapp/"], "Railway"), (["flyctl", "superfly/"], "Fly.io"), (["netlify deploy", "nwtgck/actions-netlify"], "Netlify"),
        (["firebase deploy", "FirebaseExtended/action-hosting-deploy"], "Firebase"), (["eas build", "eas update", "eas submit", "expo/expo-github-action"], "Expo EAS"),
        (["wrangler deploy", "wrangler publish", "cloudflare/wrangler-action", "cloudflare/pages-action"], "Cloudflare"),
        (["gcloud app deploy", "gcloud run deploy", "google-github-actions/deploy"], "Google Cloud"),
        (["aws s3 sync", "aws ecs", "aws-actions/", "aws lambda"], "AWS"), (["forge.laravel.com", "envoyer.io"], "Laravel Forge"),
        (["heroku ", "akhileshns/heroku-deploy"], "Heroku"), (["docker push", "docker/build-push-action"], "A container registry"),
        (["kubectl ", "helm upgrade"], "Kubernetes"), (["digitalocean/"], "DigitalOcean"),
        (["actions/deploy-pages", "peaceiris/actions-gh-pages", "jamesives/github-pages-deploy-action"], "GitHub Pages"),
        (["softprops/action-gh-release", "gh release create", "gh release upload", "ncipollo/release-action"], "GitHub Releases"),
    ]

    public static func find(_ root: String) -> [Target] {
        var out = find(root, nested: true)
        // Repositories inside the project (a theme, a plugin, a service kept in its own repo) deploy on their own.
        var repos: [String: [String]] = [:] // target → the nested repositories it was found in
        for sub in nestedRepos(root) {
            for var t in find(root + "/" + sub, nested: false) {
                // A platform file inside the nested repo was already found from the project.
                if out.contains(where: { $0.name == t.name && $0.via.contains(" in " + sub) }) { continue }
                t = Target(name: t.name, via: t.via + " in " + sub, folder: sub, addresses: t.addresses)
                repos[t.name, default: []].append(sub)
                if let i = out.firstIndex(where: { $0.name == t.name }) {
                    out[i] = Target(name: t.name, via: out[i].via + "; " + t.via, folder: out[i].folder, addresses: Array(NSOrderedSet(array: out[i].addresses + t.addresses)) as? [String] ?? out[i].addresses)
                } else { out.append(t) }
            }
        }
        // Many repositories doing the same: say how many rather than list them all.
        for (name, subs) in repos where subs.count > 3 {
            guard let i = out.firstIndex(where: { $0.name == name }) else { continue }
            out[i] = Target(name: name, via: "GitHub Actions in \(subs.count) of its repositories", folder: "", addresses: out[i].addresses)
        }
        return out
    }
    /// Folders up to two levels down that are git repositories of their own.
    static func nestedRepos(_ root: String) -> [String] {
        let fm = FileManager.default
        var out: [String] = []
        func dirs(_ rel: String) -> [String] {
            let base = rel.isEmpty ? root : root + "/" + rel
            return ((try? fm.contentsOfDirectory(atPath: base)) ?? []).filter { !$0.hasPrefix(".") && !["node_modules", "vendor", "dist", "build"].contains($0) }
                .map { rel.isEmpty ? $0 : rel + "/" + $0 }.filter { var d: ObjCBool = false; return fm.fileExists(atPath: root + "/" + $0, isDirectory: &d) && d.boolValue }
        }
        for a in dirs("") {
            if fm.fileExists(atPath: root + "/" + a + "/.git") { out.append(a); continue }
            for b in dirs(a) where fm.fileExists(atPath: root + "/" + b + "/.git") { out.append(b) }
        }
        return out.sorted()
    }

    static func find(_ root: String, nested: Bool) -> [Target] {
        var out: [Target] = []
        let fm = FileManager.default
        // Workflows that deploy: their name or a step says so.
        let wf = root + "/.github/workflows"
        for f in ((try? fm.contentsOfDirectory(atPath: wf)) ?? []).sorted() where f.hasSuffix(".yml") || f.hasSuffix(".yaml") {
            guard let text = try? String(contentsOfFile: wf + "/" + f, encoding: .utf8) else { continue }
            let title = text.split(whereSeparator: \.isNewline).first { $0.hasPrefix("name:") }
                .map { $0.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) } ?? f
            let low = text.lowercased()
            var names = steps.filter { s in s.words.contains { low.contains($0.lowercased()) } }.map(\.name)
            // ssh-keyscan and the like say SSH too, but a workflow that only builds isn't a deploy.
            let deploys = low.contains("deploy") || low.contains("release") || low.contains("publish") || !names.filter({ $0 != "A server over SSH" }).isEmpty
            guard deploys, !names.isEmpty else { continue }
            if names.contains("A server over SSH"), names.count > 1, !(low.contains("ssh ") || low.contains("appleboy/ssh-action")) { names.removeAll { $0 == "A server over SSH" } }
            for n in Array(NSOrderedSet(array: names)) as? [String] ?? names {
                var t = Target(name: n == "A container registry" ? registry(low) : n, via: "GitHub Actions · \(title)")
                if n == "A server over SSH", let secret = text.firstMatch(of: #/secrets\.([A-Z0-9_]*HOST[A-Z0-9_]*)/#) { t = Target(name: "A server over SSH, at the address in the \(secret.1) secret", via: t.via) }
                t.addresses = n == "GitHub Pages" ? pages(root) : n.hasPrefix("A server") ? served(root) : []
                // Two workflows that reach the same place are one target.
                if let i = out.firstIndex(where: { $0.name == t.name }) {
                    if !out[i].via.contains(title) { out[i] = Target(name: t.name, via: out[i].via + ", " + title, folder: out[i].folder, addresses: out[i].addresses) }
                    continue
                }
                out.append(t)
            }
        }
        // Platform files, in the project and in its apps.
        for folder in [""] + StackSuggest.subfolders(root) {
            let dir = folder.isEmpty ? root : root + "/" + folder
            for (file, name) in files where fm.fileExists(atPath: dir + "/" + file) {
                if file == "Procfile", !fm.fileExists(atPath: dir + "/app.json") { continue } // a Procfile is often only for running locally
                // firebase.json often holds only Firestore or Storage rules: that's a database, not a place the app goes live.
                if file == "firebase.json", let t = try? String(contentsOfFile: dir + "/" + file, encoding: .utf8), !t.contains("\"hosting\""), !t.contains("\"functions\""), !t.contains("\"apphosting\"") { continue }
                if file == "app.yaml", !((try? String(contentsOfFile: dir + "/" + file, encoding: .utf8)) ?? "").contains("runtime:") { continue }
                if out.contains(where: { $0.name.hasPrefix(name) && $0.folder == folder }) { continue }
                let via = file + (folder.isEmpty ? "" : " in " + folder)
                // One platform once: Railway set up for the project and for its api is one place it goes live.
                if let i = out.firstIndex(where: { $0.name == name && !$0.via.hasPrefix("GitHub Actions") }) {
                    out[i] = Target(name: name, via: out[i].via + ", " + via, folder: out[i].folder == folder ? folder : "", addresses: out[i].addresses)
                    continue
                }
                out.append(Target(name: name, via: via, folder: folder))
            }
        }
        // A deploy script that reaches a server, when no workflow already said so.
        if !out.contains(where: { $0.name.hasPrefix("A server over SSH") }) {
            var scripts = ["deploy.sh", "deploy/deploy.sh", "scripts/deploy.sh", "bin/deploy"]
            for d in ["deploy", "scripts", "bin", "ops"] {
                scripts += ((try? fm.contentsOfDirectory(atPath: root + "/" + d)) ?? []).filter { $0.hasSuffix(".sh") && ($0.contains("deploy") || $0.contains("release") || d == "deploy") }.sorted().map { d + "/" + $0 }
            }
            for f in Array(NSOrderedSet(array: scripts)) as? [String] ?? scripts {
                guard let t = try? String(contentsOfFile: root + "/" + f, encoding: .utf8),
                      // It reaches another machine; a script that sets this one up (systemctl, apt) is a server's install script.
                      t.split(whereSeparator: \.isNewline).contains(where: { l in
                          // Not a package list that merely names rsync.
                          !l.contains("install") && !l.trimmingCharacters(in: .whitespaces).hasPrefix("#") && ["ssh ", "rsync ", "scp "].contains(where: l.contains)
                      }) else { continue }
                out.append(Target(name: "A server over SSH", via: f, addresses: Array(NSOrderedSet(array: served(root) + hosts(t))) as? [String] ?? served(root)))
                break
            }
        }
        // A server set up by hand from files in the repository: a Caddyfile or systemd units in deploy/.
        if !out.contains(where: { $0.name.hasPrefix("A server") }) {
            for d in ["deploy", "ops", "infra", "deploy/onprem", "deploy/systemd"] {
                let files = (try? fm.contentsOfDirectory(atPath: root + "/" + d)) ?? []
                guard files.contains(where: { $0.hasPrefix("Caddyfile") || $0.hasSuffix(".service") || $0 == "nginx.conf" }) else { continue }
                out.append(Target(name: "A server of your own", via: "server files in " + d, addresses: served(root)))
                break
            }
        }
        return out
    }

    /// Which registry a workflow pushes to.
    static func registry(_ low: String) -> String {
        if low.contains("ghcr.io") { return "GitHub Container Registry" }
        if low.contains(".dkr.ecr.") || low.contains("amazon-ecr") { return "Amazon ECR" }
        if low.contains("registry.digitalocean.com") { return "DigitalOcean Container Registry" }
        if low.contains("docker.io") || low.contains("dockerhub") || low.contains("docker_hub") || low.contains("docker/login-action") { return "Docker Hub" }
        return "A container registry"
    }
    /// Public addresses a deploy script names: its URLs, and a site folder named after its domain (/htdocs/shop.example.com).
    static func hosts(_ text: String) -> [String] {
        var out: [String] = []
        for m in text.matches(of: #/https?://([a-z0-9][a-z0-9.-]+\.[a-z]{2,})/#) { out.append(String(m.1)) }
        for m in text.matches(of: #/(?:htdocs|www|sites)/([a-z0-9][a-z0-9.-]+\.[a-z]{2,})/#) { out.append(String(m.1)) }
        var seen = Set<String>()
        return out.filter { isPublic($0) && seen.insert($0).inserted }.prefix(5).map { $0 }
    }

    /// The custom domain a GitHub Pages site is published at: a CNAME file in the folder it publishes.
    static func pages(_ root: String) -> [String] {
        ["CNAME", "site/CNAME", "docs/CNAME", "public/CNAME", "static/CNAME"].compactMap { f in
            (try? String(contentsOfFile: root + "/" + f, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { isPublic($0) }
    }

    /// The public addresses the project's web server config serves: Caddyfile site blocks, nginx server_name.
    static func served(_ root: String) -> [String] {
        var out: [String] = []
        let fm = FileManager.default
        for dir in ["", "deploy", "deploy/caddy", "docker", "ops", "infra", "nginx", "deploy/nginx"] {
            let base = dir.isEmpty ? root : root + "/" + dir
            for f in ((try? fm.contentsOfDirectory(atPath: base)) ?? []).sorted() {
                guard let t = try? String(contentsOfFile: base + "/" + f, encoding: .utf8) else { continue }
                if f.hasPrefix("Caddyfile") {
                    for line in t.split(whereSeparator: \.isNewline) where !line.hasPrefix(" ") && !line.hasPrefix("\t") && line.hasSuffix("{") && !line.hasPrefix("(") && !line.hasPrefix("{") {
                        out += line.dropLast().split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init).filter(isPublic)
                    }
                } else if f.hasSuffix(".conf") || f == "nginx.conf" {
                    for m in t.matches(of: #/server_name\s+([^;]+);/#) { out += m.1.split(separator: " ").map(String.init).filter(isPublic) }
                }
            }
        }
        var seen = Set<String>()
        return out.map { $0.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "") }.filter { seen.insert($0).inserted }
    }
    static func isPublic(_ host: String) -> Bool {
        let h = host.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "").split(separator: ":").first.map(String.init) ?? ""
        guard h.contains("."), !h.hasPrefix("*"), !h.hasPrefix("{"), !h.hasPrefix("$") else { return false }
        return !["localhost", ".test", ".local", ".localhost", "127.0.0.1"].contains { h.hasSuffix($0) || h == $0 } && h.first?.isLetter == true
    }
}
