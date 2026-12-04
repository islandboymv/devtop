import AppKit
import Engine
import Foundation
import ScreenCaptureKit

/// Where process data comes from: the kernel, or sample data in demo mode. Used only from the model's serial sampling queue.
protocol ProcessSource: AnyObject, Sendable {
    func sample() -> Snapshot
    func detail(_ key: ProcKey) -> Detail?
    func systemOnly() -> SystemStats
}
extension Sampler: ProcessSource {}

/// Demo mode: a made-up Mac with a few projects, for screenshots and trying Devtop without any setup.
/// Start it with `DEVTOP_DEMO=1` or the launch argument `-demo YES`.
/// Nothing real is read, started, stopped or contacted, and the user's settings are left alone.
enum Demo {
    /// Set while Diagnose runs in demo mode: Spotlight and a test watcher get busy, so the check has something to explain.
    nonisolated(unsafe) static var busy = false
    static let on: Bool = ProcessInfo.processInfo.environment["DEVTOP_DEMO"] != nil || UserDefaults.standard.bool(forKey: "demo")
    static let home = "/Users/demo", dev = "/Users/demo/dev"
    static let folder = NSTemporaryDirectory() + "devtop-demo"
    static var ports: String { folder + "/PORTS.md" }

    /// Call before the model is created.
    static func setUp() {
        guard on else { return }
        let fm = FileManager.default
        try? fm.removeItem(atPath: folder)
        try? fm.createDirectory(atPath: folder + "/logs", withIntermediateDirectories: true)
        Paths.support = folder; Paths.logs = folder + "/logs"
        StackFile.path = folder + "/stacks.json"; StackRunner.logs = folder + "/logs"
        // Settings for this launch only: the argument domain is never saved.
        var args = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        args["welcomed"] = true; args["portsRegistry"] = ports; args["watched"] = "port:4000\nport:8100"; args["interval"] = 2.0
        for m in Module.allCases { args["module." + m.rawValue] = true }
        UserDefaults.standard.setVolatileDomain(args, forName: UserDefaults.argumentDomain)
        try? registry.write(toFile: ports, atomically: true, encoding: .utf8)
        StackFile.save(stacks)
        seedHistory()
        seedAgents()
    }

    // MARK: Sample machine

