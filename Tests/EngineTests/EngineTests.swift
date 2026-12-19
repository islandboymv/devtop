import XCTest
@testable import Engine

final class EngineTests: XCTestCase {
    func p(_ pid: Int32, _ ppid: Int32, port: UInt16? = nil, cpu: Double? = nil, project: String? = nil) -> Proc {
        Proc(key: .init(pid: pid, start: 1), ppid: ppid, uid: 501, name: "node", label: "Vite dev", command: "node vite",
             projectRoot: project, cpu: cpu, memory: 200 << 20, listeners: port.map { [Listener(port: $0, address: "*")] } ?? [])
    }

    func testLabels() {
        func l(_ a: String...) -> String { RuntimeLabel.label(name: a[0], args: a) }
        XCTAssertEqual(l("node", "/x/node_modules/.bin/next", "dev", "-p", "4012"), "Next dev")
        XCTAssertEqual(l("node", "/x/vite/bin/vite.js"), "Vite")
        XCTAssertEqual(l("php", "artisan", "queue:work"), "artisan queue:work")
        XCTAssertEqual(l("php8.4", "artisan", "serve", "--port=8000"), "artisan serve")
        XCTAssertEqual(l("php", "-S", "localhost:4015", "router.php"), "PHP server localhost:4015")
        // `php artisan serve` hands the port to PHP's built-in server, here Herd's versioned php84.
        XCTAssertEqual(l("php84", "-S", "127.0.0.1:8010", "/w/api/vendor/laravel/framework/src/Illuminate/Foundation/Console/../resources/server.php"), "artisan serve")
        XCTAssertEqual(l("python3.12", "-m", "uvicorn", "app:main"), "Uvicorn app:main")
        XCTAssertEqual(l("node", "server.js"), "node server.js")
        XCTAssertEqual(l("bun", "run", "dev"), "bun run dev")
        XCTAssertEqual(l("Safari"), "Safari")
        XCTAssertEqual(RuntimeLabel.label(name: "2.1.332", args: ["claude"]), "claude")
        XCTAssertEqual(l("nodemon-helper", "dev"), "nodemon-helper")
    }

    /// Python tools read as themselves, not as "python3.12" (issue #6).
    func testPythonToolsHaveFriendlyNames() {
        func l(_ a: String...) -> String { RuntimeLabel.label(name: a[0], args: a) }
        XCTAssertEqual(l("python3.12", "/w/api/.venv/bin/uvicorn", "app.main:app", "--reload"), "Uvicorn app.main:app")
        XCTAssertEqual(l("python3.12", "-m", "uvicorn", "app:main"), "Uvicorn app:main")
        XCTAssertEqual(l("python3.11", "/w/api/.venv/bin/gunicorn", "app:app", "-w", "4"), "Gunicorn app:app")
        XCTAssertEqual(l("python3.12", "/w/api/.venv/bin/celery", "-A", "shop", "worker", "-l", "info"), "Celery worker")
        XCTAssertEqual(l("python3.12", "-m", "celery", "-A", "shop", "beat"), "Celery beat")
        XCTAssertEqual(l("python3.12", "/w/dash/.venv/bin/streamlit", "run", "app.py"), "Streamlit run")
        XCTAssertEqual(l("python3.12", "/w/site/.venv/bin/flask", "run"), "Flask run")
        XCTAssertEqual(l("python3", "-m", "flask", "run", "--port", "5050"), "Flask run")
        XCTAssertEqual(l("python3.12", "manage.py", "runserver"), "Django runserver")
        XCTAssertEqual(l("python3.12", "-m", "ipykernel_launcher", "-f", "/Users/x/Library/Jupyter/runtime/kernel-1a2b.json"), "Jupyter kernel")
        XCTAssertEqual(l("python3.12", "/w/nb/.venv/bin/jupyter-lab"), "JupyterLab")
        XCTAssertEqual(l("python3.12", "/w/nb/.venv/bin/jupyter", "lab", "--no-browser"), "JupyterLab")
        XCTAssertEqual(l("python3.12", "/w/nb/.venv/bin/jupyter-notebook"), "Jupyter Notebook")
        XCTAssertEqual(l("python3.12", "/w/nb/.venv/bin/jupyter", "notebook"), "Jupyter Notebook")
        // uvicorn --reload's worker, as macOS shows it.
        XCTAssertEqual(l("Python", "/opt/homebrew/Cellar/python@3.12/3.12.16/Frameworks/Python.framework/Versions/3.12/Resources/Python.app/Contents/MacOS/Python",
                         "-c", "from multiprocessing.spawn import spawn_main; spawn_main(tracker_fd=5, pipe_handle=7)", "--multiprocessing-fork"), "Python worker")
        XCTAssertEqual(l("python3", "-c", "from multiprocessing.resource_tracker import main;main(4)"), "Python resource tracker")
        XCTAssertEqual(l("python3", "-c", "print(1)"), "Python script")
    }

