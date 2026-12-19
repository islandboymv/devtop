import AppKit
import Engine
import Foundation
import ScreenCaptureKit
import UserNotifications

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
        || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" // Xcode previews only ever show demo data
        || isTestBuild(Bundle.main, ProcessInfo.processInfo.environment)
    /// A build run straight from the source tree, not a packaged app. It shows sample data unless it is told otherwise:
    /// opened by mistake (macOS reopens such a copy without its launch settings), it must not change the developer's own
    /// projects. DEVTOP_CHECK=1 runs it on this Mac's data; tests and measuring name their own history file.
    static func isTestBuild(_ b: Bundle, _ env: [String: String]) -> Bool {
        let loose = b.bundleIdentifier == nil && b.executableURL?.lastPathComponent == "DevtopApp"
        return (loose || b.object(forInfoDictionaryKey: "DevtopTestBuild") != nil) && env["DEVTOP_CHECK"] != "1" && env["DEVTOP_HISTORY"] == nil
    }
    static let home = "/Users/demo", dev = "/Users/demo/dev"
    /// `-demoScene ready` shows six projects, all stopped and ready to start; `-demoScene running` the same six, all
    /// running with nothing wrong. Without it the sample Mac has a crash, an error and a few warnings to look at.
    enum Scene: String { case ready, running }
    static let scene = UserDefaults.standard.string(forKey: "demoScene").flatMap(Scene.init(rawValue:))
    private static let sceneProjects: Set<String> = [shop, api, blog, billing, mobile, admin]
    /// Each demo copy gets its own folder, so two running at once never delete each other's files.
    static let folder = NSTemporaryDirectory() + "devtop-demo-\(getpid())"
    static var ports: String { folder + "/PORTS.md" }

    /// Call before the model is created.
    static func setUp() {
        guard on else { return }
        let fm = FileManager.default
        // Clear folders left by demo copies that have quit; a folder whose copy is still running is left alone.
        let tmp = NSTemporaryDirectory()
        for name in (try? fm.contentsOfDirectory(atPath: tmp)) ?? [] where name.hasPrefix("devtop-demo") {
            if let pid = Int32(name.dropFirst("devtop-demo-".count)), pid != getpid(), kill(pid, 0) == 0 { continue }
            try? fm.removeItem(atPath: tmp + name)
        }
        try? fm.createDirectory(atPath: folder + "/logs", withIntermediateDirectories: true)
        Paths.support = folder; Paths.logs = folder + "/logs"
        StackFile.path = folder + "/stacks.json"; StackRunner.logs = folder + "/logs"
        // Settings for this launch only: the argument domain is never saved.
        var args = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        args["welcomed"] = true; args["portsRegistry"] = ports; args["watched"] = "port:4000\nport:8100"; args["interval"] = 2.0
        for m in Module.allCases { args["module." + m.rawValue] = true }
        // The look and layout start from Devtop's defaults, not what this Mac's user saved, so demos and recordings are
        // the same everywhere. Anything passed at launch (such as -appearance light) still wins.
        let look: [String: Any] = ["agentsTimelineMinutes": 360, "sidebarFolded": "",
                                   "dismissed": "", "appearance": "system"]
        for (k, v) in look where args[k] == nil { args[k] = v }
        UserDefaults.standard.setVolatileDomain(args, forName: UserDefaults.argumentDomain)
        try? registry.write(toFile: ports, atomically: true, encoding: .utf8)
        StackFile.save(stacks)
        seedHistory()
        seedAgents()
        seedLogs()
    }

    /// Output from earlier runs of two sample stacks, so the project log view has something real to show.
    static func seedLogs() {
        let t = { (m: Int) in Date(timeIntervalSinceNow: Double(-m * 60)).formatted(.iso8601.time(includingFractionalSeconds: false)) }
        let out: [(String, String, [String])] = [
            (api, "app", ["── php artisan serve --port=8100 ──", "   INFO  Server running on [http://127.0.0.1:8100].", "  Press Ctrl+C to stop the server",
                          "  \(t(14)) /api/products ........................... ~ 12ms", "  \(t(13)) /api/cart ............................... ~ 8ms",
                          "[\(t(9))] local.ERROR: Undefined array key \"sku\" {\"exception\":\"[object] (ErrorException(code: 0): Undefined array key \\\"sku\\\" at app/Http/Controllers/CartController.php:48)\"}",
                          "#0 app/Services/Pricing.php(112): App\\Http\\Controllers\\CartController->add()",
                          "  \(t(8)) /api/cart ............................... ~ 41ms", "  \(t(3)) /api/checkout ........................... ~ 96ms"]),
            (api, "queue", ["── php artisan queue:work ──", "  \(t(12)) App\\Jobs\\SendReceipt ................. RUNNING", "  \(t(12)) App\\Jobs\\SendReceipt ........... 210ms DONE",
                            "  \(t(6)) App\\Jobs\\SyncStock ................... RUNNING", "  \(t(6)) App\\Jobs\\SyncStock .................... FAIL",
                            "  Warning: stock feed answered slowly (4.2s) in app/Jobs/SyncStock.php:31"]),
            (api, "vite", ["── npm run dev ──", "  VITE v7.1.4  ready in 412 ms", "  ➜  Local:   http://localhost:4101/", "  ➜  LARAVEL v12.4.0  plugin v2.0.1",
                           "\(t(5)) [vite] hmr update /resources/js/pages/Cart.vue", "\(t(4)) [vite] Internal server error: resources/js/pages/Cart.vue:27:14: Unexpected token",
                           "\(t(2)) [vite] hmr update /resources/js/pages/Cart.vue (x2)"]),
            (ml, "worker", ["── celery -A app.worker worker ──", "celery worker starting", "Traceback (most recent call last):",
                            "  File \"\(ml)/app/worker.py\", line 22, in <module>", "    broker.ensure_connection()",
                            "redis.exceptions.ConnectionError: Error 61 connecting to localhost:6380. Connection refused."]),
        ]
        for (root, part, lines) in out {
            let path = StackRunner.logPath(root, part)
            try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    // MARK: Sample machine

    struct P { let pid: Int32, ppid: Int32, name: String, label: String, command: String, path: String, cwd: String, root: String?
               let ports: [UInt16], address: String, cpu: Double, mem: Double, minutes: Double }
    static let now = Date()
    static func start(_ minutes: Double) -> UInt64 { UInt64((now.timeIntervalSince1970 - minutes * 60) * 1e6) }
    static let shop = dev + "/shop-web", api = dev + "/shop-api", blog = dev + "/blog", billing = dev + "/billing"
    static let mobile = dev + "/mobile", admin = dev + "/admin", ml = dev + "/ml-api", edge = dev + "/edge"

    /// Cards as they'd come while working, for screenshots (-demoToasts YES).
    @MainActor static func toasts() {
        func c(_ t: String, _ b: String, _ info: [String: Any], _ cat: String = "") -> UNMutableNotificationContent {
            let n = UNMutableNotificationContent(); n.title = t; n.body = b; n.userInfo = info; n.categoryIdentifier = cat; return n
        }
        Toasts.shared.show(c("Mail to lee@example.com", "Your order #1042 has shipped", ["kind": "mail"]), id: "demo-mail")
        Toasts.shared.show(c("shop-web: tests passed", "128 passed in 14s", ["kind": "tests", "root": shop]), id: "demo-tests")
        Toasts.shared.show(c("billing · api stopped", "Exited with code 1\npanic: dial tcp 127.0.0.1:5432: connect: connection refused", ["root": billing, "part": "api"], "crash"), id: "demo-crash")
    }
    /// ml-api's background work: its Celery worker runs as a part, beat has no part yet, and a switch is unset.
    static func pythonJobs(_ root: String) -> [PythonJobs.Report] {
        guard root == ml else { return [] }
        var r = PythonJobs.Report(folder: "")
        r.runners = [.init(title: "Celery worker", command: ".venv/bin/celery -A app.worker worker -l info", words: ["celery", "worker"], why: "queued tasks wait and never run"),
                     .init(title: "Celery beat", command: ".venv/bin/celery -A app.worker beat -l info", words: ["celery", "beat"], why: "the timed tasks below never start")]
        r.scheduler = "Celery beat"
        r.jobs = [.init(name: "reindex_embeddings", when: "every hour", file: "app/worker.py"),
                  .init(name: "expire_sessions", when: "every 15 minutes", file: "app/worker.py"),
                  .init(name: "nightly_report", when: "cron hour=3 minute=0", file: "app/worker.py")]
        r.unset = ["REPORTS_ENABLED"]
        return [r]
    }
    /// The sample processes in the scene asked for.
    static let procs: [P] = {
        guard let scene else { return everyProc }
        let agents: Set<Int32> = [2010, 4001, 4002, 4003, 4101, 4201, 4301]
        let left = everyProc.filter { p in
            !agents.contains(p.pid) && (p.root.map { scene == .running && sceneProjects.contains($0) } ?? true)
        }
        guard scene == .running else { return left }
        return left + [P(pid: 2501, ppid: 1300, name: "ruby", label: "rails server", command: "ruby bin/rails server -p 4003", path: "/opt/homebrew/bin/ruby", cwd: admin, root: admin,
                         ports: [4003], address: "127.0.0.1", cpu: 0.9, mem: 310, minutes: 60)]
    }()
    private static let everyProc: [P] = [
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
        P(pid: 2104, ppid: 2101, name: "node", label: "vite", command: "node \(api)/node_modules/.bin/vite --port 4101 --strictPort", path: "/opt/homebrew/bin/node", cwd: api, root: api, ports: [4101], address: "127.0.0.1", cpu: 0.8, mem: 150, minutes: 135),
        // blog: Astro, reachable from the network
        P(pid: 2201, ppid: 1300, name: "node", label: "astro dev", command: "node \(blog)/node_modules/.bin/astro dev --host", path: "/opt/homebrew/bin/node", cwd: blog, root: blog, ports: [4001], address: "*", cpu: 1.4, mem: 230, minutes: 52),
        // billing: Go service
        P(pid: 2301, ppid: 1300, name: "go", label: "go run", command: "go run ./cmd/billing serve --addr :8101", path: "/opt/homebrew/bin/go", cwd: billing, root: billing, ports: [8101], address: "127.0.0.1", cpu: 0.3, mem: 38, minutes: 300),
        // mobile: Expo, open to the network so a phone can load it
        P(pid: 2401, ppid: 1300, name: "zsh", label: "zsh", command: "-zsh", path: "/bin/zsh", cwd: mobile, root: mobile, ports: [], address: "", cpu: 0, mem: 3, minutes: 80),
        P(pid: 2402, ppid: 2401, name: "node", label: "expo start", command: "node \(mobile)/node_modules/.bin/expo start --port 4002", path: "/opt/homebrew/bin/node", cwd: mobile, root: mobile, ports: [4002], address: "*", cpu: 2.1, mem: 420, minutes: 78),
        // ml-api: FastAPI with a Celery worker
        P(pid: 2601, ppid: 1300, name: "python3", label: "uvicorn", command: "python3 -m uvicorn app.main:app --reload --port 8103", path: "\(ml)/.venv/bin/python3", cwd: ml, root: ml, ports: [8103], address: "127.0.0.1", cpu: 1.1, mem: 210, minutes: 160),
        P(pid: 2602, ppid: 1300, name: "python3", label: "celery worker", command: "\(ml)/.venv/bin/celery -A app.worker worker --loglevel=info", path: "\(ml)/.venv/bin/python3", cwd: ml, root: ml, ports: [], address: "", cpu: 0.4, mem: 190, minutes: 158),
        // Databases and Docker
        P(pid: 3001, ppid: 1, name: "postgres", label: "postgres", command: "/Users/Shared/DBngin/postgresql/17.0/bin/postgres -D data -p 5432", path: "/Users/Shared/DBngin/postgresql/17.0/bin/postgres", cwd: "/", root: nil, ports: [5432], address: "127.0.0.1", cpu: 0.4, mem: 64, minutes: 2000),
        P(pid: 3002, ppid: 1, name: "redis-server", label: "redis-server", command: "redis-server *:6379", path: "/Users/Shared/DBngin/redis/7.4.0/bin/redis-server", cwd: "/", root: nil, ports: [6379], address: "127.0.0.1", cpu: 0.2, mem: 14, minutes: 2000),
        P(pid: 3003, ppid: 1, name: "mysqld", label: "mysqld", command: "/Users/Shared/DBngin/mysql/8.4/bin/mysqld --port=3306", path: "/Users/Shared/DBngin/mysql/8.4/bin/mysqld", cwd: "/", root: nil, ports: [3306], address: "127.0.0.1", cpu: 0.5, mem: 410, minutes: 2000),
        P(pid: 3100, ppid: 1, name: "com.docker.backend", label: "Docker", command: "/Applications/Docker.app/Contents/MacOS/com.docker.backend", path: "/Applications/Docker.app/Contents/MacOS/com.docker.backend", cwd: "/", root: nil, ports: [1025, 8025, 6333], address: "*", cpu: 2.2, mem: 180, minutes: 2000),
        // Coding agents and what they started
        P(pid: 4001, ppid: 1300, name: "codex", label: "codex", command: "codex", path: "/opt/homebrew/bin/codex", cwd: shop, root: shop, ports: [], address: "", cpu: 6, mem: 210, minutes: 44),
        P(pid: 4002, ppid: 4001, name: "node", label: "vitest", command: "node \(shop)/node_modules/.bin/vitest --watch", path: "/opt/homebrew/bin/node", cwd: shop, root: shop, ports: [], address: "", cpu: 4, mem: 310, minutes: 30),
        P(pid: 4003, ppid: 4001, name: "zsh", label: "zsh", command: "/bin/zsh -c npm run lint", path: "/bin/zsh", cwd: shop, root: shop, ports: [], address: "", cpu: 0, mem: 2, minutes: 2),
        P(pid: 4301, ppid: 1300, name: "aider", label: "aider", command: "aider --model ollama_chat/qwen2.5-coder", path: "\(home)/.local/bin/aider", cwd: ml, root: ml, ports: [], address: "", cpu: 4.5, mem: 120, minutes: 12),
        P(pid: 4101, ppid: 1300, name: "gemini", label: "gemini", command: "gemini", path: "/opt/homebrew/bin/gemini", cwd: blog, root: blog, ports: [], address: "", cpu: 0.3, mem: 160, minutes: 95),
        // Homebrew services and a local model server
        P(pid: 3201, ppid: 1, name: "nginx", label: "nginx", command: "/opt/homebrew/opt/nginx/bin/nginx -g daemon off;", path: "/opt/homebrew/Cellar/nginx/1.27.3/bin/nginx", cwd: "/", root: nil, ports: [8080], address: "127.0.0.1", cpu: 0, mem: 9, minutes: 2000),
        P(pid: 3202, ppid: 3201, name: "nginx", label: "nginx", command: "nginx: worker process", path: "/opt/homebrew/Cellar/nginx/1.27.3/bin/nginx", cwd: "/", root: nil, ports: [], address: "", cpu: 0, mem: 6, minutes: 2000),
        P(pid: 3301, ppid: 1, name: "ollama", label: "ollama serve", command: "/Applications/Ollama.app/Contents/Resources/ollama serve", path: "/Applications/Ollama.app/Contents/Resources/ollama", cwd: "/", root: nil, ports: [11434], address: "127.0.0.1", cpu: 0.1, mem: 60, minutes: 900),
        P(pid: 3302, ppid: 3301, name: "ollama", label: "ollama runner", command: "/Applications/Ollama.app/Contents/Resources/ollama runner --model qwen2.5-coder --port 52817", path: "/Applications/Ollama.app/Contents/Resources/ollama", cwd: "/", root: nil, ports: [52817], address: "127.0.0.1", cpu: 0.2, mem: 4900, minutes: 20),
        P(pid: 3303, ppid: 3301, name: "ollama", label: "ollama runner", command: "/Applications/Ollama.app/Contents/Resources/ollama runner --model llama3.2 --port 53104", path: "/Applications/Ollama.app/Contents/Resources/ollama", cwd: "/", root: nil, ports: [53104], address: "127.0.0.1", cpu: 0, mem: 2300, minutes: 6),
        P(pid: 3304, ppid: 3301, name: "ollama", label: "ollama runner", command: "/Applications/Ollama.app/Contents/Resources/ollama runner --model nomic-embed-text --port 53390", path: "/Applications/Ollama.app/Contents/Resources/ollama", cwd: "/", root: nil, ports: [53390], address: "127.0.0.1", cpu: 0.1, mem: 300, minutes: 3),
        // A preview server an agent session left behind
        P(pid: 4201, ppid: 1, name: "Python", label: "http.server", command: "python3 -m http.server 8102", path: "/usr/bin/python3", cwd: "/private/tmp/codex-501/session/scratchpad/preview", root: nil, ports: [8102], address: "127.0.0.1", cpu: 0, mem: 18, minutes: 210),
    ]

    static let containers: [Container] = scene == nil ? everyContainer : everyContainer.filter { $0.compose == "mail" }
    private static let everyContainer: [Container] = [
        Container(id: "c1", name: "mailpit", image: "axllent/mailpit", state: "running", status: "Up 2 days (healthy)", compose: "mail", folder: dev + "/infra/mail", ports: [1025, 8025],
                  published: [1025: 1025, 8025: 8025], labels: ["caddy": "http://mail.local", "caddy.reverse_proxy": "{{upstreams 8025}}"], cpu: 0.1, memory: 38 << 20),
        Container(id: "c2", name: "shop-search", image: "meilisearch:v1.9", state: "running", status: "Up 3 hours", compose: "shop", folder: shop, ports: [7700], cpu: 0.6, memory: 140 << 20),
        Container(id: "c3", name: "shop-minio", image: "minio/minio", state: "running", status: "Up 3 hours", compose: "shop", folder: shop, ports: [9000], cpu: 0.2, memory: 96 << 20),
        Container(id: "c5", name: "ml-qdrant", image: "qdrant/qdrant:v1.12", state: "running", status: "Up 2 hours", compose: "ml-api", folder: ml, ports: [6333], cpu: 0.9, memory: 210 << 20),
        Container(id: "c7", name: "admin-mailcatcher", image: "sj26/mailcatcher", state: "exited", status: "Exited (137) 2 hours ago", compose: "admin", folder: admin, ports: []),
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
        LoadedModel(name: "nomic-embed-text", bytes: 300 << 20, gpuBytes: 300 << 20, parameters: "137M", quantization: "F16", context: 8192, unloads: now.addingTimeInterval(2 * 60)),
        LoadedModel(name: "llama3.2:3b", bytes: 2_300 << 20, gpuBytes: 2_300 << 20, parameters: "3.2B", quantization: "Q4_K_M", context: 4096, unloads: nil),
    ]
    static let git: [String: GitInfo] = [
        shop: GitInfo(branch: "feature/checkout", changed: 4, untracked: 1, ahead: 2, remote: URL(string: "https://github.com/example/shop-web")),
        api: GitInfo(branch: "main", changed: 1),
        blog: GitInfo(branch: "main"),
        billing: GitInfo(branch: "fix/invoice-rounding", changed: 2, behind: 1),
        mobile: GitInfo(branch: "release/2.4", ahead: 1),
        admin: GitInfo(branch: "feature/audit-log", changed: 7, untracked: 2),
        ml: GitInfo(branch: "main", behind: 3),
        edge: GitInfo(branch: "perf/zero-copy", changed: 3, ahead: 4),
    ]
    static let sites = [
        HerdSite(name: "shop-api", path: api, tld: "test", linked: true, secure: true, php: nil),
        HerdSite(name: "docs", path: dev + "/docs", tld: "test", linked: false, secure: false, php: "8.3"),
    ]
    static let databases: [(DBServer, DBInfo)] = [
        ({ var s = DBServer(id: "devtop:postgresql-17-5432", name: "PostgreSQL 17", type: "PostgreSQL", version: "17.6", port: 5432, running: true, managed: true); s.source = .devtop; s.formula = "postgresql@17"; return s }(),
         DBInfo(databases: [.init(name: "ml", bytes: 1_340 << 20), .init(name: "shop", bytes: 412 << 20), .init(name: "billing", bytes: 96 << 20), .init(name: "admin_development", bytes: 54 << 20), .init(name: "postgres", bytes: 8 << 20)], connections: 14)),
        (DBServer(id: "my", name: "dev-mysql", type: "MySQL", version: "8.4", port: 3306, running: true, managed: true),
         DBInfo(databases: [.init(name: "blog", bytes: 64 << 20), .init(name: "wordpress_old", bytes: 220 << 20)], connections: 2)),
        (DBServer(id: "rd", name: "dev-redis", type: "Redis", version: "7.4.0", port: 6379, running: true, managed: true),
         DBInfo(databases: [.init(name: "db0 · 1840 keys", bytes: nil), .init(name: "db1 · 312 keys", bytes: nil)], connections: 6, memory: 18 << 20)),
    ]
    static let projectDBs = [ProjectDB(project: "shop-api", engine: "postgresql", port: 5432, database: "shop"), ProjectDB(project: "billing", engine: "postgresql", port: 5432, database: "billing"),
                             ProjectDB(project: "blog", engine: "mysql", port: 3306, database: "blog"), ProjectDB(project: "shop-api", engine: "redis", port: 6379, database: nil),
                             ProjectDB(project: "ml-api", engine: "postgresql", port: 5432, database: "ml"), ProjectDB(project: "ml-api", engine: "redis", port: 6379, database: nil),
                             ProjectDB(project: "admin", engine: "postgresql", port: 5432, database: "admin_dev"), ProjectDB(project: "admin", engine: "redis", port: 6379, database: nil)]
    /// Sample setup checks: shop-api is missing two settings and runs a newer Node than it asks for.
    static func envReport(_ project: String) -> EnvCheck.Report {
        var r = EnvCheck.Report(example: ".env.example", hasEnv: true)
        switch project {
        case "shop-api":
            r.missing = ["STRIPE_SECRET", "MEILISEARCH_KEY"]
            r.versions = [.init(tool: "node", wanted: "20", file: ".nvmrc", found: "22.11.0"), .init(tool: "php", wanted: "^8.2", file: "composer.json", found: "8.3.14")]
        case "admin": r.hasEnv = false
        default: r.versions = [.init(tool: "node", wanted: ">=20", file: "package.json", found: "22.11.0")]
        }
        return r
    }
    /// Sample backups for the project page.
    static func backups(_ db: String) -> [DBTools.Backup] {
        let ages: [(hours: Int, megabytes: UInt64)] = [(2, 412), (26, 405), (170, 388)]
        return ages.map { a -> DBTools.Backup in
            let path = home + "/Library/Application Support/Devtop/Backups/" + db + "-" + String(a.hours) + ".dump"
            return DBTools.Backup(path: path, database: db, date: Date(timeIntervalSinceNow: Double(-a.hours * 3600)), bytes: a.megabytes << 20)
        }
    }
    static let storage = [
        StorageItem(name: "Xcode derived data", path: home + "/Library/Developer/Xcode/DerivedData", bytes: 18_400_000_000, kind: "Cache", hint: "Xcode › Settings › Locations"),
        StorageItem(name: "npm cache", path: home + "/.npm", bytes: 4_100_000_000, kind: "Cache", hint: "npm cache clean --force"),
        StorageItem(name: "Homebrew cache", path: home + "/Library/Caches/Homebrew", bytes: 2_300_000_000, kind: "Cache", hint: "brew cleanup -s"),
        StorageItem(name: "Docker Desktop", path: home + "/Library/Containers/com.docker.docker", bytes: 21_000_000_000, kind: "Cache", hint: "docker system prune"),
        StorageItem(name: "Gradle caches", path: home + "/.gradle/caches", bytes: 5_400_000_000, kind: "Cache", hint: "rm -rf ~/.gradle/caches"),
        StorageItem(name: "Cargo registry", path: home + "/.cargo/registry", bytes: 3_200_000_000, kind: "Cache", hint: "cargo cache --autoclean"),
        StorageItem(name: "pip cache", path: home + "/Library/Caches/pip", bytes: 1_600_000_000, kind: "Cache", hint: "pip cache purge"),
        StorageItem(name: "CocoaPods cache", path: home + "/Library/Caches/CocoaPods", bytes: 1_100_000_000, kind: "Cache", hint: "pod cache clean --all"),
        StorageItem(name: "edge › target", path: edge + "/target", bytes: 2_700_000_000, kind: "Project", hint: ""),
        StorageItem(name: "ml-api › .venv", path: ml + "/.venv", bytes: 1_900_000_000, kind: "Project", hint: ""),
        StorageItem(name: "mobile › node_modules", path: mobile + "/node_modules", bytes: 890_000_000, kind: "Project", hint: ""),
        StorageItem(name: "shop-web › node_modules", path: shop + "/node_modules", bytes: 1_200_000_000, kind: "Project", hint: ""),
        StorageItem(name: "shop-api › vendor", path: api + "/vendor", bytes: 310_000_000, kind: "Project", hint: ""),
        StorageItem(name: "blog › node_modules", path: blog + "/node_modules", bytes: 640_000_000, kind: "Project", hint: ""),
    ]
    static var mails: [CaughtMail] {
        let now = Date()
        func mail(_ i: Int, _ to: String, _ subject: String, _ from: String, _ body: String, ago: Double) -> CaughtMail {
            MailParser.parse("From: \(from)\r\nTo: \(to)\r\nSubject: \(subject)\r\nX-Devtop-Project: \(shop)\r\nContent-Type: text/html; charset=utf-8\r\n\r\n\(body)", id: "demo-\(i)", received: now.addingTimeInterval(-ago))
        }
        let style = "<div style='font-family:-apple-system,Helvetica;max-width:520px;margin:24px auto;color:#1d1d1f'>"
        return [
            mail(1, "ana@example.com", "Your order #1042 is confirmed", "Shop <orders@example.com>",
                 style + "<h2 style='color:#2f6fe4'>Thanks, Ana!</h2><p>We've received your order <b>#1042</b> and will let you know when it ships.</p><table style='width:100%;border-collapse:collapse'><tr><td style='padding:8px 0;border-bottom:1px solid #eee'>Linen shirt × 2</td><td style='text-align:right'>$84.00</td></tr><tr><td style='padding:8px 0;border-bottom:1px solid #eee'>Shipping</td><td style='text-align:right'>$6.00</td></tr><tr><td style='padding:8px 0'><b>Total</b></td><td style='text-align:right'><b>$90.00</b></td></tr></table><p><a style='background:#2f6fe4;color:white;padding:10px 16px;border-radius:6px;text-decoration:none' href='#'>View your order</a></p></div>", ago: 40),
            mail(2, "sam@example.com", "Reset your password", "Shop <no-reply@example.com>",
                 style + "<p>Someone asked to reset the password for your account.</p><p><a href='#'>Choose a new password</a></p><p style='color:#888'>This link expires in 60 minutes.</p></div>", ago: 600),
            mail(3, "team@example.com", "Weekly sales report", "Reports <reports@example.com>",
                 style + "<h3>Week 49</h3><p>Orders: 312 · Revenue: $18,420 · Refunds: 4</p></div>", ago: 7200),
            mail(4, "lee@example.com", "Welcome to the shop", "Shop <hello@example.com>",
                 style + "<h2>Welcome, Lee</h2><p>Your account is ready.</p></div>", ago: 86000),
        ]
    }
    static let cleanup = [
        CleanupItem(title: "old-landing › node_modules", detail: "Project untouched for 214 days. It can be rebuilt from the lock file.", bytes: 880_000_000, action: .trash(dev + "/old-landing/node_modules")),
        CleanupItem(title: "Device support 17.2", detail: "Debug symbols for an older iOS version. Xcode downloads them again if a device needs them.", bytes: 3_900_000_000, action: .trash("")),
        CleanupItem(title: "3 unavailable simulators", detail: "Simulators for iOS 16 and 17, whose runtimes are no longer installed.", bytes: 8_600_000_000, action: .trash("")),
        CleanupItem(title: "Container old-cache", detail: "redis:7 · Exited (0) 4 days ago", bytes: nil, action: .container("c4")),
    ]
    static func portMove(_ old: UInt16, _ new: UInt16) -> [PortMove.Change] {
        [PortMove.Change(file: ".env", line: 4, before: "SERVER_PORT=\(old)", after: "SERVER_PORT=\(new)"),
         PortMove.Change(file: ".env", line: 5, before: "APP_URL=http://localhost:\(old)", after: "APP_URL=http://localhost:\(new)"),
         PortMove.Change(file: "package.json", line: 6, before: "    \"dev\": \"next dev -p \(old)\",", after: "    \"dev\": \"next dev -p \(new)\",")]
    }
    static var stacks: [Stack] {
        guard scene != nil else { return savedStacks }
        return (savedStacks + suggestions).filter { sceneProjects.contains($0.root) }.map { s in
            var s = s; s.parts.removeAll { $0.port == nil }
            if s.root == blog { s.parts[0].command = "npx astro dev --port 4001" }
            return s
        }
    }
    private static let savedStacks = [
        Stack(root: shop, parts: [StackPart(name: "web", command: "npx next dev -p 4000", port: 4000), StackPart(name: "search", command: "docker compose up meilisearch")]),
        Stack(root: api, parts: [StackPart(name: "app", command: "php artisan serve --port=8100", port: 8100), StackPart(name: "queue", command: "php artisan queue:work"), StackPart(name: "vite", command: "npm run dev -- --port 4101 --strictPort", port: 4101)]),
        Stack(root: billing, parts: [StackPart(name: "api", command: "go run ./cmd/billing serve --addr :8101", port: 8101)]),
        Stack(root: ml, parts: [StackPart(name: "api", command: "uvicorn app.main:app --reload --port 8103", port: 8103), StackPart(name: "worker", command: "celery -A app.worker worker"), StackPart(name: "vectors", command: "docker compose up qdrant")]),
        // Saved but not running, so Projects shows a stack ready to start.
        Stack(root: admin, parts: [StackPart(name: "web", command: "bin/rails server -p 4003", port: 4003), StackPart(name: "jobs", command: "bundle exec sidekiq"), StackPart(name: "mail", command: "docker compose up mailcatcher")]),
    ]
    static let suggestions = [
        Stack(root: blog, parts: [StackPart(name: "web", command: "npm run dev -- --port 4001", port: 4001)]),
        Stack(root: mobile, parts: [StackPart(name: "metro", command: "npx expo start --port 4002", port: 4002)]),
        Stack(root: edge, parts: [StackPart(name: "service", command: "cargo run --bin edge -- --port 8104", port: 8104)]),
        Stack(root: dev + "/docs", parts: [StackPart(name: "site", command: "npm run dev -- --port 4004 --strictPort", port: 4004)]),
        Stack(root: dev + "/design-system", parts: [StackPart(name: "storybook", command: "npm run storybook -- -p 6006", port: 6006)]),
    ]
    static let registry = """
    # Local dev ports — `~/dev`

    Next free: Web **4005** · API **8105**.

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
    | 4002 | mobile | Expo (Metro) |
    | 4003 | admin | Rails |
    | 4004 | docs | Site |
    | 8103 | ml-api | FastAPI |
    | 8104 | edge | Rust service |
    | 6333 | ml-api | Qdrant (docker) |
    | 7700 | shop-web | Meilisearch (docker) |
    | 9000 | shop-web | MinIO (docker) |
    """

    // MARK: Saved data

    private static func seedHistory() {
        guard let h = History(path: folder + "/history.sqlite") else { return }
        let projects: [(String, Double, Double)] = [(shop, 9, 1.4e9), (api, 2, 3.2e8), (blog, 1.5, 2.3e8), (billing, 0.4, 4e7),
                                                    (mobile, 2.5, 4.3e8), (admin, 0.9, 3.3e8), (ml, 1.6, 4.1e8), (edge, 0.5, 2.6e7)]
        for m in stride(from: 24 * 60, to: 0, by: -1) {
            let t = now.addingTimeInterval(-Double(m) * 60)
            // A working day: quiet overnight, rising from 8:00, busiest early afternoon, easing off into the evening.
            let c = Calendar.current.dateComponents([.hour, .minute], from: t), hod = Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
            let busy = 0.3 + 0.7 * max(0, sin(Double.pi * (hod - 8) / 13))
            var v: [String: (Double, Double)] = [:]
            for (root, cpu, mem) in projects { v[root] = (cpu * busy * (0.7 + 0.6 * wave(m, root.count)), mem * (0.85 + 0.15 * wave(m / 7, root.count))) }
            v[History.system] = (18 * busy + 10 * wave(m, 3), 2.1e10 + 1.5e9 * wave(m / 9, 5))
            h.add(v, at: t)
        }
        h.flush()
        let builds: [(String, String, [Double])] = [(shop, "npm run build", [48, 51, 47, 55, 72, 69]), (api, "composer install", [21, 19, 22]),
                                                    (shop, "npm run test", [31, 29, 33, 30]), (billing, "go test", [6, 6.5, 5.8]),
                                                    (ml, "pytest", [14, 15, 13, 22]), (edge, "cargo build --release", [96, 91, 88, 140]),
                                                    (admin, "bin/rails test", [27, 26, 29]), (mobile, "npx expo export", [41, 39, 44])]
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
        // Minutes ago, working or not: bursts of work with pauses between, the way a coding session goes.
        func spans(_ from: Double, _ to: Double, step: Double = 12, busy: Int = 20, of cycle: Int = 36) -> [[String: Any]] {
            stride(from: from, to: to, by: -step).map { m in ["from": ref(m), "to": ref(max(to, m - step)), "working": Int(m) % cycle < busy] }
        }
        func day(_ d: Double, _ h: Double) -> Double { d * 1440 + h * 60 } // d days ago, h hours before that
        let records: [[String: Any]] = [
            // The two sessions still running (their processes are in the sample machine): Codex has been at it in shop-web
            // all along, in short steps right up to now; Gemini CLI worked on the blog early on and has sat idle since.
            ["pid": 4001, "start": Double(start(44)), "tool": "Codex", "project": "shop-web", "folder": shop,
             "spans": spans(44, 0.2, step: 1.5, busy: 3, of: 5), "ports": [],
             "children": [["pid": 4002, "start": Double(start(30)), "label": "vitest", "ports": []], ["pid": 4003, "start": Double(start(2)), "label": "zsh", "ports": []]]],
            ["pid": 4101, "start": Double(start(95)), "tool": "Gemini CLI", "project": "blog", "folder": blog,
             "spans": spans(95, 70, step: 5, busy: 15, of: 20) + [["from": ref(70), "to": ref(0.2), "working": false]], "ports": [], "children": []],
            ["pid": 4301, "start": Double(start(12)), "tool": "Aider", "project": "ml-api", "folder": ml,
             "spans": spans(12, 0.2, step: 1, busy: 2, of: 4), "ports": [], "children": [["pid": 4302, "start": Double(start(6)), "label": "pytest", "ports": []]]],
            // Earlier this week, so the longer ranges have something to show.
            ["pid": 3801, "start": Double(start(day(1, 3))), "tool": "Codex", "project": "shop-api", "folder": api, "ended": ref(day(1, 1)),
             "spans": spans(day(1, 3), day(1, 1)), "ports": [8100], "children": [["pid": 3802, "start": Double(start(day(1, 2.8))), "label": "php artisan test", "ports": []]]],
            ["pid": 3601, "start": Double(start(day(2, 5))), "tool": "Aider", "project": "blog", "folder": blog, "ended": ref(day(2, 4)),
             "spans": spans(day(2, 5), day(2, 4)), "ports": [], "children": []],
            ["pid": 3401, "start": Double(start(day(3, 6))), "tool": "Gemini CLI", "project": "shop-web", "folder": shop, "ended": ref(day(3, 3.5)),
             "spans": spans(day(3, 6), day(3, 3.5)), "ports": [4000], "children": [["pid": 3402, "start": Double(start(day(3, 5.5))), "label": "next dev", "ports": [4000]]]],
            ["pid": 3201, "start": Double(start(day(5, 2))), "tool": "Codex", "project": "billing", "folder": billing, "ended": ref(day(5, 0.5)),
             "spans": spans(day(5, 2), day(5, 0.5)), "ports": [], "children": [["pid": 3202, "start": Double(start(day(5, 1.8))), "label": "go test", "ports": []]]],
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
    /// What each sample project's processes have open, in that project's own language.
    static let files: [String: [String]] = [
        shop: ["package.json", ".next/trace"], api: ["composer.json", "storage/logs/laravel.log"], blog: ["package.json", "astro.config.mjs"],
        billing: ["go.mod", "cmd/billing/main.go"], mobile: ["package.json", "app.json"], admin: ["Gemfile", "log/development.log"],
        ml: ["pyproject.toml", "app/main.py"], edge: ["Cargo.toml", "target/debug/edge"],
    ]
    /// Local names for the sample servers: Devtop's own (the same as the Domains screen's samples), a Docker label route on
    /// Caddy and a Herd proxy.
    static let domains: [LocalDomain] = [
        LocalDomain(name: "shop.test", via: .devtop, port: 4000, proxyPort: 443, secure: true, ours: true),
        LocalDomain(name: "mail.local", via: .caddy, port: 8025, proxyPort: 80, container: "mailpit"),
        LocalDomain(name: "blog.test", via: .herd, port: 4001, proxyPort: 443, secure: true),
        LocalDomain(name: "api.test", via: .devtop, port: 8100, proxyPort: 443, secure: true, ours: true),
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
            /// Brings the demo window to the front and makes it key, so recordings never show it inactive.
            func front() {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.windows.filter { $0.isVisible && $0.frame.width > 600 }.max { $0.frame.width < $1.frame.width }?.makeKeyAndOrderFront(nil)
            }
            print("TOUR-START"); fflush(stdout)
            // Recordings show an active window throughout: if anything else takes focus, Devtop comes back to the front.
            // (Activation only: the key window, such as the command panel, stays as the tour left it.)
            Task { @MainActor in while true { if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }; try? await Task.sleep(for: .milliseconds(300)) } }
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
                model.section = .overview; await wait(2.5)
                model.diagnoseSheet = true; await wait(7.5)
                model.diagnoseSheet = false; await wait(0.8)
                return done()
            case "agents": // sessions, then a server an agent left running
                model.section = .agents; await wait(3.5)
                if let k = key(4201) { model.inspect(k) }
                await wait(3.5)
                return done()
            case "launch": // the 1.0 story for the launch video (~40 s): projects, one project's page, domains, mail, agents, a crash card, ⌘K
                model.show(.projects); await wait(3.5)
                model.openProject(Demo.shop, tab: .overview); await wait(4.5)
                for t in [ProjectTab.health, .git, .mail] { model.openProject(Demo.shop, tab: t); await wait(3.2) }
                model.show(.domains); await wait(3.5)
                model.show(.mail); await wait(3.5)
                model.show(.agents); await wait(3.0)
                if let k = key(4201) { model.inspect(k) }
                await wait(3.5)
                model.inspector = false; model.section = .overview; await wait(1.5)
                Demo.toasts(); await wait(4.5)
                model.paletteSeed = "4000"; model.palette = true; await wait(3.5)
                model.palette = false; await wait(1.5)
                return done()
            case "homebrew": // brew services with their state, memory and ports
                model.section = .databases; await wait(5.5)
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
            case "show": // just opens the window on demo data (scripts/demo.sh)
                model.section = .overview
                return done()
            case "resize": // open small, then grow the window, one still into DEVTOP_SHOTS (checks backgrounds follow a resize)
                let dir = ProcessInfo.processInfo.environment["DEVTOP_SHOTS"] ?? NSTemporaryDirectory()
                model.section = .overview
                if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }), let v = w.screen?.visibleFrame {
                    w.setFrame(NSRect(x: v.minX + 40, y: v.maxY - 820, width: 1240, height: 780), display: true); await wait(2)
                    w.setFrame(NSRect(x: v.minX, y: v.minY, width: v.width, height: v.height), display: true); await wait(3)
                }
                await TourShot.save("resized", dir)
                return done()
            case "fullscreen": // the window in full screen, one still into DEVTOP_SHOTS
                let dir = ProcessInfo.processInfo.environment["DEVTOP_SHOTS"] ?? NSTemporaryDirectory()
                model.section = .overview
                NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.toggleFullScreen(nil)
                await wait(8); await TourShot.save("fullscreen", dir)
                NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.toggleFullScreen(nil)
                await wait(3)
                return done()
            case "surfaces": // every sheet, panel and window, one still each into DEVTOP_SHOTS
                let dir = ProcessInfo.processInfo.environment["DEVTOP_SHOTS"] ?? NSTemporaryDirectory()
                func post(_ s: String) { NotificationCenter.default.post(name: Tour.open, object: s) }
                func snap(_ name: String, _ settle: Double = 1.6) async { await wait(settle); await TourShot.save(name, dir) }
                model.section = .overview; await snap("overview", 2.5)
                let web = Demo.procs.first { $0.pid == 2002 }.flatMap { key($0.pid) }
                model.show(.ports); await snap("servers")
                if let web { model.inspect(web) }; await snap("processes-inspector")
                model.inspector = false; model.show(.projects); await snap("projects")
                model.show(.history); await snap("history")
                model.show(.tree); await snap("process-tree")
                model.section = .overview; model.paletteSeed = "4000"; model.palette = true; await snap("palette")
                model.palette = false
                model.domainTarget = model.digests.digest.servers.first { $0.port == 4000 }; await snap("sheet-domains")
                model.domainTarget = nil; await wait(0.8)
                model.diagnoseSheet = true; await snap("sheet-diagnose", 12)
                model.diagnoseSheet = false; await wait(0.8)
                if let p = model.live.snapshot?.procs.first(where: { $0.pid == 2002 }) { model.showLogs("shop-web :4000", proc: p, root: p.projectRoot) }; await snap("sheet-logs")
                model.logs = nil; await wait(0.8)
                model.section = .projects; await wait(2.5); post("stack"); await snap("sheet-stack-editor")
                post("close"); await wait(0.8)
                model.section = .ports; await wait(2.5); post("dockerLogs"); await snap("sheet-docker-logs")
                post("close"); await wait(0.8)
                model.section = .overview; post("welcome"); await snap("sheet-welcome")
                post("close"); await wait(0.8)
                Delegate.current?.status.toggle(); await snap("menu-bar-panel", 2.5)
                Delegate.current?.status.toggle(); await wait(0.8)
                Delegate.current?.hotKey.toggle(); await snap("quick-panel")
                Delegate.current?.hotKey.toggle(); await wait(0.8)
                AboutView.show(); await snap("window-about")
                GlassWindow.close("about"); await wait(0.6)
                // The update window's steps, with demo text (Sparkle itself never runs in demo mode).
                let flow = Updates.shared.flow
                flow.notes = "Projects and Stacks are one tab, with real numbers for each project.\nServers: Ports, Services, Sites and Docker in one place.\nCalm, consistent motion."
                flow.step = .found(version: "1.1.0", critical: false, downloaded: false); flow.show(); await snap("window-update-found")
                flow.step = .downloading(0.42); await snap("window-update-downloading", 1.0)
                flow.notes = nil; flow.step = .upToDate; await snap("window-update-uptodate", 1.0)
                flow.close(); await wait(0.6)
                NSApp.activate(ignoringOtherApps: true) // the quick panel no longer activates Devtop; Settings opens in front
                post("settings"); await wait(1.5)
                for t in ["general", "modules", "integrations", "data"] { post("settings-" + t); await snap("settings-" + t, 1.2) }
                NSApp.windows.first { $0.identifier?.rawValue.contains("Settings") == true || $0.title.contains("Settings") || $0.title == "General" }?.close()
                return done()
            case "stills": // one still per sidebar screen into DEVTOP_SHOTS, named after it (the README and website images)
                let dir = ProcessInfo.processInfo.environment["DEVTOP_SHOTS"] ?? NSTemporaryDirectory()
                model.inspector = false
                // DEVTOP_STILLS=processes,agents captures only those screens.
                let only = ProcessInfo.processInfo.environment["DEVTOP_STILLS"].map { Set($0.lowercased().split(separator: ",").map(String.init)) }
                await wait(3.0) // the recorder finds the window first
                for sec in Section.sidebar where only?.contains(sec.rawValue.lowercased()) ?? true {
                    model.section = sec
                    if sec == .processes, let k = key(2002) { model.inspector = true; model.select(k) } // the list with one process inspected
                    await wait(sec == .storage ? 6.0 : 3.0)
                    // STILL lets a recorder with screen-capture permission take the picture when this build has none.
                    front() // every still shows an active window
                    print("STILL \(sec.rawValue.lowercased())"); fflush(stdout); await wait(2.5)
                    await TourShot.save(sec.rawValue.lowercased(), dir)
                    if sec == .domains { // and its other views
                        for t in ["HTTPS", "Setup", "Activity"] {
                            UserDefaults.standard.set(t, forKey: "domainsTab"); await wait(2.0)
                            front(); print("STILL domains-\(t.lowercased())"); fflush(stdout); await wait(2.5)
                        }
                        UserDefaults.standard.set("Domains", forKey: "domainsTab")
                    }
                    if sec == .processes { // and with the inspector closed: the toolbar keeps a full search field
                        model.inspector = false; await wait(2.0)
                        front(); print("STILL processes-closed"); fflush(stdout); await wait(2.5)
                    }
                }
                return done()
            case "history": // switching the time range
                model.section = .history; await wait(2.0)
                for r in ["7d", "1h", "30d", "24h"] { NotificationCenter.default.post(name: Tour.historyRange, object: r); await wait(1.6) }
                return done()
            default: break
            }
            model.section = .overview; await wait(4.0)
            for (s, t) in [(Section.projects, 3.0), (.agents, 3.0), (.ports, 2.8), (.history, 2.8)] { model.section = s; await wait(t) }
            model.section = .overview; await wait(2.5)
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
        // At least what the apps on the Network screen move between them, so the totals and the rows agree.
        s.down = 560_000 + 380_000 * Demo.wave(tick * 5, 1); s.up = 160_000 + 60_000 * Demo.wave(tick * 4, 2)
        s.received = UInt64(310_000_000 + tick * 400_000); s.sent = UInt64(42_000_000 + tick * 50_000)
        s.diskTotal = 994_000_000_000; s.diskFree = 412_000_000_000
        return s
    }
    func detail(_ key: ProcKey) -> Detail? {
        guard let p = Demo.procs.first(where: { $0.pid == key.pid }) else { return nil }
        let ring = cpuRing[p.pid] ?? []
        return Detail(key: key, threads: Int(p.pid % 23) + 4, files: p.root.map { Demo.files[$0] ?? ["package.json"] }?.enumerated().map { "\($0.offset + 3)  \(p.cwd)/\($0.element)" } ?? [],
                      sockets: p.ports.map { "5  TCP \(p.address):\($0) listening" } + (p.root != nil ? ["6  TCP 127.0.0.1:52811 → 127.0.0.1:5432"] : []),
                      cpuHistory: ring, memoryHistory: ring.map { _ in Float(p.mem) })
    }
}

/// Saves what the demo process shows on screen, every window it has open (sheets, popovers and panels included),
/// cropped to them. Other apps never appear: only this process's windows are composited.
@MainActor enum TourShot {
    static func save(_ name: String, _ dir: String) async {
        guard let c = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return }
        // The status item's button is a strip at the top of the screen, too small to pass the size check; its panel,
        // at the same window level, is kept.
        let pid = getpid()
        let own: [SCWindow] = c.windows.filter { $0.owningApplication?.processID == pid }
        let mine: [SCWindow] = own.filter { w in w.frame.width > 40 && w.frame.height > 40 }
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
