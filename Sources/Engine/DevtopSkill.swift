import Foundation

/// The `devtop` skill: when and how a coding agent should work through Devtop. It goes into the agent's skills folder
/// when Devtop is connected to it, is brought up to date when Devtop updates, and is taken out when Devtop is
/// disconnected. A skill of the developer's own with the same name is never replaced or removed.
public enum DevtopSkill {
    /// Marks a SKILL.md as Devtop's, so it can be updated and removed without touching one the developer wrote.
    public static let mark = "<!-- devtop-skill: installed by Devtop, which keeps it up to date. Rename the folder to keep your own copy. -->"

    /// Skills folders, relative to home, of the apps that read them.
    public static let folders: [String: String] = ["claude-code": ".claude/skills", "codex": ".codex/skills"]

    public enum Outcome: Equatable { case installed, updated, unchanged, keptOwn, removed, absent }

    public static func path(_ app: String, home: String) -> String? {
        folders[app].map { home + "/" + $0 + "/devtop/SKILL.md" }
    }

    /// Writes the skill for `app`, unless a skill of the developer's own is there.
    @discardableResult
    public static func install(_ app: String, home: String = NSHomeDirectory()) -> Outcome {
        guard let p = path(app, home: home) else { return .absent }
        let old = try? String(contentsOfFile: p, encoding: .utf8)
        if let old, !old.contains(mark) { return .keptOwn }
        if old == text { return .unchanged }
        try? FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        guard (try? text.write(toFile: p, atomically: true, encoding: .utf8)) != nil else { return .absent }
        return old == nil ? .installed : .updated
    }

    /// Takes Devtop's skill out again; one the developer wrote stays.
    @discardableResult
    public static func remove(_ app: String, home: String = NSHomeDirectory()) -> Outcome {
        guard let p = path(app, home: home), let old = try? String(contentsOfFile: p, encoding: .utf8) else { return .absent }
        guard old.contains(mark) else { return .keptOwn }
        let dir = (p as NSString).deletingLastPathComponent
        try? FileManager.default.removeItem(atPath: p)
        if (try? FileManager.default.contentsOfDirectory(atPath: dir))?.isEmpty == true { try? FileManager.default.removeItem(atPath: dir) }
        return .removed
    }

    /// Brings every copy Devtop installed up to date (after Devtop itself was updated). Leaves the rest alone.
    public static func refresh(home: String = NSHomeDirectory()) {
        for app in folders.keys {
            if let p = path(app, home: home), let old = try? String(contentsOfFile: p, encoding: .utf8), old.contains(mark), old != text {
                install(app, home: home)
            }
        }
    }

