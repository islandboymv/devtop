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
                var t = Target(name: n, via: "GitHub Actions · \(title)")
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
                if file == "app.yaml", !((try? String(contentsOfFile: dir + "/" + file, encoding: .utf8)) ?? "").contains("runtime:") { continue }
                if out.contains(where: { $0.name.hasPrefix(name) && $0.folder == folder }) { continue }
                out.append(Target(name: name, via: file + (folder.isEmpty ? "" : " in " + folder), folder: folder))
            }
        }
        // A deploy script that reaches a server, when no workflow already said so.
        if !out.contains(where: { $0.name.hasPrefix("A server over SSH") }) {
            for f in ["deploy.sh", "deploy/deploy.sh", "scripts/deploy.sh", "bin/deploy"] {
                guard let t = try? String(contentsOfFile: root + "/" + f, encoding: .utf8), t.contains("ssh ") || t.contains("rsync ") || t.contains("systemctl") else { continue }
                out.append(Target(name: "A server over SSH", via: f, addresses: served(root)))
                break
            }
        }
        return out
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
