import Foundation
import Engine

/// What a developer recognises a server by: its framework (Laravel, Next.js, Expo) or service (Redis, Caddy), not the
/// runtime underneath it (php84, node). The raw process stays in the card's tooltip and the inspector.
struct Framework: Equatable {
    let name: String
    /// A key into `Logos.all`; nil when there is no logo to show (MySQL, Mailpit, PHP…).
    let logo: String?
    /// What it's doing, when that says something useful: "iOS" for `expo run:ios`.
    var action: String? = nil
    /// "Expo · iOS", "Laravel".
    var title: String { [name, action].compactMap { $0 }.joined(separator: " · ") }
}

@MainActor enum Frameworks {
    /// Finds the framework or service: the command first, then a container's image, then the project's own files,
    /// and only then the runtime.
    static func of(_ p: Proc, container: Container? = nil) -> Framework? {
        // A container's port is published by Docker's own process, so the image says what it really is.
        if let c = container { return image(c.image) }
        let spoken = said(by: p)
        if let f = spoken.specific {
            // Vite is the tool: what it serves is the Svelte, Vue or React app in its folder.
            if f.name == "Vite", let dir = p.cwd.isEmpty ? p.projectRoot : p.cwd, let app = project(dir), viteApps.contains(app.name) { return app }
            return f
        }
        // The app's own folder says more than the project around it: api/ of a project whose site is Next.js is FastAPI.
        // Unless another language runs it: a Python script in a Swift project is Python.
        if let root = p.projectRoot, p.cwd.hasPrefix(root + "/"), let f = project(p.cwd), !foreign(spoken.runtime, to: f) { return Framework(name: f.name, logo: f.logo, action: action(p)) }
        if let root = p.projectRoot, let f = project(root), !foreign(spoken.runtime, to: f) { return Framework(name: f.name, logo: f.logo, action: action(p)) }
        return spoken.runtime
    }
    /// The language each framework runs in. One not listed is taken at its word.
    private static let languages: [String: Set<String>] = [
        "Python": ["Python", "Django", "Flask", "FastAPI", "Gunicorn"], "PHP": ["PHP", "Laravel", "Symfony", "WordPress"], "Ruby": ["Ruby", "Rails"],
        "Swift": ["Swift"], "Go": ["Go", "Hugo"], "Rust": ["Rust"], "Java": ["Java", "Kotlin", "Spring Boot"], ".NET": [".NET", "ASP.NET Core"], "Elixir": ["Elixir", "Phoenix"], "Dart": ["Dart", "Flutter"],
        "Node.js": ["Node.js", "Bun", "Deno", "Next.js", "Nuxt", "Astro", "SvelteKit", "Svelte", "Vue", "React", "Solid", "Qwik", "Remix", "Expo", "React Native", "NestJS", "Gatsby", "Storybook", "Electron", "Strapi", "Vite",
                    "Express", "Fastify", "Hono", "Koa", "AdonisJS", "Angular", "Cloudflare Workers"],
    ]
    private static func foreign(_ runtime: Framework?, to f: Framework) -> Bool {
        func language(_ n: String) -> String? { languages.first { $0.value.contains(n) }?.key }
        guard let r = runtime.flatMap({ language($0.name) }), let l = language(f.name) else { return false }
        return r != l
    }
    /// What a process's own words say, kept by those words: every visible row asks at every refresh, and the same words
    /// always say the same. What a project's files say has its own, short-lived memory (`project`).
    private static func said(by p: Proc) -> (specific: Framework?, runtime: Framework?) {
        let key = p.label + "\n" + p.name + "\n" + p.command
        if let k = spoken[key] { return k }
        let words = Self.words(p)
        func first(_ rules: [(word: String, name: String, logo: String?)]) -> (word: String, name: String, logo: String?)? { rules.first { r in words.contains { matches($0, r.word) } } }
        let found = (specific: first(commandRules).map { Framework(name: $0.name, logo: $0.logo, action: action(p)) },
                     runtime: first(runtimeRules).map { Framework(name: $0.name, logo: $0.logo) })
        if spoken.count > 2000 { spoken = [:] }
        spoken[key] = found
        return found
    }
    private static var spoken: [String: (specific: Framework?, runtime: Framework?)] = [:]