    /// The details panel says which environment a Python process runs from (issue #6).
    func testPythonEnvironment() throws {
        let home = "/Users/x"
        func env(_ command: String, path: String = "/opt/homebrew/Cellar/python@3.12/3.12.4/Frameworks/Python.framework/Versions/3.12/Resources/Python.app/Contents/MacOS/Python") -> String? {
            RuntimeLabel.pythonEnvironment(path: path, command: command, home: home)
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("venv-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: dir + "/.venv/bin", withIntermediateDirectories: true)
        try "home = /opt/homebrew/bin\n".write(toFile: dir + "/.venv/pyvenv.cfg", atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        XCTAssertEqual(env("\(dir)/.venv/bin/python \(dir)/.venv/bin/uvicorn app:app"), dir + "/.venv")
        XCTAssertEqual(RuntimeLabel.pythonEnvironment(path: "", command: "\(dir)/.venv/bin/python -m flask run", home: dir), "~/.venv")
        XCTAssertEqual(env("/Users/x/miniforge3/envs/ml/bin/python -m ipykernel_launcher"), "conda: ml")
        XCTAssertEqual(env("/Users/x/miniconda3/bin/python app.py"), "conda: base")
        XCTAssertEqual(env("/Users/x/.pyenv/versions/3.12.4/bin/python3.12 manage.py runserver"), "pyenv 3.12.4")
        XCTAssertEqual(env("/Users/x/.pyenv/versions/3.12.4/envs/shop/bin/python3.12 manage.py runserver"), "pyenv: shop")
        XCTAssertEqual(env("/Users/x/Library/Caches/pypoetry/virtualenvs/api-x1y2-py3.12/bin/python -m uvicorn main:app"), "Poetry: api-x1y2-py3.12")
        XCTAssertEqual(env("/Users/x/.local/pipx/venvs/jupyterlab/bin/python /Users/x/.local/bin/jupyter-lab"), "pipx: jupyterlab")
        XCTAssertEqual(env("/Users/x/.local/share/uv/tools/ruff/bin/python -m ruff"), "uv tool: ruff")
        XCTAssertNil(env("/usr/bin/python3 script.py"), "the system's own Python has no environment to name")
        // A venv's python restarted as Homebrew's Python.app: the venv in its folder, made for that version.
        let app = "/opt/homebrew/Cellar/python@3.12/3.12.16/Frameworks/Python.framework/Versions/3.12/Resources/Python.app/Contents/MacOS/Python"
        try "version = 3.12.13\n".write(toFile: dir + "/.venv/pyvenv.cfg", atomically: true, encoding: .utf8)
        XCTAssertEqual(RuntimeLabel.pythonEnvironment(path: app, command: app + " -m uvicorn main:app", cwd: dir, home: home), dir + "/.venv")
        try "version = 3.11.9\n".write(toFile: dir + "/.venv/pyvenv.cfg", atomically: true, encoding: .utf8)
        XCTAssertNil(RuntimeLabel.pythonEnvironment(path: app, command: app + " -m uvicorn main:app", cwd: dir, home: home), "a venv for another Python isn't this one's")
        XCTAssertNil(RuntimeLabel.pythonEnvironment(path: "/usr/local/bin/node", command: "node /Users/x/miniconda3/bin/server.js", home: home), "not Python")
    }

    func testInsights() {
        func s(_ pid: Int32, _ ppid: Int32, _ port: UInt16, addr: String = "127.0.0.1", cpu: Double? = nil) -> Proc {
            Proc(key: .init(pid: pid, start: UInt64(pid)), ppid: ppid, uid: 501, name: "node", label: "Vite dev", cwd: "/w/app", projectRoot: "/w/app",
                 memory: 400 << 20, listeners: [Listener(port: port, address: addr)], cpuAverage: cpu)
        }
        XCTAssertEqual(Insights.find([s(10, 5, 3000)]), [])
        XCTAssertEqual(Insights.find([s(10, 1, 3000)]).map(\.kind), [.orphan])
        XCTAssertEqual(Insights.find([s(10, 5, 3000), s(11, 10, 3001)]).map(\.kind), [], "a worker is not a duplicate")
        XCTAssertEqual(Insights.find([s(10, 5, 3000), s(11, 6, 3001)]).map(\.kind), [.duplicate])
        XCTAssertEqual(Insights.find([s(10, 5, 3000, addr: "*", cpu: 95)]).map(\.kind), [.cpu, .exposed])
        XCTAssertEqual(RuntimeLabel.label(name: "stable", args: ["x"], path: "/Applications/Warp.app/Contents/MacOS/stable"), "Warp")
    }

    /// A project with three open servers is one note, which stays dismissed when they restart.
    func testAnOpenProjectIsOneNote() {
        func s(_ pid: Int32, _ folder: String, _ port: UInt16, addr: String = "*", root: String = "/w/bakery") -> Proc {
            Proc(key: .init(pid: pid, start: UInt64(pid)), ppid: 5, uid: 501, name: "node", label: "Next.js dev", cwd: root + folder, projectRoot: root,
                 memory: 1 << 20, listeners: [Listener(port: port, address: addr)])
        }
        let n = Insights.find([s(12, "/admin", 4991), s(11, "/web", 4990), s(13, "", 4992), s(14, "/api", 8990, addr: "127.0.0.1"), s(15, "", 4995, root: "/w/kiln")]).filter { $0.kind == .exposed }
        XCTAssertEqual(n.map(\.title), ["bakery is open to the network on ports 4990, 4991 and 4992", "kiln is open to the network on port 4995"])
        XCTAssertTrue(n[0].text.contains("Next.js dev in web on 4990, Next.js dev in admin on 4991 and Next.js dev on 4992"), n[0].text)
        XCTAssertFalse(n[0].text.contains("8990"))
        let later = Insights.find([s(21, "/web", 4990), s(22, "/admin", 4991), s(23, "", 4992)]).filter { $0.kind == .exposed }
        XCTAssertEqual(later.map(\.id), [n[0].id])
        XCTAssertNotEqual(Insights.find([s(21, "/web", 4990)]).first { $0.kind == .exposed }?.id, n[0].id, "other ports are worth saying again")
    }

    func testPortRegistry() {
        let md = """
        # Local dev port registry — `~/dev`
        ## Ranges
        | Range | Use |
        |---|---|
        | 3000–3099 | x |
        ## Shared
        | Port | Service |
        |---|---|
        | 3306 | MySQL |
        | 5000, 7000 | **AirPlay** |
        | 5173+ | Vite |
        ## ID core — FROZEN (`my-id`)
        | Port | Service |
        |---|---|
        | 3001 | Auth server |
        ## Apps
        | Project | Frontend | Backend | Id |
        |---|---|---|---|
        | Storefront (`shop-web`) | 3000 | 8000 | `9999` |
        """
        let r = PortRegistry(markdown: md, home: "/Users/me")
        XCTAssertEqual(r.scope, "/Users/me/dev")
        XCTAssertEqual(Set(r.entries.keys), [3306, 5000, 7000, 3001, 3000, 8000])
        func st(_ port: UInt16, _ dir: String?) -> PortRegistry.Status { r.status(p(9, 1, port: port, project: dir.map { "/Users/me/dev/" + $0 }), port: port) }
        XCTAssertEqual(st(3000, "shop-web"), .fine)
        XCTAssertEqual(st(8000, "shop-web/backend"), .fine)
        XCTAssertEqual(st(3001, "my-id"), .fine)
        XCTAssertEqual(st(3000, "other"), .conflict("shop-web"))
        XCTAssertEqual(st(3306, "other"), .conflict("MySQL"))
        XCTAssertEqual(st(4321, "other"), .unregistered)
        XCTAssertEqual(st(5180, "other"), .fine)
        XCTAssertEqual(st(55000, "other"), .fine)
        XCTAssertEqual(st(3306, nil), .fine)
        XCTAssertEqual(Insights.find([p(9, 1, port: 3000, project: "/Users/me/dev/other")], registry: r).first?.kind, .conflict)
    }

    func testSystemStats() {
        let s = Sampler(); _ = s.sample(); usleep(300_000)
        let x = s.sample().system
        XCTAssertEqual(x.cores.count, ProcessInfo.processInfo.processorCount)
        XCTAssertTrue(x.cores.allSatisfy { (0...100).contains($0) })
        XCTAssertEqual(x.cpu, x.user + x.kernel, accuracy: 0.001)
        XCTAssertEqual(x.memoryUsed, x.app + x.wired + x.compressed)
        XCTAssertGreaterThan(x.memoryUsed, 1 << 30)
        XCTAssertLessThanOrEqual(x.memoryUsed, x.memoryTotal)
        XCTAssertGreaterThan(x.diskTotal, x.diskFree)
        XCTAssertGreaterThanOrEqual(x.down, 0)
    }

    func testQuery() {
        let a = p(10, 1, port: 3000, cpu: 25, project: "/Users/me/dev/payroll")
        for q in ["port:3000", "project:payroll", "cpu>20", "mem>100 cpu<30", "vite 3000", "pid:10", "", "port:", "cpu>"] {
            XCTAssertTrue(Query(q).matches(a), q)
        }
        for q in ["port:30", "project:x", "cpu>26", "mem<100", "vite nope"] { XCTAssertFalse(Query(q).matches(a), q) }
        XCTAssertFalse(Query("cpu<5").matches(p(1, 0)), "unknown CPU must not match")
    }

    func testSubtreeDeepestFirstAndCycleSafe() {
        XCTAssertEqual(ProcTree.subtree(of: .init(pid: 2, start: 1), in: [p(1, 0), p(2, 1), p(3, 2), p(4, 3), p(5, 1)]).map(\.pid), [4, 3, 2])
        XCTAssertEqual(ProcTree.subtree(of: .init(pid: 2, start: 1), in: [p(2, 3), p(3, 2)]).map(\.pid), [3, 2])
    }

    func testArgvParserStopsBeforeEnvironment() {
        var d = withUnsafeBytes(of: Int32(2)) { Array($0) }
        d += Array("/bin/x\0\0\0x\0-v\0SECRET=1\0".utf8)
        XCTAssertEqual(d.withUnsafeBytes { Kernel.parseArguments($0) }, ["x", "-v"])
    }

    func testStopSafety() throws {
        XCTAssertEqual(Stop.signal(.init(pid: 1, start: 0), force: true), .refused)
        XCTAssertEqual(Stop.signal(.init(pid: getpid(), start: 0), force: true), .refused)
        let c = Process(); c.executableURL = URL(fileURLWithPath: "/bin/sleep"); c.arguments = ["60"]
        try c.run(); defer { if c.isRunning { c.terminate() } }
        let key = try XCTUnwrap(Kernel.identity(c.processIdentifier))
        XCTAssertEqual(Stop.signal(.init(pid: key.pid, start: key.start + 1), force: true), .gone)
        XCTAssertTrue(Stop.alive(key))
        XCTAssertEqual(Stop.signal(key, force: false), .sent)
        c.waitUntilExit()
        XCTAssertFalse(Stop.alive(key))
    }

    func testLiveCPUAndPort() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0); defer { close(fd) }
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            XCTAssertEqual(Darwin.bind(fd, $0, len), 0); listen(fd, 1); getsockname(fd, $0, &len) } }
        let s = Sampler(); _ = s.sample()
        let end = Date().addingTimeInterval(0.6); while Date() < end {}
        let me = try XCTUnwrap(s.sample().procs.first { $0.pid == getpid() })
        XCTAssertTrue(me.listeners.contains(Listener(port: UInt16(bigEndian: a.sin_port), address: "127.0.0.1")))
        // A busy loop shows as heavy use; how heavy depends on what else the Mac is doing (a parallel build gave 55%).
        XCTAssertGreaterThan(try XCTUnwrap(me.cpu), 25)
        XCTAssertLessThan(try XCTUnwrap(me.cpu), 200)
        XCTAssertNotNil(me.memory)
    }
}

