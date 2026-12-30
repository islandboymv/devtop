import XCTest
@testable import Engine

/// What a project is made of beyond its web servers: Python workers and timed jobs, nested apps, test suites outside
/// the apps, where it goes live, and which simulator runs its app. Sample projects only.
final class ProjectCoverageTests: XCTestCase {
    var root = ""
    override func setUp() { root = NSTemporaryDirectory() + "coverage-\(UUID().uuidString)" }
    override func tearDown() { try? FileManager.default.removeItem(atPath: root) }
    func write(_ path: String, _ text: String, executable: Bool = false) throws {
        let p = root + "/" + path
        try FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: p, atomically: true, encoding: .utf8)
        if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: p) }
    }

    func testTimedJobsInsideAFastAPIApp() throws {
        try write("api/requirements.txt", "fastapi==0.115\nuvicorn[standard]\nAPScheduler==3.10.4\n")
        try write("api/main.py", "from fastapi import FastAPI\napp = FastAPI(title='Shop')\n")
        try write("api/app/jobs/scheduler.py", """
        from apscheduler.schedulers.background import BackgroundScheduler
        from app.core.config import settings
        def start():
            if not settings.alerts_enabled:
                return
            sched = BackgroundScheduler(daemon=True)
            interval = max(1, int(settings.alert_interval_minutes))
            sched.add_job(
                _send_alerts, trigger="interval", minutes=interval,
                id="alerts")
            sched.add_job(cleanup, "cron", hour=3, minute=0)
            sched.add_job(ping, "interval", seconds=30)
            sched.start()
        """)
        try write("api/.env", "DATABASE_URL=mysql://localhost/shop\n")
        let r = PythonJobs.read(root + "/api", folder: "api")
        XCTAssertEqual(r.scheduler, "APScheduler, inside the app"); XCTAssertTrue(r.inProcess); XCTAssertTrue(r.runners.isEmpty, "no worker of its own")
        XCTAssertEqual(r.jobs.map(\.name), ["_send_alerts", "cleanup", "ping"])
        XCTAssertEqual(r.jobs.map(\.when), ["every ALERT_INTERVAL_MINUTES minutes", "cron hour=3 minute=0", "every 30 seconds"])
        XCTAssertEqual(r.jobs.first?.file, "app/jobs/scheduler.py")
        XCTAssertEqual(r.unset, ["ALERTS_ENABLED", "ALERT_INTERVAL_MINUTES"], "the switch that keeps them off is named")
        XCTAssertEqual(PythonJobs.read(root + "/api", folder: "api", given: ["ALERTS_ENABLED", "ALERT_INTERVAL_MINUTES"]).unset, [], "a part's settings count")
        XCTAssertEqual(PythonJobs.webCommand(root + "/api", port: 8100), "python3 -m uvicorn main:app --reload --reload-exclude .venv --port 8100")
    }

    func testWorkersThatNeedAPartOfTheirOwn() throws {
        try write("requirements.txt", "flask\ncelery[redis]>=5\nrq\n")
        try write("app.py", "from flask import Flask\napp = Flask(__name__)\n")
        try write("shop/worker.py", """
        from celery import Celery
        celery_app = Celery("shop", broker="redis://localhost")
        celery_app.conf.beat_schedule = {
            "nightly": {"task": "shop.tasks.cleanup", "schedule": 3600.0},
        }
        """)
        try write("shop/queue.py", "from rq import Queue\nq = Queue()\n")
        try write(".venv/bin/celery", "#!/bin/sh\n", executable: true)
        let r = PythonJobs.read(root)
        XCTAssertEqual(r.runners.map(\.title), ["Celery worker", "Celery beat", "RQ worker"])
        XCTAssertEqual(r.runners.first?.command, ".venv/bin/celery -A shop.worker:celery_app worker -l info", "the app's own celery, from its venv")
        XCTAssertEqual(r.scheduler, "Celery beat"); XCTAssertEqual(r.jobs.map(\.when), ["every hour"]); XCTAssertEqual(r.jobs.map(\.name), ["cleanup"])
        XCTAssertEqual(PythonJobs.webCommand(root, port: 5050), "python3 -m flask --app app run --debug --port 5050")

        // The saved project runs the web app only: the workers are suggested, once each, until a part runs them.
        var st = Stack(root: root, parts: [StackPart(name: "web", command: "python3 -m flask --app app run")])
        XCTAssertEqual(StackReview.missing(st, tasks: []).map(\.part.command).filter { !$0.contains("artisan") },
                       [".venv/bin/celery -A shop.worker:celery_app worker -l info", ".venv/bin/celery -A shop.worker:celery_app beat -l info", "rq worker"])
        st.parts.append(StackPart(name: "worker", command: "celery -A shop.worker worker"))
        XCTAssertEqual(StackReview.missing(st, tasks: []).map(\.part.name), ["celery-beat", "rq-worker"])
        // A package whose name only starts the same doesn't count.
        XCTAssertFalse(PythonJobs.uses("celery-types==0.22\n", "celery")); XCTAssertTrue(PythonJobs.uses("\"celery[redis]>=5\",\n", "celery"))
    }

    func testScheduleLibraryAndNothingWithoutPackages() throws {
        try write("pyproject.toml", "[project]\ndependencies = [\n  \"schedule>=1.2\",\n]\n")
        try write("run.py", "import schedule\nschedule.every(10).minutes.do(sync)\nschedule.every().day.at(\"03:00\").do(backup)\n")
        XCTAssertEqual(PythonJobs.read(root).jobs.map(\.when), ["every 10 minutes", "every day at 03:00"])
        try FileManager.default.removeItem(atPath: root + "/pyproject.toml")
        XCTAssertTrue(PythonJobs.read(root).isEmpty, "not a Python app without a package list")
    }

    func testStackSuggestsAWorkerForRailsWithSidekiq() throws {
        func parts() -> [StackPart] { StackSuggest.parts(root: root, registry: nil) }
        try write("bin/rails", "")
        XCTAssertEqual(parts().map(\.name), ["web"], "no Gemfile")
        try write("Gemfile", "gem \"rails\"\n  # gem \"sidekiq\"\n")
        XCTAssertEqual(parts().map(\.name), ["web"], "a commented-out line")
        try write("Gemfile", "gem \"rails\"\ngem \"solid_queue\" # instead of sidekiq\n")
        XCTAssertEqual(parts().map(\.name), ["web"], "a comment behind another gem")
        try write("Gemfile", "gem \"rails\"\ngem \"sidekiq\"\n")
        XCTAssertEqual(parts().map(\.name), ["web", "worker"])
        XCTAssertEqual(parts().last?.command, "bundle exec sidekiq"); XCTAssertNil(parts().last?.port)
        // Named in the lock file only: a gemspec or another Gemfile asks for it.
        try write("Gemfile", "gemspec\n"); try write("Gemfile.lock", "GEM\n  specs:\n    sidekiq (8.0.0)\n")
        XCTAssertEqual(parts().map(\.name), ["web", "worker"])
        try write("Gemfile.lock", "GEM\n  specs:\n    opentelemetry-instrumentation-sidekiq (0.29.0)\n")
        XCTAssertEqual(parts().map(\.name), ["web"], "another gem with its name in it")
    }

    func testNestedAppsAreFound() throws {
        try write("mobile/citizen/package.json", #"{"scripts":{"start":"expo start --port 4018"}}"#)
        try write("mobile/README.md", "apps")
        try write("api/requirements.txt", "fastapi\n")
        try write("api/main.py", "from fastapi import FastAPI\napp = FastAPI()\n")
        XCTAssertEqual(StackSuggest.subfolders(root), ["api", "mobile/citizen"])
        XCTAssertEqual(Set(ProjectPart.read(root).map(\.folder)), ["api", "mobile/citizen"])
        XCTAssertTrue(StackSuggest.parts(root: root, registry: nil).contains { $0.folder == "api" && $0.command.contains("uvicorn main:app") })
        // A store of copies of another project is no app of this one.
        for v in ["auth-1.40.1", "auth-1.41.0"] { try write("vendor-auth/\(v)/package.json", "{}") }
        XCTAssertEqual(StackSuggest.subfolders(root).filter { $0.hasPrefix("vendor-auth") }, ["vendor-auth"])
    }

    func testSuitesOutsideTheAppsAndThePortsTheyTake() throws {
        try write("api/requirements.txt", "pytest\n"); try write("api/pytest.ini", "[pytest]\n")
        try write("scripts/e2e/run.sh", "#!/bin/bash\nPORTS=(4000 4001 8100 \"$SINK\")\n", executable: true)
        try write("web/package.json", #"{"scripts":{"dev":"next dev"}}"#)
        try write("web/playwright.config.ts", "export default {}")
        let plans = TestDetect.plans(root, overrides: [:], ports: [4000, 8100, 4018])
        XCTAssertEqual(plans.map(\.folder), ["api", "scripts/e2e", "web"])
        XCTAssertEqual(plans.first { $0.folder == "scripts/e2e" }?.command, "./run.sh")
        XCTAssertEqual(plans.first { $0.folder == "scripts/e2e" }?.note, "It starts its own servers on 4000, 8100, which the project's parts use. Stop them before running it.")
        XCTAssertEqual(plans.first { $0.folder == "web" }?.command, "npx playwright test")
        XCTAssertNil(plans.first { $0.folder == "api" }?.note)
    }

    func testWhereItGoesLive() throws {
        try write(".github/workflows/deploy.yml", """
        name: Deploy production
        on: { push: { branches: [main] } }
        jobs:
          deploy:
            steps:
              - name: SSH into the server
                env: { SSH_HOST: "${{ secrets.DEPLOY_HOST }}" }
                run: ssh -o BatchMode=yes deploy@"$SSH_HOST" ./deploy.sh
        """)
        try write(".github/workflows/ci.yml", "name: Tests\non: push\njobs:\n  test:\n    steps:\n      - run: ssh-keyscan github.com\n      - run: npm test\n")
        try write("deploy/Caddyfile", "shop.example.com, www.shop.example.com {\n  reverse_proxy 127.0.0.1:4000\n}\n(common) {\n}\nlocalhost {\n}\n")
        try write("admin/package.json", "{}"); try write("admin/vercel.json", "{}")
        try write("mobile/app/package.json", "{}"); try write("mobile/app/eas.json", "{}")
        let t = DeployTargets.find(root)
        XCTAssertEqual(t.map(\.name), ["A server over SSH, at the address in the DEPLOY_HOST secret", "Vercel", "Expo EAS"])
        XCTAssertEqual(t.first?.via, "GitHub Actions · Deploy production", "a test workflow that only scans keys isn't a deploy")
        XCTAssertEqual(t.first?.addresses, ["shop.example.com", "www.shop.example.com"])
        XCTAssertEqual(t.dropFirst().map(\.folder), ["admin", "mobile/app"])
        // A second workflow to the same server is the same target; GitHub Pages with its custom domain.
        try write(".github/workflows/hotfix.yml", "name: Hotfix\njobs:\n  d:\n    steps:\n      - run: ssh deploy@\"${{ secrets.DEPLOY_HOST }}\" ./deploy.sh\n")
        try write(".github/workflows/pages.yml", "name: Website\njobs:\n  d:\n    steps:\n      - uses: actions/deploy-pages@v4\n")
        try write("site/CNAME", "www.example.com\n")
        let again = DeployTargets.find(root)
        XCTAssertEqual(again.filter { $0.name.hasPrefix("A server") }.map(\.via), ["GitHub Actions · Deploy production, Hotfix"])
        XCTAssertEqual(again.first { $0.name == "GitHub Pages" }?.addresses, ["www.example.com"])
        // One platform set up in two places is one entry.
        try write("railway.json", "{}"); try write("admin/railway.json", "{}")
        XCTAssertEqual(DeployTargets.find(root).filter { $0.name == "Railway" }.map(\.via), ["railway.json, railway.json in admin"])
        // Rules only, no hosting: not a place it goes live. Forge and a linked Vercel project are.
        try write("firebase.json", #"{"firestore":{"rules":"firestore.rules"}}"#)
        try write("api/composer.json", "{}"); try write("web/package.json", #"{"scripts":{"dev":"vite"}}"#)
        try write("api/.forge/deploy.sh", "cd /home/forge/site && git pull")
        try write("web/.vercel/project.json", #"{"projectId":"prj_1"}"#)
        let found = DeployTargets.find(root).map(\.name)
        XCTAssertFalse(found.contains("Firebase")); XCTAssertTrue(found.contains("Laravel Forge")); XCTAssertTrue(found.contains("Vercel"))
        // A server file that picks its own port: the port it falls back to, and the setting it reads.
        try write("tools/package.json", #"{"scripts":{"dev":"node scripts/serve.mjs"}}"#)
        try write("tools/scripts/serve.mjs", "const port = Number(process.env.TILES_PORT ?? 8123)\nserver.listen(port)")
        let e = StackSuggest.entry(root + "/tools", "node scripts/serve.mjs")
        XCTAssertEqual(e?.variable, "TILES_PORT"); XCTAssertEqual(e?.port, 8123)
        XCTAssertEqual(StackSuggest.js("tools", root + "/tools", "tools", "node scripts/serve.mjs", 8123).command, "TILES_PORT=8123 npm run dev")
        // Copies an earlier Devtop left beside .env are found, and moving them takes them out of the project.
        try write(".env", "APP_KEY=x"); try write(".env.devtop-backup", "APP_KEY=old"); try write(".env.local.bak.pre-devtop-mail", "A=1")
        let old = ProjectHealth.files(root, env: EnvCheck.check(root)).first { $0.id == "oldbackups" }
        XCTAssertEqual(old?.fix, .moveOldBackups(files: [".env.devtop-backup", ".env.local.bak.pre-devtop-mail"]))
        XCTAssertNil(ProjectHealth.moveOldBackups(root, [".env.devtop-backup", ".env.local.bak.pre-devtop-mail"]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/.env.devtop-backup"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/.env"))
        // A Go service among tools, a Python bot, a stdlib server, and a dev script that starts its own database.
        try write("svc/go.mod", "module example.com/svc")
        try write("svc/cmd/loadgen/main.go", "package main")
        try write("svc/cmd/server/main.go", "package main\nfunc main() { addr := env(\"SVC_PORT\", \"8124\"); http.ListenAndServe(\":\"+addr, nil) }")
        let g = StackSuggest.goService(root + "/svc")
        XCTAssertEqual(g?.package, "./cmd/server"); XCTAssertEqual(g?.variable, "SVC_PORT"); XCTAssertEqual(g?.port, 8124); XCTAssertEqual(g?.serves, true)
        try write("bot/requirements.txt", "python-telegram-bot")
        try write("bot/main.py", "if __name__ == \"__main__\":\n    app.run_polling()")
        XCTAssertEqual(StackSuggest.pythonScript(root + "/bot")?.serves, false)
        try write("dash/server.py", "PORT = int(os.environ.get('DASH_PORT', '8140'))\nThreadingHTTPServer(('', PORT), H)\nif __name__ == '__main__': main()")
        let d = StackSuggest.pythonScript(root + "/dash")
        XCTAssertEqual(d?.variable, "DASH_PORT"); XCTAssertEqual(d?.port, 8140); XCTAssertEqual(d?.serves, true)
        try write("site/package.json", #"{"scripts":{"dev":"concurrently -k \"npm:db\" \"npm:next-dev\"","db":"node scripts/postgres-server.mjs","next-dev":"next dev -p 4004"}}"#)
        XCTAssertEqual(StackSuggest.webOnly(root + "/site", "concurrently -k \"npm:db\" \"npm:next-dev\""), "next-dev")
        // A theme kept in its own repository deploys on its own; a package list naming rsync isn't a deploy.
        try write("theme/.git/HEAD", "ref: refs/heads/main")
        try write("theme/.github/workflows/deploy.yml", "name: Deploy\njobs:\n  d:\n    steps:\n      - run: rsync -az ./ deploy@host:/var/www/htdocs/shop.example.com/")
        try write("deploy/install.sh", "apt-get install -y rsync curl")
        try write("deploy/app.service", "[Unit]")
        let nested = DeployTargets.find(root)
        XCTAssertTrue(nested.contains { $0.name.hasPrefix("A server over SSH") && $0.folder == "theme" }, "\(nested)")
        XCTAssertEqual(DeployTargets.registry("docker/login-action ghcr.io/shop/api"), "GitHub Container Registry")
        XCTAssertEqual(DeployTargets.hosts("rsync ./ x@y:/home/site/htdocs/shop.example.com/ && curl https://api.example.com/up"), ["api.example.com", "shop.example.com"])
        // Cron routes get a task that calls them on the part's port; a schedule that prunes already gets no prune preset.
        try write("shop/vercel.json", #"{"crons":[{"path":"/api/cron/expire","schedule":"*/15 * * * *"}]}"#)
        try write("shop/src/app/api/cron/digest/route.ts", "export async function GET() {}")
        try write("shop/.env.example", "CRON_SECRET=")
        let cron = TaskFile.suggestions(root, folders: ["shop"], ports: ["shop": 4321]).filter { $0.name.hasPrefix("Call") }
        XCTAssertEqual(cron.map(\.name), ["Call /api/cron/expire", "Call /api/cron/digest"])
        XCTAssertEqual(cron.first?.every, .minutes(15)); XCTAssertTrue(cron.first?.command.contains("127.0.0.1:4321/api/cron/expire") == true)
        try write("crm/artisan", ""); try write("crm/routes/console.php", "Schedule::command('model:prune')->daily();")
        XCTAssertFalse(TaskFile.suggestions(root, folders: ["crm"]).contains { $0.command == "php artisan model:prune" })
        // A shared package isn't an app that stopped.
        try write("mobile/shared/package.json", #"{"name":"@shop/shared","main":"src/index.ts"}"#)
        try write("admin/package.json", #"{"scripts":{"dev":"next dev"}}"#)
        XCTAssertTrue(ProjectPart.isLibrary(root + "/mobile/shared")); XCTAssertFalse(ProjectPart.isLibrary(root + "/admin"))
        XCTAssertFalse(ProjectPart.read(root).contains { $0.folder == "mobile/shared" })
    }

    func testTheSimulatorRunningAProjectsApp() {
        let udid = "9ACAD593-F60C-44E8-81A2-F61EEFF61247", dev = "/Users/x/Library/Developer/CoreSimulator/Devices/\(udid)"
        func p(_ pid: Int32, _ ppid: Int32, _ name: String, path: String = "", command: String = "") -> Proc {
            Proc(key: .init(pid: pid, start: 1), ppid: ppid, uid: 501, name: name, label: name, command: command, path: path)
        }
        let procs = [p(100, 1, "launchd_sim", command: "launchd_sim \(dev)/data/var/run/launchd_bootstrap.plist"),
                     p(101, 100, "SpringBoard", path: "/Library/Developer/CoreSimulator/Volumes/iOS/SpringBoard"),
                     p(102, 100, "Shop", path: "\(dev)/data/Containers/Bundle/Application/AB12/Shop.app/Shop"),
                     p(103, 100, "Other", path: "\(dev)/data/Containers/Bundle/Application/CD34/Other.app/Other")]
        let ports: [Int32: Set<UInt16>] = [101: [4018], 102: [4018, 443], 103: [9000]]
        let apps = Simulators.apps(procs, ports: [4018, 8100]) { ports[$0] ?? [] }
        XCTAssertEqual(apps.map(\.name), ["Shop"], "only installed apps, only those talking to the project")
        XCTAssertEqual(apps.first?.ports, [4018]); XCTAssertEqual(apps.first?.udid, udid)
        // A worker started in a terminal counts as running; one in another project doesn't.
        let worker = StackPart(name: "worker", command: "celery -A app.worker worker")
        let celery = Proc(key: .init(pid: 200, start: 1), ppid: 1, uid: 501, name: "python3", label: "celery", command: "/x/.venv/bin/celery -A app.worker worker --loglevel=info", cwd: "/x/api")
        XCTAssertTrue(PythonJobs.running(worker, folder: "api", root: "/x", procs: [celery]))
        XCTAssertFalse(PythonJobs.running(worker, folder: "api", root: "/y", procs: [celery]))
        XCTAssertEqual(Simulators.apps(Array(procs.dropFirst()), ports: [4018]) { ports[$0] ?? [] }, [], "no booted simulator, nothing to look at")
    }
}