    private static let viteApps: Set<String> = ["SvelteKit", "Svelte", "Vue", "React", "Solid", "Qwik", "Remix"]

    /// What a part of a project runs, known before it starts: its command, then the files in its folder.
    static func of(_ part: StackPart, in root: String) -> Framework? {
        let dir = part.folder.isEmpty ? root : root + "/" + part.folder
        let p = Proc(key: ProcKey(pid: 0, start: 0), ppid: 0, uid: 0, name: "", label: "", command: part.command, cwd: dir, projectRoot: root)
        if let f = of(p) { return f }
        // The program, past any settings in front of it: PORT=4000 npm run dev.
        let program = part.command.split(separator: " ").first { !$0.contains("=") }.map(String.init) ?? ""
        return ["npm", "pnpm", "yarn", "npx"].contains(program) ? Framework(name: "Node.js", logo: "nodedotjs") : nil
    }
    /// What answers on a port of a project when it runs: the saved part with that port (or name), else the project itself.
    static func of(port: UInt16, part: String?, project root: String?, stacks: [Stack]) -> Framework? {
        let mine = root.map { r in stacks.filter { $0.root == r } } ?? stacks
        for s in mine { if let p = s.parts.first(where: { $0.port == port || $0.extraPorts?.contains(port) == true }) ?? s.parts.first(where: { $0.name == part }) { return of(p, in: s.root) } }
        return root.flatMap { project($0) }
    }
    /// What a project is built with, the part people open first: its own files, then each of its parts.
    static func of(_ stack: Stack) -> [Framework] {
        var out = [project(stack.root)].compactMap { $0 }
        // The part people open comes first, so a web app with a phone app beside it is a web app.
        let main = stack.mainPart
        let parts = ([main].compactMap { $0 } + stack.parts.filter { $0.name != main?.name }).compactMap { of($0, in: stack.root) }
        for f in parts.prefix(1) + parts.filter({ !servers.contains($0.name) }) + parts where !out.contains(where: { $0.name == f.name }) { out.append(Framework(name: f.name, logo: f.logo)) }
        for folder in [""] + stack.parts.map(\.folder) {
            for f in alongside(folder.isEmpty ? stack.root : stack.root + "/" + folder) where !out.contains(where: { $0.name == f.name }) { out.append(f) }
        }
        let own = out.filter { !helpers.contains($0.name) }, specific = own.filter { !runtimes.contains($0.name) }
        return !specific.isEmpty ? specific : !own.isEmpty ? own : out
    }
    /// Frameworks that answer an API or serve from behind a site, rather than being the site.
    static let servers: Set<String> = ["Laravel", "Symfony", "Django", "Rails", "Express", "NestJS", "Fastify", "FastAPI", "Flask", "Phoenix", "Spring Boot", "ASP.NET Core", "Go", "Hono", "Koa", "AdonisJS", "Strapi", "Gunicorn"]

    // MARK: The command