/// Database settings are found where apps keep them: at the project's top or a few folders in.
final class ProjectDBScanTests: XCTestCase {
    func testNestedEnvFilesCountForTheirProject() throws {
        let root = NSTemporaryDirectory() + "devtop-scan-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: root) }
        func write(_ path: String, _ text: String) throws {
            let full = root + "/" + path
            try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: full, atomically: true, encoding: .utf8)
        }
        try write("shop/.env", "DB_CONNECTION=mysql\nDB_DATABASE=shop\n")
        try write("portal/apps/api/.env", "DB_CONNECTION=pgsql\nDB_PORT=5433\nDB_DATABASE=portal\n")
        try write("site/.env.local", "DATABASE_URL=postgresql://u@localhost:5432/site\n")
        try write("site/.env", "DATABASE_URL=postgresql://u@localhost:5432/site\n") // the same setting twice counts once
        try write("deps/node_modules/x/.env", "DB_DATABASE=nope\n")
        try write("deep/a/b/c/d/.env", "DB_DATABASE=too_deep\n")
        let found = ProjectDB.scan(root).map { "\($0.project):\($0.engine):\($0.port.map(String.init) ?? "-"):\($0.database ?? "-")" }.sorted()
        XCTAssertEqual(found, ["portal:postgresql:5433:portal", "shop:mysql:3306:shop", "site:postgresql:5432:site"])
    }
}