    struct P { let pid: Int32, ppid: Int32, name: String, label: String, command: String, path: String, cwd: String, root: String?
               let ports: [UInt16], address: String, cpu: Double, mem: Double, minutes: Double }
    static let now = Date()
    static func start(_ minutes: Double) -> UInt64 { UInt64((now.timeIntervalSince1970 - minutes * 60) * 1e6) }
    static let shop = dev + "/shop-web", api = dev + "/shop-api", blog = dev + "/blog", billing = dev + "/billing"
    static let procs: [P] = [
        P(pid: 1, ppid: 0, name: "launchd", label: "launchd", command: "/sbin/launchd", path: "/sbin/launchd", cwd: "/", root: nil, ports: [], address: "", cpu: 0.2, mem: 12, minutes: 9000),
        P(pid: 310, ppid: 1, name: "WindowServer", label: "WindowServer", command: "WindowServer -daemon", path: "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", cwd: "/", root: nil, ports: [], address: "", cpu: 9, mem: 410, minutes: 9000),
        P(pid: 402, ppid: 1, name: "mds_stores", label: "mds_stores", command: "/System/Library/Frameworks/CoreServices.framework/mds_stores", path: "/System/Library/Frameworks/CoreServices.framework/mds_stores", cwd: "/", root: nil, ports: [], address: "", cpu: 1.5, mem: 88, minutes: 9000),
        P(pid: 1210, ppid: 1, name: "Safari", label: "Safari", command: "/Applications/Safari.app/Contents/MacOS/Safari", path: "/Applications/Safari.app/Contents/MacOS/Safari", cwd: "/", root: nil, ports: [], address: "", cpu: 3.1, mem: 960, minutes: 380),
        P(pid: 1240, ppid: 1, name: "Mail", label: "Mail", command: "/System/Applications/Mail.app/Contents/MacOS/Mail", path: "/System/Applications/Mail.app/Contents/MacOS/Mail", cwd: "/", root: nil, ports: [], address: "", cpu: 0.4, mem: 240, minutes: 900),
        P(pid: 1260, ppid: 1, name: "Music", label: "Music", command: "/System/Applications/Music.app/Contents/MacOS/Music", path: "/System/Applications/Music.app/Contents/MacOS/Music", cwd: "/", root: nil, ports: [], address: "", cpu: 1.2, mem: 180, minutes: 120),
        P(pid: 1300, ppid: 1, name: "Terminal", label: "Terminal", command: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", cwd: "/", root: nil, ports: [], address: "", cpu: 0.6, mem: 150, minutes: 400),
        // shop-web: Next.js
        P(pid: 2001, ppid: 1300, name: "zsh", label: "zsh", command: "-zsh", path: "/bin/zsh", cwd: shop, root: shop, ports: [], address: "", cpu: 0, mem: 3, minutes: 140),
        P(pid: 2002, ppid: 2001, name: "node", label: "next dev", command: "node \(shop)/node_modules/.bin/next dev -p 4000", path: "/opt/homebrew/bin/node", cwd: shop, root: shop, ports: [4000], address: "127.0.0.1", cpu: 7, mem: 860, minutes: 138),
        P(pid: 2003, ppid: 2002, name: "node", label: "next-server", command: "next-server (v16.0.1)", path: "/opt/homebrew/bin/node", cwd: shop, root: shop, ports: [], address: "", cpu: 3, mem: 540, minutes: 138),
        // A tunnel sharing the shop's dev server, for showing tunnel detection.
        P(pid: 2010, ppid: 1300, name: "ngrok", label: "ngrok http", command: "ngrok http 4000 --url=shop-preview.ngrok.app", path: "/opt/homebrew/bin/ngrok", cwd: shop, root: nil, ports: [4040], address: "127.0.0.1", cpu: 0.3, mem: 38, minutes: 25),
        // shop-api: Laravel
        P(pid: 2101, ppid: 1300, name: "zsh", label: "zsh", command: "-zsh", path: "/bin/zsh", cwd: api, root: api, ports: [], address: "", cpu: 0, mem: 3, minutes: 140),
        P(pid: 2102, ppid: 2101, name: "php", label: "artisan serve", command: "php artisan serve --port=8100", path: "/opt/homebrew/bin/php", cwd: api, root: api, ports: [8100], address: "127.0.0.1", cpu: 1.2, mem: 96, minutes: 136),
        P(pid: 2103, ppid: 2101, name: "php", label: "artisan queue:work", command: "php artisan queue:work --tries=3", path: "/opt/homebrew/bin/php", cwd: api, root: api, ports: [], address: "", cpu: 0.5, mem: 72, minutes: 136),
        P(pid: 2104, ppid: 2101, name: "node", label: "vite", command: "node \(api)/node_modules/.bin/vite", path: "/opt/homebrew/bin/node", cwd: api, root: api, ports: [5173], address: "127.0.0.1", cpu: 0.8, mem: 150, minutes: 135),
        // blog: Astro, reachable from the network
        P(pid: 2201, ppid: 1300, name: "node", label: "astro dev", command: "node \(blog)/node_modules/.bin/astro dev --host", path: "/opt/homebrew/bin/node", cwd: blog, root: blog, ports: [4001], address: "*", cpu: 1.4, mem: 230, minutes: 52),
        // billing: Go service
        P(pid: 2301, ppid: 1300, name: "billing", label: "billing", command: "\(billing)/bin/billing serve --addr :8101", path: "\(billing)/bin/billing", cwd: billing, root: billing, ports: [8101], address: "127.0.0.1", cpu: 0.3, mem: 38, minutes: 300),
        // Databases and Docker
        P(pid: 3001, ppid: 1, name: "postgres", label: "postgres", command: "/Users/Shared/DBngin/postgresql/17.0/bin/postgres -D data -p 5432", path: "/Users/Shared/DBngin/postgresql/17.0/bin/postgres", cwd: "/", root: nil, ports: [5432], address: "127.0.0.1", cpu: 0.4, mem: 64, minutes: 2000),
        P(pid: 3002, ppid: 1, name: "redis-server", label: "redis-server", command: "redis-server *:6379", path: "/Users/Shared/DBngin/redis/7.4.0/bin/redis-server", cwd: "/", root: nil, ports: [6379], address: "127.0.0.1", cpu: 0.2, mem: 14, minutes: 2000),
        P(pid: 3003, ppid: 1, name: "mysqld", label: "mysqld", command: "/Users/Shared/DBngin/mysql/8.4/bin/mysqld --port=3306", path: "/Users/Shared/DBngin/mysql/8.4/bin/mysqld", cwd: "/", root: nil, ports: [3306], address: "127.0.0.1", cpu: 0.5, mem: 410, minutes: 2000),
        P(pid: 3100, ppid: 1, name: "com.docker.backend", label: "Docker", command: "/Applications/Docker.app/Contents/MacOS/com.docker.backend", path: "/Applications/Docker.app/Contents/MacOS/com.docker.backend", cwd: "/", root: nil, ports: [1025, 8025], address: "*", cpu: 2.2, mem: 180, minutes: 2000),
        // Coding agents and what they started
        P(pid: 4001, ppid: 1300, name: "codex", label: "codex", command: "codex", path: "/opt/homebrew/bin/codex", cwd: shop, root: shop, ports: [], address: "", cpu: 6, mem: 210, minutes: 44),
        P(pid: 4002, ppid: 4001, name: "node", label: "vitest", command: "node \(shop)/node_modules/.bin/vitest --watch", path: "/opt/homebrew/bin/node", cwd: shop, root: shop, ports: [], address: "", cpu: 4, mem: 310, minutes: 30),
        P(pid: 4003, ppid: 4001, name: "zsh", label: "zsh", command: "/bin/zsh -c npm run lint", path: "/bin/zsh", cwd: shop, root: shop, ports: [], address: "", cpu: 0, mem: 2, minutes: 2),
        P(pid: 4101, ppid: 1300, name: "gemini", label: "gemini", command: "gemini", path: "/opt/homebrew/bin/gemini", cwd: blog, root: blog, ports: [], address: "", cpu: 0.3, mem: 160, minutes: 95),
        // Homebrew services and a local model server
        P(pid: 3201, ppid: 1, name: "nginx", label: "nginx", command: "/opt/homebrew/opt/nginx/bin/nginx -g daemon off;", path: "/opt/homebrew/Cellar/nginx/1.27.3/bin/nginx", cwd: "/", root: nil, ports: [8080], address: "127.0.0.1", cpu: 0, mem: 9, minutes: 2000),
        P(pid: 3202, ppid: 3201, name: "nginx", label: "nginx", command: "nginx: worker process", path: "/opt/homebrew/Cellar/nginx/1.27.3/bin/nginx", cwd: "/", root: nil, ports: [], address: "", cpu: 0, mem: 6, minutes: 2000),
        P(pid: 3301, ppid: 1, name: "ollama", label: "ollama serve", command: "/Applications/Ollama.app/Contents/Resources/ollama serve", path: "/Applications/Ollama.app/Contents/Resources/ollama", cwd: "/", root: nil, ports: [11434], address: "127.0.0.1", cpu: 0.1, mem: 60, minutes: 900),
        P(pid: 3302, ppid: 3301, name: "ollama", label: "ollama runner", command: "/Applications/Ollama.app/Contents/Resources/ollama runner --model qwen2.5-coder --port 52817", path: "/Applications/Ollama.app/Contents/Resources/ollama", cwd: "/", root: nil, ports: [52817], address: "127.0.0.1", cpu: 0.2, mem: 4900, minutes: 20),
        P(pid: 3303, ppid: 3301, name: "ollama", label: "ollama runner", command: "/Applications/Ollama.app/Contents/Resources/ollama runner --model llama3.2 --port 53104", path: "/Applications/Ollama.app/Contents/Resources/ollama", cwd: "/", root: nil, ports: [53104], address: "127.0.0.1", cpu: 0, mem: 2300, minutes: 6),
        // A preview server an agent session left behind
        P(pid: 4201, ppid: 1, name: "Python", label: "http.server", command: "python3 -m http.server 8102", path: "/usr/bin/python3", cwd: "/private/tmp/codex-501/session/scratchpad/preview", root: nil, ports: [8102], address: "127.0.0.1", cpu: 0, mem: 18, minutes: 210),
    ]

    static let containers: [Container] = [
        Container(id: "c1", name: "mailpit", image: "axllent/mailpit", state: "running", status: "Up 2 days (healthy)", compose: "mail", folder: dev + "/infra/mail", ports: [1025, 8025],
                  published: [1025: 1025, 8025: 8025], labels: ["caddy": "http://mail.local", "caddy.reverse_proxy": "{{upstreams 8025}}"], cpu: 0.1, memory: 38 << 20),
        Container(id: "c2", name: "shop-search", image: "meilisearch:v1.9", state: "running", status: "Up 3 hours", compose: "shop", folder: shop, ports: [7700], cpu: 0.6, memory: 140 << 20),
        Container(id: "c3", name: "shop-minio", image: "minio/minio", state: "running", status: "Up 3 hours", compose: "shop", folder: shop, ports: [9000], cpu: 0.2, memory: 96 << 20),
        Container(id: "c4", name: "old-cache", image: "redis:7", state: "exited", status: "Exited (0) 4 days ago", compose: nil, folder: nil, ports: []),
    ]
    static let brew = [
        BrewService(name: "nginx", status: "started", running: true, user: "demo", pid: 3201, command: "/opt/homebrew/opt/nginx/bin/nginx -g daemon off;", log: "/opt/homebrew/var/log/nginx/error.log"),
        BrewService(name: "dnsmasq", status: "started", running: true, user: "root", command: "/opt/homebrew/opt/dnsmasq/sbin/dnsmasq --keep-in-foreground -C /opt/homebrew/etc/dnsmasq.conf"),
        BrewService(name: "mongodb-community@7.0", status: "error", running: false, user: "demo", exitCode: 48, command: "/opt/homebrew/opt/mongodb-community@7.0/bin/mongod --config /opt/homebrew/etc/mongod.conf", log: "/opt/homebrew/var/log/mongodb/output.log"),
        BrewService(name: "rabbitmq", status: "none", running: false, command: "/opt/homebrew/opt/rabbitmq/sbin/rabbitmq-server"),
    ]
    static let models = [
        LoadedModel(name: "qwen2.5-coder:7b", bytes: 4_900 << 20, gpuBytes: 4_900 << 20, parameters: "7.6B", quantization: "Q4_K_M", context: 4096, unloads: now.addingTimeInterval(4 * 60)),
        LoadedModel(name: "llama3.2:3b", bytes: 2_300 << 20, gpuBytes: 2_300 << 20, parameters: "3.2B", quantization: "Q4_K_M", context: 4096, unloads: nil),
    ]
    static let git: [String: GitInfo] = [
        shop: GitInfo(branch: "feature/checkout", changed: 4, untracked: 1, ahead: 2, remote: URL(string: "https://github.com/example/shop-web")),
        api: GitInfo(branch: "main", changed: 1),
        blog: GitInfo(branch: "main"),
        billing: GitInfo(branch: "fix/invoice-rounding", changed: 2, behind: 1),
    ]
    static let sites = [
        HerdSite(name: "shop-api", path: api, tld: "test", linked: true, secure: true, php: nil),
        HerdSite(name: "docs", path: dev + "/docs", tld: "test", linked: false, secure: false, php: "8.3"),
    ]
    static let databases: [(DBServer, DBInfo)] = [
        (DBServer(id: "pg", name: "dev-postgres", type: "PostgreSQL", version: "17.0", port: 5432, running: true, managed: true),
         DBInfo(databases: [.init(name: "shop", bytes: 412 << 20), .init(name: "billing", bytes: 96 << 20), .init(name: "postgres", bytes: 8 << 20)], connections: 7)),
        (DBServer(id: "my", name: "dev-mysql", type: "MySQL", version: "8.4", port: 3306, running: true, managed: true),
         DBInfo(databases: [.init(name: "blog", bytes: 64 << 20), .init(name: "wordpress_old", bytes: 220 << 20)], connections: 2)),
        (DBServer(id: "rd", name: "dev-redis", type: "Redis", version: "7.4.0", port: 6379, running: true, managed: true),
         DBInfo(databases: [.init(name: "db0 · 1840 keys", bytes: nil)], connections: 3, memory: 12 << 20)),
    ]
    static let projectDBs = [ProjectDB(project: "shop-api", engine: "postgresql", port: 5432, database: "shop"), ProjectDB(project: "billing", engine: "postgresql", port: 5432, database: "billing"),
                             ProjectDB(project: "blog", engine: "mysql", port: 3306, database: "blog"), ProjectDB(project: "shop-api", engine: "redis", port: 6379, database: nil)]
    static let storage = [
        StorageItem(name: "Xcode derived data", path: home + "/Library/Developer/Xcode/DerivedData", bytes: 18_400_000_000, kind: "Cache", hint: "Xcode › Settings › Locations"),
        StorageItem(name: "npm cache", path: home + "/.npm", bytes: 4_100_000_000, kind: "Cache", hint: "npm cache clean --force"),
        StorageItem(name: "Homebrew cache", path: home + "/Library/Caches/Homebrew", bytes: 2_300_000_000, kind: "Cache", hint: "brew cleanup -s"),
        StorageItem(name: "Docker Desktop", path: home + "/Library/Containers/com.docker.docker", bytes: 21_000_000_000, kind: "Cache", hint: "docker system prune"),
        StorageItem(name: "shop-web › node_modules", path: shop + "/node_modules", bytes: 1_200_000_000, kind: "Project", hint: ""),
        StorageItem(name: "shop-api › vendor", path: api + "/vendor", bytes: 310_000_000, kind: "Project", hint: ""),
        StorageItem(name: "blog › node_modules", path: blog + "/node_modules", bytes: 640_000_000, kind: "Project", hint: ""),
    ]
    static let cleanup = [
        CleanupItem(title: "old-landing › node_modules", detail: "Project untouched for 214 days. It can be rebuilt from the lock file.", bytes: 880_000_000, action: .trash(dev + "/old-landing/node_modules")),
        CleanupItem(title: "Device support 17.2", detail: "Debug symbols for an older iOS version. Xcode downloads them again if a device needs them.", bytes: 3_900_000_000, action: .trash("")),
        CleanupItem(title: "Container old-cache", detail: "redis:7 · Exited (0) 4 days ago", bytes: nil, action: .container("c4")),
    ]
    static let stacks = [
        Stack(root: shop, parts: [StackPart(name: "web", command: "npm run dev -- -p 4000", port: 4000), StackPart(name: "search", command: "docker compose up meilisearch")]),
        Stack(root: api, parts: [StackPart(name: "app", command: "php artisan serve --port=8100", port: 8100), StackPart(name: "queue", command: "php artisan queue:work"), StackPart(name: "vite", command: "npm run dev")]),
        Stack(root: billing, parts: [StackPart(name: "api", command: "go run ./cmd/billing serve --addr :8101", port: 8101)]),
    ]
    static let suggestions = [
        Stack(root: blog, parts: [StackPart(name: "web", command: "npm run dev -- --port 4001", port: 4001)]),
        Stack(root: dev + "/docs", parts: [StackPart(name: "site", command: "npm run dev -- --port 4003 --strictPort", port: 4003)]),
    ]
    static let registry = """
    # Local dev ports — `~/dev`

    Next free: Web **4002** · API **8103**.

    ## Ranges

    | Range | Use |
    |---|---|
    | 4000–4099 | Web frontends |
    | 8100–8199 | APIs and websockets |

    ## Shared services

    | Port | Service |
    |---|---|
    | 5432 | PostgreSQL |
    | 3306 | MySQL |
    | 6379 | Redis |
    | 1025, 8025 | Mailpit |
    | 5173+ | Vite |

    ## Apps — frontend ports used by OAuth redirect URIs

    | Project | Frontend | Backend |
    |---|---|---|
    | Shop (`shop-web`, `shop-api`) | 4000 | 8100 |

    ## Everything else

    | Port | Project | Service |
    |---|---|---|
    | 4001 | blog | Astro |
    | 8101 | billing | API |
    | 7700 | shop-web | Meilisearch (docker) |
    | 9000 | shop-web | MinIO (docker) |
    """

    // MARK: Saved data

    private static func seedHistory() {
        guard let h = History(path: folder + "/history.sqlite") else { return }
        let projects: [(String, Double, Double)] = [(shop, 9, 1.4e9), (api, 2, 3.2e8), (blog, 1.5, 2.3e8), (billing, 0.4, 4e7)]
        for m in stride(from: 24 * 60, to: 0, by: -1) {
            let t = now.addingTimeInterval(-Double(m) * 60), hour = Double(m) / 60
            let busy = (hour.truncatingRemainder(dividingBy: 24) < 9) ? 1.0 : 0.35 // a working day, then quieter
            var v: [String: (Double, Double)] = [:]
            for (root, cpu, mem) in projects { v[root] = (cpu * busy * (0.7 + 0.6 * wave(m, root.count)), mem * (0.85 + 0.15 * wave(m / 7, root.count))) }
            v[History.system] = (18 * busy + 10 * wave(m, 3), 2.1e10 + 1.5e9 * wave(m / 9, 5))
            h.add(v, at: t)
        }
        h.flush()
        let builds: [(String, String, [Double])] = [(shop, "npm run build", [48, 51, 47, 55, 72, 69]), (api, "composer install", [21, 19, 22]),
                                                    (shop, "npm run test", [31, 29, 33, 30]), (billing, "go test", [6, 6.5, 5.8])]
        for (root, cmd, secs) in builds {
            for (i, s) in secs.enumerated() { h.addBuild(BuildRun(project: root, command: cmd, started: now.addingTimeInterval(-Double(secs.count - i) * 5400), seconds: s)) }
        }
        for m in stride(from: 24 * 60, to: 0, by: -10) {
            let t = now.addingTimeInterval(-Double(m) * 60)
            h.addCheck("port:4000", ms: 38 + 30 * wave(m, 1) + (m % 170 == 0 ? 400 : 0), status: m % 470 == 0 ? 0 : 200, at: t)
            h.addCheck("port:8100", ms: 12 + 8 * wave(m, 2), status: 200, at: t)
        }
    }
    private static func seedAgents() {
        func ref(_ minutesAgo: Double) -> Double { now.addingTimeInterval(-minutesAgo * 60).timeIntervalSinceReferenceDate }
        func spans(_ from: Double, _ to: Double) -> [[String: Any]] {
            stride(from: from, to: to, by: -12).map { m in ["from": ref(m), "to": ref(max(to, m - 12)), "working": Int(m) % 36 < 20] }
        }
        let records: [[String: Any]] = [
            ["pid": 5001, "start": Double(start(600)), "tool": "Codex", "project": "billing", "folder": billing, "ended": ref(420),
             "spans": spans(600, 420), "ports": [8101], "children": [["pid": 5002, "start": Double(start(590)), "label": "go test", "ports": []]]],
            ["pid": 5101, "start": Double(start(320)), "tool": "Codex", "project": NSNull(), "folder": "/private/tmp/codex-501/session/scratchpad", "ended": ref(200),
             "spans": spans(320, 200), "ports": [8102], "children": [["pid": 4201, "start": Double(start(210)), "label": "http.server", "ports": [8102]]]],
        ]
        if let d = try? JSONSerialization.data(withJSONObject: records) { FileManager.default.createFile(atPath: folder + "/agents.json", contents: d) }
    }
    static func wave(_ m: Int, _ seed: Int) -> Double { (sin(Double(m) / 37 + Double(seed)) + sin(Double(m) / 11 + Double(seed) * 2)) / 4 + 0.5 }
}

extension Demo {
    /// Local names for the sample servers: a Caddy route, a Docker label route, a Herd proxy and a hosts-file name Devtop added.
    static let domains: [LocalDomain] = [
        LocalDomain(name: "shop.local", via: .caddy, port: 4000, proxyPort: 80, ours: true),
        LocalDomain(name: "mail.local", via: .caddy, port: 8025, proxyPort: 80, container: "mailpit"),
        LocalDomain(name: "blog.test", via: .herd, port: 4001, proxyPort: 443, secure: true),
        LocalDomain(name: "api.shop.local", via: .hosts, port: 8100, ours: true),
    ]
}

/// A scripted walk through the app for recording the demo video: `DEVTOP_DEMO=1 DEVTOP_TOUR=1`,
/// or one feature's short clip: `DEVTOP_TOUR=search|processes|diagnose|agents`.
@MainActor enum Tour {
    /// Lets a tour scene pick History's time range the way its control does.
    nonisolated static let historyRange = Notification.Name("DevtopTourHistoryRange")
    /// Opens a sheet or window a screen keeps to itself ("stack", "dockerLogs", "welcome", "settings", "settings-<tab>", "close").
    nonisolated static let open = Notification.Name("DevtopTourOpen")
    static var on: Bool { Demo.on && ProcessInfo.processInfo.environment["DEVTOP_TOUR"] != nil }
    static var scene: String? { on ? ProcessInfo.processInfo.environment["DEVTOP_TOUR"] : nil }
    static func run(_ model: Model) {
        guard on else { return }
        // DEVTOP_TOUR_SCREEN=<n> records on another display (for example an external one), at 1600×1000 points.
        if let n = ProcessInfo.processInfo.environment["DEVTOP_TOUR_SCREEN"].flatMap(Int.init), NSScreen.screens.indices.contains(n),
           let w = NSApp.windows.filter({ $0.isVisible && $0.frame.width > 600 }).max(by: { $0.frame.width < $1.frame.width }) {
            let width = ProcessInfo.processInfo.environment["DEVTOP_TOUR_WIDTH"].flatMap(Double.init) ?? 1600
            let v = NSScreen.screens[n].visibleFrame, size = NSSize(width: min(width, v.width), height: min(1000, v.height))
            w.setFrame(NSRect(x: v.midX - size.width / 2, y: v.midY - size.height / 2, width: size.width, height: size.height), display: true)
        }
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
            func done() { print("TOUR-DONE"); fflush(stdout) }
            print("TOUR-START"); fflush(stdout)
            func key(_ pid: Int32) -> ProcKey? { Demo.procs.first { $0.pid == pid }.map { ProcKey(pid: pid, start: Demo.start($0.minutes)) } }
            // Short scenes for the website's feature clips: DEVTOP_TOUR=<scene>.
            switch ProcessInfo.processInfo.environment["DEVTOP_TOUR"] {
            case "search": // ⌘K: type a port, see what's on it
                model.section = .overview; await wait(1.5)
                model.paletteSeed = "4000"; model.palette = true; await wait(4.2)
                model.palette = false; await wait(1.0)
                return done()
            case "processes": // search the process list, then inspect one
                model.show(.processes); model.inspector = false; await wait(1.5)
                for c in "project:shop cpu>2" { model.query.append(c); await wait(0.09) }
                await wait(1.6)
                if let k = key(2002) { model.inspector = true; model.select(k) }
                await wait(3.0)
                return done()
            case "diagnose": // the 10-second "why is my Mac slow?" check (3 seconds in demo mode)
                model.section = .overview; await wait(1.2)
                model.diagnoseSheet = true; await wait(7.5)
                model.diagnoseSheet = false; await wait(0.8)
                return done()
            case "agents": // sessions, then a server an agent left running
                model.section = .agents; await wait(3.5)
                if let k = key(4201) { model.inspect(k) }
                await wait(3.5)
                return done()
            case "homebrew": // brew services with their state, memory and ports
                model.section = .brew; await wait(5.5)
                return done()
            case "models": // what a local model server has loaded
                model.section = .overview; await wait(5.5)
                return done()
            case "sessions": // the session chart at the bottom of Agents
                model.section = .agents; await wait(3.0)
                return done()
            case "domains": // local names on server cards, then one port's domains
                model.section = .overview; await wait(2.5)
                model.domainTarget = model.digests.digest.servers.first { $0.port == 4000 }; await wait(3.0)
                model.domainTarget = nil; await wait(0.6)
                model.show(.ports); await wait(2.5)
                return done()
            case "screens": // every screen for a still each (2.2 s apart), then the Domains sheet and the palette
                for sec in Section.allCases { model.section = sec; await wait(2.2) }
                model.section = .overview; await wait(1.0)
                model.domainTarget = model.digests.digest.servers.first { $0.port == 4000 }; await wait(2.2)
                model.domainTarget = nil; await wait(0.8)
                model.paletteSeed = "4000"; model.palette = true; await wait(2.2)
                model.palette = false; await wait(0.5)
                return done()
            case "surfaces": // every sheet, panel and window, one still each into DEVTOP_SHOTS
                let dir = ProcessInfo.processInfo.environment["DEVTOP_SHOTS"] ?? NSTemporaryDirectory()
                func post(_ s: String) { NotificationCenter.default.post(name: Tour.open, object: s) }
                func snap(_ name: String, _ settle: Double = 1.6) async { await wait(settle); await TourShot.save(name, dir) }
                model.section = .overview; await snap("overview", 2.5)
                let web = Demo.procs.first { $0.pid == 2002 }.flatMap { key($0.pid) }
                model.show(.ports); if let web { model.select(web) }; model.inspector = true; await snap("ports-inspector")
                if let web { model.inspect(web) }; await snap("processes-inspector")
                model.inspector = false; model.show(.projects); await snap("projects")
                model.section = .overview; model.paletteSeed = "4000"; model.palette = true; await snap("palette")
                model.palette = false
                model.domainTarget = model.digests.digest.servers.first { $0.port == 4000 }; await snap("sheet-domains")
                model.domainTarget = nil; await wait(0.8)
                model.diagnoseSheet = true; await snap("sheet-diagnose", 12)
                model.diagnoseSheet = false; await wait(0.8)
                if let p = model.live.snapshot?.procs.first(where: { $0.pid == 2002 }) { model.showLogs("shop-web :4000", proc: p, root: p.projectRoot) }; await snap("sheet-logs")
                model.logs = nil; await wait(0.8)
                model.section = .stacks; await wait(1.2); post("stack"); await snap("sheet-stack-editor")
                post("close"); await wait(0.8)
                model.section = .docker; await wait(1.2); post("dockerLogs"); await snap("sheet-docker-logs")
                post("close"); await wait(0.8)
                model.section = .overview; post("welcome"); await snap("sheet-welcome")
                post("close"); await wait(0.8)
                Delegate.current?.status.toggle(); await snap("menu-bar-panel", 2.5)
                Delegate.current?.status.toggle(); await wait(0.8)
                Delegate.current?.hotKey.toggle(); await snap("quick-panel")
                Delegate.current?.hotKey.toggle(); await wait(0.8)
                post("settings"); await wait(1.5)
                for t in ["general", "modules", "integrations", "data"] { post("settings-" + t); await snap("settings-" + t, 1.2) }
                NSApp.windows.first { $0.identifier?.rawValue.contains("Settings") == true || $0.title.contains("Settings") || $0.title == "General" }?.close()
                return done()
            case "history": // switching the time range
                model.section = .history; await wait(2.0)
                for r in ["7d", "1h", "30d", "24h"] { NotificationCenter.default.post(name: Tour.historyRange, object: r); await wait(1.6) }
                return done()
            default: break
            }
            model.section = .overview; await wait(4.0)
            for (s, t) in [(Section.stacks, 3.0), (.agents, 3.0), (.services, 2.8), (.history, 2.8)] { model.section = s; await wait(t) }
            model.section = .overview; await wait(1.2)
            model.paletteSeed = "4000"; model.palette = true; await wait(3.6)
            model.palette = false; await wait(1.0)
            done()
        }
    }
}