    /// Matched against the words of a process's label, name and command, in this order: frameworks before servers,
    /// so `next dev` is Next.js and not Node.js.
    private static let commandRules: [(word: String, name: String, logo: String?)] = [
        ("next", "Next.js", "nextdotjs"), ("next-server", "Next.js", "nextdotjs"), ("nuxt", "Nuxt", "nuxt"), ("nuxi", "Nuxt", "nuxt"),
        ("astro", "Astro", "astro"), ("svelte-kit", "SvelteKit", "svelte"), ("remix", "Remix", "remix"), ("expo", "Expo", "expo"),
        ("react-native", "React Native", "react"), ("react-scripts", "React", "react"), ("nest", "NestJS", "nestjs"),
        ("gatsby", "Gatsby", "gatsby"), ("storybook", "Storybook", "storybook"), ("electron", "Electron", "electron"),
        ("strapi", "Strapi", "strapi"), ("hugo", "Hugo", "hugo"), ("flutter", "Flutter", "flutter"), ("phx.server", "Phoenix", "phoenixframework"),
        ("http.server", "Static files", "python"),
        ("vite", "Vite", "vite"), ("wrangler", "Cloudflare Workers", "cloudflare"),
        ("artisan", "Laravel", "laravel"), ("symfony", "Symfony", "symfony"), ("rails", "Rails", "rubyonrails"),
        ("manage.py", "Django", "django"), ("django", "Django", "django"), ("flask", "Flask", "flask"),
        ("uvicorn", "FastAPI", "fastapi"), ("fastapi", "FastAPI", "fastapi"), ("gunicorn", "Gunicorn", "gunicorn"),
        ("postgres", "PostgreSQL", "postgresql"), ("mysqld", "MySQL", nil), ("mariadbd", "MariaDB", "mariadb"),
        ("redis-server", "Redis", "redis"), ("redis", "Redis", "redis"), ("mongod", "MongoDB", "mongodb"),
        ("elasticsearch", "Elasticsearch", "elasticsearch"), ("rabbitmq-server", "RabbitMQ", "rabbitmq"), ("minio", "MinIO", "minio"),
        ("meilisearch", "Meilisearch", "meilisearch"), ("sqlite3", "SQLite", "sqlite"), ("nginx", "nginx", "nginx"),
        ("caddy", "Caddy", "caddy"), ("traefik", "Traefik", "traefikproxy"), ("httpd", "Apache", "apache"), ("ollama", "Ollama", "ollama"),
        ("ngrok", "ngrok", "ngrok"), ("cloudflared", "Cloudflare Tunnel", "cloudflare"), ("grafana", "Grafana", "grafana"),
        ("prometheus", "Prometheus", "prometheus"), ("com.docker", "Docker", "docker"),
    ]
    /// The language itself, when nothing more specific is known.
    private static let runtimeRules: [(word: String, name: String, logo: String?)] = [
        ("bun", "Bun", "bun"), ("deno", "Deno", "deno"), ("node", "Node.js", "nodedotjs"), ("python", "Python", "python"),
        ("php", "PHP", nil), ("ruby", "Ruby", nil), ("java", "Java", "openjdk"), ("kotlin", "Kotlin", "kotlin"), ("dotnet", ".NET", "dotnet"),
        ("beam.smp", "Elixir", "elixir"), ("elixir", "Elixir", "elixir"), ("mix", "Elixir", "elixir"), ("cargo", "Rust", nil),
        ("swift", "Swift", "swift"), ("dart", "Dart", "dart"), ("go", "Go", "go"), ("docker", "Docker", "docker"),
    ]

    private static func words(_ p: Proc) -> Set<String> {
        let text = [p.label, p.name, p.command].joined(separator: " ").lowercased()
        return Set(text.split(whereSeparator: { " /()\t\"'=:,".contains($0) }).map(String.init))
    }
    /// Exact, a versioned name (python3.12, php84), or a reverse-domain prefix (com.docker.backend).
    private static func matches(_ word: String, _ key: String) -> Bool {
        word == key || (word.hasPrefix(key) && word.dropFirst(key.count).allSatisfy { $0.isNumber || $0 == "." })
            || (key.contains(".") && word.hasPrefix(key + "."))
    }
    /// Where a mobile build runs, which is worth saying on the card.
    private static func action(_ p: Proc) -> String? {
        let c = p.command.lowercased()
        if c.contains("run:ios") || c.contains("--ios") { return "iOS" }
        if c.contains("run:android") || c.contains("--android") { return "Android" }
        return nil
    }

    // MARK: A container's image