    public static let text = """
    ---
    name: devtop
    description: How local projects are run on this Mac. Devtop runs the developer's projects and owns their ports, local .test domains, logs, caught email, databases, background jobs, tests and CI/CD. Use before starting, stopping or restarting any dev server; before choosing, changing or writing a port (.env, package.json scripts, docker-compose, framework config); when a project should open at a local domain; when testing email; and when something crashed, won't start, says "port already in use", or fails sign-in because a redirect or callback address doesn't match.
    ---
    \(mark)

    # Devtop

    Devtop is a Mac app that runs the developer's local projects. It keeps the list of every port given out, starts
    and stops each project's parts (web server, API, queue worker, scheduler…), gives them local domains with HTTPS,
    catches the email they send and keeps their logs. Work through it instead of around it: a server started by hand
    in a shell has no logs in Devtop, can take a port another project owns, and breaks the domain pointing at it.

    ## Getting the tools

    Devtop's tools come from its MCP server (`devtop mcp`), named `mcp__devtop__<tool>` in Claude Code. If they are
    deferred, load the ones needed with ToolSearch (`+devtop start`, or `select:mcp__devtop__list_projects,…`).

    If no Devtop tools are available:
    - The same essentials are on the command line: `/Applications/Devtop.app/Contents/Helpers/devtop help`
      (`status`, `start`, `stop`, `logs`, `test`, `ports`, `who <port>`, `free`, `registry`, `domains`).
    - Connecting it: the Agents screen in Devtop › Connect, then start a new session.
    - If Devtop isn't installed (`/Applications/Devtop.app` is missing), this skill doesn't apply: work as usual.

    ## Start here

    Call `list_projects` first. It shows each saved project, its parts with their ports and commands, what is
    running, its domains, and any warnings. Everything else takes a project name (or folder) from that list.

    ## What to call

    | Need | Tool |
    |---|---|
    | Projects, parts, ports, what's running | `list_projects` |
    | Run, stop, restart | `start_project`, `stop_project`, `restart_project` (a whole project, or one `part`) |
    | Hear about a crash after starting or changing code | `wait_for_problem`, passing the cursor `start_project` returned as `since` |
    | Why it crashed or won't start | `read_logs`, `find_problems`, `project_health`, `read_dumps` |
    | A new port | `free_port` (`kind`: frontend or backend) |
    | Who has a port, every port given out | `port_owner`, `port_registry`, `list_ports` |
    | Keep a port for something Devtop doesn't run (a docker database, a tool) | `reserve_port`; `release_port` gives it back |
    | Save a project, change it, fill in what it lacks | `add_project`, `update_project`, `review_projects`, `add_missing_parts`, `remove_project` |
    | A local address with HTTPS | `add_domain`, then `switch_to_domain`; `list_domains`, `test_domain`, `recent_requests` |
    | Email the app sent | `connect_mail` once, then `wait_for_mail`, `read_mail`, `check_mail` |
    | Settings | `check_env`, `fill_env_from_example` |
    | Databases | `list_databases`, `query_database` |
    | Queues, workers, scheduled jobs | `list_jobs`, `retry_failed_jobs` |
    | Tests and pages that must answer | `run_tests`, `last_test_results`, `set_smoke`, `smoke_project` |
    | Git, CI/CD, where it goes live | `git_status`, `ci_status`, `read_ci_log` |
    | Before a risky change | `save_checkpoint` |

    ## Rules

    1. **Run servers through Devtop.** Use `start_project`, not `npm run dev`, `php artisan serve`, `rails s`,
       `python manage.py runserver` or `docker compose up` in a shell. A project that isn't saved yet gets
       `add_project` first; Devtop works out its parts and ports, which you check in its answer.
    2. **Every server has its own explicit port.** Never rely on a framework's default (3000, 5173, 8000, 8080…):
       defaults are what collide when several projects run side by side.
    3. **A new port comes from `free_port`**, and is recorded in the same change: `add_project` or `update_project`
       for one of the project's own parts, `reserve_port` for anything else that listens (a docker service, a test
       server, a tunnel).
    4. **Never move a locked port.** `port_registry` and `port_owner` mark ports the developer locked, typically
       ones an identity provider, OAuth app or webhook has registered (`http://localhost:<port>/callback`). Moving one
       breaks sign-in. When a locked port is in the way, ask the developer.
    5. **Never stop a process you didn't start without asking**, whatever port it holds, and that includes booted
       simulators and docker containers. `port_owner` says whose it is.
    6. **Never edit Devtop's own files** (`~/Library/Application Support/Devtop`). Every change has a tool.
    7. **Change development settings only.** Leave production `start` scripts, Dockerfile and container-internal
       ports, deployment files and production URLs as they are.
    8. **Open a project at its local domain** from `list_domains` (`https://shop.test`), not at `localhost:<port>`
       and not as a file. If it has none and domains are set up, `add_domain` gives it one.
    9. **Background work is a part too.** When `review_projects` or `list_projects` says a queue worker, scheduler or
       other worker isn't set up, `add_missing_parts` adds it. `list_jobs` names settings the job code reads that
       `.env` doesn't set.
    10. **After starting, check it really works.** `wait_for_problem` (with the cursor) catches a crash during start;
        `smoke_project` or `test_domain` shows the pages answer.

    ## Writing a port into a project

    Put it where the framework reads it, with the port Devtop has for that part:

    | Stack | Where |
    |---|---|
    | Next.js | `"dev": "next dev -p <port>"` (the dev script, not `start`) |
    | Nuxt | `"dev": "nuxt dev --port <port>"` |
    | Vite, SvelteKit, Astro, Remix (Vite) | `vite --port <port> --strictPort`, or `server.port` with `strictPort: true` |
    | Angular | `ng serve --port <port>` |
    | Laravel | `php artisan serve --port=<port>`, and `APP_URL` |
    | Django | `python manage.py runserver 127.0.0.1:<port>` |
    | Rails | `bin/rails server -p <port>` |
    | FastAPI, Flask | `uvicorn app:app --port <port>`, `flask run --port <port>` |
    | Express, Node, Go, others | `PORT=<port>` in `.env.example` (and `.env`), read by the code |
    | docker-compose | the host side only: `"<port>:<container port>"` |

    Then update everything that points at it: `APP_URL`, `FRONTEND_URL`, `NEXT_PUBLIC_*_URL` and `VITE_*_URL`,
    CORS and trusted origins, cookie or session domains (`SANCTUM_STATEFUL_DOMAINS`), OAuth redirect and callback
    addresses, `localhost:<port>` fallbacks in code, and the project's README. With a domain, `switch_to_domain` moves
    the settings that still name the old localhost address.

    ## When something goes wrong

    | Symptom | Do |
    |---|---|
    | "Port already in use" | `port_owner`. A part of the same project: `restart_project`. Something else: tell the developer what holds it; don't stop it. |
    | Crashes on start, or a part keeps restarting | `read_logs` for that part, then `find_problems` and `project_health` (missing packages, .env settings, database not running, wrong runtime version) |
    | Sign-in fails with a redirect or callback mismatch | The app runs on a different port or address than the provider has registered. Put it back on its registered port (`list_projects`, `port_registry`); never change the locked port. |
    | Mail doesn't arrive | `connect_mail`, restart the part, then `wait_for_mail` |
    | Jobs pile up | `list_jobs`; `add_missing_parts` if no worker runs |
    | Domain doesn't answer | `test_domain`, then `recent_requests` |
    | Tests fail | `last_test_results`, fix, `run_tests` with only the failures |
    """
}