/// Sample processes that move a little on every refresh.
final class DemoSource: ProcessSource, @unchecked Sendable { // only touched on the sampling queue
    private var tick = 0
    private var cpuRing: [Int32: [Float]] = [:]
    func sample() -> Snapshot {
        tick += 1
        let procs = Demo.procs.map { p -> Proc in
            var cpu = max(0, p.cpu * (0.6 + 0.8 * Demo.wave(tick * 3, Int(p.pid))))
            if Demo.busy, p.name == "mds_stores" { cpu = 58 + 10 * Demo.wave(tick * 5, 3) }
            if Demo.busy, p.pid == 4002 { cpu = 46 + 8 * Demo.wave(tick * 4, 5) } // vitest --watch in shop-web
            var ring = cpuRing[p.pid] ?? []; ring.append(Float(cpu)); if ring.count > 30 { ring.removeFirst() }; cpuRing[p.pid] = ring
            return Proc(key: ProcKey(pid: p.pid, start: Demo.start(p.minutes)), ppid: p.ppid, uid: 501, name: p.name, label: p.label, command: p.command,
                        path: p.path, cwd: p.cwd, projectRoot: p.root, cpu: cpu, memory: UInt64(p.mem * (0.97 + 0.06 * Demo.wave(tick, Int(p.pid))) * 1_048_576),
                        listeners: p.ports.map { Listener(port: $0, address: p.address) }, cpuAverage: cpu,
                        diskRead: p.name == "mds_stores" ? 0.6e6 + 3.2e6 * Demo.wave(tick * 3, 7) : 0,
                        diskWrite: p.pid == 2003 ? 0.3e6 + 1.6e6 * Demo.wave(tick * 4, 9) : 0)
        }
        return Snapshot(procs: procs, system: systemOnly(), sampleMillis: 3, restricted: 0)
    }
    func systemOnly() -> SystemStats {
        var s = SystemStats()
        let w = Demo.wave(tick * 2, 7)
        s.cpu = 14 + 12 * w; s.user = s.cpu * 0.7; s.kernel = s.cpu * 0.3
        s.cores = (0..<10).map { i in i < 2 ? 30 + 40 * Demo.wave(tick + i * 5, i) : 5 + 30 * Demo.wave(tick * 2 + i * 3, i) }
        s.efficiencyCores = 2
        s.memoryTotal = 32 << 30; s.memoryUsed = UInt64(Double(21 << 30) + 1.2e9 * w)
        s.app = UInt64(Double(s.memoryUsed) * 0.74); s.wired = 3 << 30; s.compressed = 1_300_000_000; s.cached = 6 << 30; s.swapUsed = 0
        s.down = 180_000 + 900_000 * Demo.wave(tick * 5, 1); s.up = 22_000 + 60_000 * Demo.wave(tick * 4, 2)
        s.received = UInt64(310_000_000 + tick * 400_000); s.sent = UInt64(42_000_000 + tick * 50_000)
        s.diskTotal = 994_000_000_000; s.diskFree = 412_000_000_000
        return s
    }
    func detail(_ key: ProcKey) -> Detail? {
        guard let p = Demo.procs.first(where: { $0.pid == key.pid }) else { return nil }
        let ring = cpuRing[p.pid] ?? []
        return Detail(key: key, threads: Int(p.pid % 23) + 4, files: ["3  \(p.cwd)/package.json", "4  \(p.cwd)/storage/logs/laravel.log"].filter { _ in p.root != nil },
                      sockets: p.ports.map { "5  TCP \(p.address):\($0) listening" } + (p.root != nil ? ["6  TCP 127.0.0.1:52811 → 127.0.0.1:5432"] : []),
                      cpuHistory: ring, memoryHistory: ring.map { _ in Float(p.mem) })
    }
}