    private static let imageRules: [(word: String, name: String, logo: String?)] = [
        ("caddy", "Caddy", "caddy"), ("traefik", "Traefik", "traefikproxy"), ("nginx", "nginx", "nginx"), ("httpd", "Apache", "apache"),
        ("postgres", "PostgreSQL", "postgresql"), ("postgis", "PostgreSQL", "postgresql"), ("mysql", "MySQL", nil),
        ("mariadb", "MariaDB", "mariadb"), ("redis", "Redis", "redis"), ("mongo", "MongoDB", "mongodb"), ("minio", "MinIO", "minio"),
        ("meilisearch", "Meilisearch", "meilisearch"), ("rabbitmq", "RabbitMQ", "rabbitmq"), ("elasticsearch", "Elasticsearch", "elasticsearch"),
        ("grafana", "Grafana", "grafana"), ("prometheus", "Prometheus", "prometheus"), ("ollama", "Ollama", "ollama"), ("n8n", "n8n", "n8n"),
        ("wordpress", "WordPress", "wordpress"), ("ghost", "Ghost", "ghost"), ("directus", "Directus", "directus"), ("strapi", "Strapi", "strapi"),
        ("supabase", "Supabase", "supabase"), ("hasura", "Hasura", "hasura"), ("temporal", "Temporal", "temporal"),
        ("mailpit", "Mailpit", nil), ("mailhog", "MailHog", nil),
    ]
    /// "lucaslorentz/caddy-docker-proxy:2.10-alpine" is Caddy.
    private static func image(_ image: String) -> Framework? {
        let name: String = image.split(separator: "/").last.map(String.init) ?? image
        let base: String = name.split(separator: ":").first.map(String.init) ?? name
        let parts = Set(base.lowercased().split(whereSeparator: { "-_.".contains($0) }).map(String.init))
        return imageRules.first { parts.contains($0.word) }.map { Framework(name: $0.name, logo: $0.logo) }
    }

    // MARK: The project's own files

    /// Dependencies that name the framework, most specific first: a Next.js app also depends on React.
    private static let packageRules: [(dep: String, name: String, logo: String?)] = [
        ("next", "Next.js", "nextdotjs"), ("nuxt", "Nuxt", "nuxt"), ("@sveltejs/kit", "SvelteKit", "svelte"), ("astro", "Astro", "astro"),
        ("@remix-run/dev", "Remix", "remix"), ("expo", "Expo", "expo"), ("react-native", "React Native", "react"),
        ("payload", "Payload", "payloadcms"), ("@medusajs/medusa", "Medusa", "medusa"),
        ("@nestjs/core", "NestJS", "nestjs"), ("@adonisjs/core", "AdonisJS", "adonisjs"), ("@strapi/strapi", "Strapi", "strapi"),
        ("gatsby", "Gatsby", "gatsby"), ("@angular/core", "Angular", "angular"), ("@builder.io/qwik", "Qwik", "qwik"),
        ("electron", "Electron", "electron"), ("hono", "Hono", "hono"), ("fastify", "Fastify", "fastify"), ("express", "Express", "express"),
        ("koa", "Koa", "koa"), ("@hocuspocus/server", "Hocuspocus", "nodedotjs"), ("socket.io", "Socket.IO", nil), ("solid-js", "Solid", "solid"), ("svelte", "Svelte", "svelte"), ("vue", "Vue", nil), ("react", "React", "react"),
        ("wrangler", "Cloudflare Workers", "cloudflare"), ("vite", "Vite", "vite"),
    ]
    private static var projects: [String: (read: Date, framework: Framework?)] = [:]
    /// Tools, databases and search servers a project runs beside itself, which never say what the project is built with.
    static let helpers: Set<String> = ["ngrok", "Cloudflare Tunnel", "Caddy", "nginx", "Traefik", "Apache", "Docker", "Storybook",
                                      "Meilisearch", "Elasticsearch", "Redis", "PostgreSQL", "MySQL", "MariaDB", "MongoDB", "SQLite", "RabbitMQ", "MinIO",
                                      "Ollama", "Grafana", "Prometheus", "Mailpit", "MailHog", "Static files"]
    /// Languages and runtimes: worth naming only when nothing more specific is known.
    static let runtimes: Set<String> = ["Node.js", "Bun", "Deno", "Python", "PHP", "Ruby", "Java", "Kotlin", ".NET", "Elixir", "Rust", "Swift", "Dart", "Go", "Docker"]