/// Database servers from DBngin, Homebrew and by hand, each once, and the Homebrew services that aren't databases.
final class ServiceCatalogTests: XCTestCase {
    private func proc(_ pid: Int32, _ name: String, port: UInt16, path: String) -> Proc {
        Proc(key: .init(pid: pid, start: 1), ppid: 1, uid: 501, name: name, label: name, path: path, listeners: [Listener(port: port, address: "127.0.0.1")])
    }
    func testEachServerOnceWithItsSource() {
        let dbngin = [DBServer(id: "d1", name: "dev-pg", type: "PostgreSQL", version: "17", port: 5432, running: false, managed: true),
                      DBServer(id: "d2", name: "dev-mysql", type: "MySQL", version: "8", port: 3306, running: false, managed: true)]
        let brew = [BrewService(name: "postgresql@16", status: "started", running: true, pid: 10),
                    BrewService(name: "nginx", status: "started", running: true, pid: 11),
                    BrewService(name: "redis", status: "none", running: false)]
        let procs = [proc(10, "postgres", port: 5433, path: "/opt/homebrew/opt/postgresql@16/bin/postgres"),
                     proc(12, "mysqld", port: 3306, path: "/Users/x/Library/Application Support/com.tinyapp.DBngin/Binaries/mysql/bin/mysqld"),
                     proc(13, "mongod", port: 27017, path: "/usr/local/bin/mongod")]
        let r = ServiceCatalog.merge(dbngin: dbngin, brew: brew, procs: procs, brewPrefix: "/opt/homebrew")
        let d = r.databases.map { "\($0.type):\($0.port):\($0.source.rawValue):\($0.running)" }
        XCTAssertEqual(Set(d), ["PostgreSQL:5432:DBngin:false", "MySQL:3306:DBngin:true", "PostgreSQL:5433:Homebrew:true",
                                "Redis:6379:Homebrew:false", "MongoDB:27017:Started by hand:true"])
        XCTAssertEqual(r.other.map(\.name), ["nginx"])
        let brewPG = r.databases.first { $0.source == .homebrew && $0.type == "PostgreSQL" }!
        XCTAssertEqual(brewPG.version, "16"); XCTAssertEqual(brewPG.formula, "postgresql@16"); XCTAssertEqual(brewPG.binaries, "/opt/homebrew/opt/postgresql@16")
        XCTAssertTrue(r.databases.first!.running, "running servers come first")
    }
    func testAnotherPostgresOnDBnginsPortIsNotCreditedToDBngin() {
        let dbngin = [DBServer(id: "d1", name: "dev-pg", type: "PostgreSQL", version: "17", port: 5432, running: false, managed: true)]
        let r = ServiceCatalog.merge(dbngin: dbngin, brew: [], procs: [proc(20, "postgres", port: 5432, path: "/Applications/Postgres.app/Contents/Versions/16/bin/postgres")])
        XCTAssertEqual(r.databases.map { "\($0.source.rawValue):\($0.running)" }.sorted(), ["DBngin:false", "Started by hand:true"])
    }

    func testPythonWorkerTakesItsParentsName() {
        func p(_ pid: Int32, _ ppid: Int32, _ label: String) -> Proc { Proc(key: .init(pid: pid, start: 1), ppid: ppid, uid: 501, name: "python3", label: label) }
        var l = [p(10, 1, "uvicorn"), p(11, 10, "Python worker"), p(12, 10, "Python resource tracker"), p(20, 1, "Python script"), p(21, 20, "Python worker")]
        RuntimeLabel.inherit(&l)
        XCTAssertEqual(l.map(\.label), ["uvicorn", "uvicorn", "Python resource tracker", "Python script", "Python worker"])
    }
}