/// Saves what the demo process shows on screen, every window it has open (sheets, popovers and panels included),
/// cropped to them. Other apps never appear: only this process's windows are composited.
@MainActor enum TourShot {
    static func save(_ name: String, _ dir: String) async {
        guard let c = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return }
        // The status item's button (status level) is left out; it is a strip at the top of the screen.
        let status = Int(CGWindowLevelForKey(.statusWindow)), pid = getpid()
        let own: [SCWindow] = c.windows.filter { $0.owningApplication?.processID == pid }
        let mine: [SCWindow] = own.filter { w in w.windowLayer != status && w.frame.width > 40 && w.frame.height > 40 }
        // One image per display that shows any of them, cropped to the area they cover there.
        for (i, d) in c.displays.filter({ d in mine.contains { $0.frame.intersects(d.frame) } }).enumerated() {
            let here = mine.filter { $0.frame.intersects(d.frame) }
            let k = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == d.displayID }?.backingScaleFactor ?? 2
            let cfg = SCStreamConfiguration()
            cfg.width = Int(d.frame.width * k); cfg.height = Int(d.frame.height * k); cfg.showsCursor = false
            guard let full = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, including: here), configuration: cfg),
                  let img = full.cropping(to: opaque(full)) else { continue }
            let file = i == 0 ? name : "\(name)-\(i + 1)"
            try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(file).png"))
        }
        print("SHOT \(name)"); fflush(stdout)
    }
    /// Everything but this app's windows is transparent; the windows are where the pixels are.
    private static func opaque(_ img: CGImage) -> CGRect {
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return CGRect(x: 0, y: 0, width: w, height: h) }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var minX = w, minY = h, maxX = 0, maxY = 0
        for y in stride(from: 0, to: h, by: 2) { for x in stride(from: 0, to: w, by: 2) where px[(y * w + x) * 4 + 3] > 200 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
        return maxX > minX ? CGRect(x: minX, y: minY, width: maxX - minX + 2, height: maxY - minY + 2) : CGRect(x: 0, y: 0, width: w, height: h)
    }
}