    /// Reads the project's manifest once a minute at most, so cards stay cheap to draw.
    static func project(_ root: String) -> Framework? {
        if let c = projects[root], -c.read.timeIntervalSinceNow < 60 { return c.framework }
        let f = readProject(root)
        projects[root] = (Date(), f)
        return f
    }
    /// Build tools and view libraries: a Laravel, Rails or Django app has them in its package.json for its assets, so
    /// they name the project only when no server framework does.
    private static let assetTools: Set<String> = ["Vite", "React", "Svelte", "Vue", "Solid", "Cloudflare Workers"]
    static func readProject(_ root: String) -> Framework? {
        let js = readPackage(root)
        if let js, !assetTools.contains(js.name) { return js }
        let server = readServer(root)
        if let js, server.map({ runtimes.contains($0.name) }) ?? true { return js }
        // A package.json with a server of its own but no framework Devtop knows: it's still Node.js, not nothing.
        if server == nil, js == nil, text(root, "package.json") != nil, StackSuggest.script(root, "dev") ?? StackSuggest.script(root, "start") != nil {
            return Framework(name: "Node.js", logo: "nodedotjs")
        }
        return server
    }
    private static var besides: [String: (read: Date, found: [Framework])] = [:]
    /// What a folder is also built with, beside its main framework: the Payload or Filament that gives it its admin
    /// pages, the view library in front of an API server, and WordPress plugins or themes kept in folders of their own.
    static func alongside(_ root: String) -> [Framework] {
        if let c = besides[root], -c.read.timeIntervalSinceNow < 60 { return c.found }
        var out: [Framework] = []
        let deps = packages(root), main = project(root)?.name, composer = text(root, "composer.json") ?? ""
        if main != "Payload", deps.contains("payload") { out.append(Framework(name: "Payload", logo: "payloadcms")) }
        if composer.contains("\"filament/filament\"") { out.append(Framework(name: "Filament", logo: "filament")) }
        // A page drawn by a library: Inertia in a Laravel app, or a site an Express server sends out.
        if composer.contains("\"inertiajs/inertia-laravel\"") || main.map({ servers.contains($0) && $0 != "Laravel" }) == true {
            if let v = packageRules.first(where: { ["svelte", "vue", "react", "solid-js"].contains($0.dep) && deps.contains($0.dep) }) { out.append(Framework(name: v.name, logo: v.logo)) }
        }
        // A Vite app names the library it draws with: Vite · Preact, Vite · Vue.
        if main == "Vite" {
            for (dep, name, logo) in [("preact", "Preact", String?.none), ("react", "React", "react"), ("vue", "Vue", nil), ("svelte", "Svelte", "svelte"), ("solid-js", "Solid", "solid"), ("lit", "Lit", nil)] where deps.contains(dep) {
                out.append(Framework(name: name, logo: logo)); break
            }
        }
        if wordpress(root) { out.append(Framework(name: "WordPress", logo: "wordpress")) }
        besides[root] = (Date(), out)
        return out
    }
    /// A plugin is a folder whose PHP file of the same name starts with "Plugin Name:".
    private static func wordpress(_ root: String) -> Bool {
        func plugin(_ dir: String) -> Bool {
            guard let h = FileHandle(forReadingAtPath: dir + "/" + (dir as NSString).lastPathComponent + ".php") else { return false }
            defer { try? h.close() }
            return String(decoding: (try? h.read(upToCount: 8192)) ?? Data(), as: UTF8.self).contains("Plugin Name:")
        }
        return plugin(root) || ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).contains { !$0.hasPrefix(".") && plugin(root + "/" + $0) }
    }
    private static func packages(_ root: String) -> Set<String> {
        guard let data = text(root, "package.json")?.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        return Set(((json["dependencies"] as? [String: Any]) ?? [:]).keys).union(((json["devDependencies"] as? [String: Any]) ?? [:]).keys)
    }
    private static func text(_ root: String, _ file: String) -> String? { try? String(contentsOfFile: root + "/" + file, encoding: .utf8) }
    private static func readPackage(_ root: String) -> Framework? {
        let deps = packages(root)
        return packageRules.first { deps.contains($0.dep) }.map { Framework(name: $0.name, logo: $0.logo) }
    }
    /// The framework, or else the language, that the other languages' manifests name.
    private static func readServer(_ root: String) -> Framework? {
        func text(_ file: String) -> String? { Self.text(root, file) }
        if let composer = text("composer.json") {
            if composer.contains("\"laravel/framework\"") { return Framework(name: "Laravel", logo: "laravel") }
            if composer.contains("\"symfony/framework-bundle\"") { return Framework(name: "Symfony", logo: "symfony") }
        }
        let python = [text("pyproject.toml"), text("requirements.txt")].compactMap { $0 }.joined(separator: "\n").lowercased()
        if !python.isEmpty {
            for (word, name, logo) in [("django", "Django", "django"), ("fastapi", "FastAPI", "fastapi"), ("flask", "Flask", "flask")]
            where python.contains(word) { return Framework(name: name, logo: logo) }
        }
        if let gems = text("Gemfile"), gems.contains("'rails'") || gems.contains("\"rails\"") { return Framework(name: "Rails", logo: "rubyonrails") }
        // Other languages, each from its own manifest: the framework when it's there, else the language.
        let manifests: [(file: String, rules: [(needle: String, name: String, logo: String?)], fallback: Framework?)] = [
            ("go.mod", [("gin-gonic/gin", "Gin", "gin"), ("labstack/echo", "Echo", "go"), ("gofiber/fiber", "Fiber", "go"),
                        ("go-chi/chi", "chi", "go")], Framework(name: "Go", logo: "go")),
            ("Cargo.toml", [("actix-web", "Actix", "actix"), ("axum", "Axum", nil), ("rocket", "Rocket", "rocket")], Framework(name: "Rust", logo: nil)),
            ("mix.exs", [(":phoenix", "Phoenix", "phoenixframework")], Framework(name: "Elixir", logo: "elixir")),
            ("pom.xml", [("spring-boot", "Spring Boot", "spring"), ("quarkus", "Quarkus", "quarkus"), ("ktor", "Ktor", "ktor")], Framework(name: "Java", logo: "openjdk")),
            ("build.gradle", [("spring-boot", "Spring Boot", "spring"), ("quarkus", "Quarkus", "quarkus"), ("ktor", "Ktor", "ktor")], nil),
            ("build.gradle.kts", [("spring-boot", "Spring Boot", "spring"), ("quarkus", "Quarkus", "quarkus"), ("ktor", "Ktor", "ktor")], Framework(name: "Kotlin", logo: "kotlin")),
            ("Package.swift", [("vapor/vapor", "Vapor", "vapor"), ("hummingbird", "Hummingbird", "swift")], Framework(name: "Swift", logo: "swift")),
            ("pubspec.yaml", [("flutter:", "Flutter", "flutter")], Framework(name: "Dart", logo: "dart")),
            ("deno.json", [("$fresh", "Fresh", "fresh")], Framework(name: "Deno", logo: "deno")),
        ]
        for m in manifests {
            guard let t = text(m.file) else { continue }
            if let r = m.rules.first(where: { t.contains($0.needle) }) { return Framework(name: r.name, logo: r.logo) }
            if let f = m.fallback { return f }
        }
        // .NET: a web project file in the folder.
        if let files = try? FileManager.default.contentsOfDirectory(atPath: root), let proj = files.first(where: { $0.hasSuffix(".csproj") }),
           let t = text(proj) {
            return t.contains("Microsoft.NET.Sdk.Web") ? Framework(name: "ASP.NET Core", logo: "dotnet") : Framework(name: ".NET", logo: "dotnet")
        }
        return nil
    }
}
