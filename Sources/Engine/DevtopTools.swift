import Foundation

/// What `devtop mcp` offers connected apps: the same things the window and the command line do, worded for an
/// assistant that is working in one of the person's projects.
public enum DevtopTools {
    /// The instructions for a session started in `cwd`: the general ones, then what Devtop knows about that folder, so
    /// the agent reaches for these tools without being told (Claude Code starts the server in the session's folder).
    public static func instructions(cwd: String, stacks: [Stack], routes: [DomainRoute]) -> String {
        let here = URL(fileURLWithPath: cwd).resolvingSymlinksInPath().path
        func inside(_ root: String) -> Bool {
            let r = URL(fileURLWithPath: root).resolvingSymlinksInPath().path
            return here == r || here.hasPrefix(r + "/")
        }
        if let st = stacks.filter({ inside($0.root) }).max(by: { $0.root.count < $1.root.count }) {
            let parts = st.parts.map { p -> String in
                let domains = routes.filter { r in r.project == st.root && (r.part == p.name || p.port.map { r.target.hasSuffix(":\($0)") } == true) }.map(\.domain)
                return "\(p.name)" + (p.ports.isEmpty ? "" : " " + p.ports.map { ":\($0)" }.joined(separator: " "))
                    + (domains.isEmpty ? "" : " (" + domains.map { "https://" + $0 }.joined(separator: ", ") + ")")
            }.joined(separator: ", ")
            return instructions + """

            This session is in \(st.name), a project saved in Devtop (\(st.root)). Its parts: \(parts). \
            Run, stop or restart it, read its logs, its mail and its PHP dumps, check its health and change its parts \
            with these tools, not with npm run dev, pnpm dev, php artisan serve or similar in a shell: a server started \
            that way clashes with Devtop's on the same port and isn't watched. Change its ports or domains only when the developer asks.
            """
        }
        let markers = ["package.json", "composer.json", "artisan", "Gemfile", "go.mod", "pyproject.toml", "manage.py", "Procfile", "Cargo.toml", "deno.json"]
        if markers.contains(where: { FileManager.default.fileExists(atPath: here + "/" + $0) }), here != NSHomeDirectory() {
            return instructions + """

            This session's folder (\(here)) isn't saved in Devtop yet. When the developer wants to run it, set it up, \
            or give it a domain or a mail inbox, offer add_project rather than starting its dev server in a shell.
            """
        }
        return instructions
    }

    public static let instructions = """
    Devtop runs the developer's local projects on this Mac. Reach for these tools whenever the work involves running \
    an app locally: starting, stopping or restarting it, a port, a local domain (*.test), why it crashed or won't \
    start, its logs, emails it sent, dump() output, its .env, its database, its queue jobs, its tests, its repositories or its CI/CD. Each saved project has parts (a web server, an API, a queue \
    worker…), each with a fixed port from the developer's port registry, and often a local domain such as shop.test. \
    list_projects shows them.
    Use these tools instead of starting servers yourself: start_project and stop_project keep logs, ports and domains \
    the way the developer set them up. Before picking a port, call free_port; port_registry lists every port given \
    out and which are locked. When something fails, read_logs and \
    find_problems say why. After adding a schedule or a queue, review_projects says which part is missing; after a push, \
    ci_status follows it and read_ci_log says why it failed. After starting a project or changing its code or config, call wait_for_problem to hear at \
    once if a part crashes or logs an error, instead of checking the logs over and over. start_project, stop_project \
    and restart_project end with a cursor taken before they acted: pass it to wait_for_problem as `since` so a crash \
    during the start isn't missed, and pass the cursor each wait_for_problem returns to the next call. Never stop a \
    process you didn't start without asking.
    To set a project up: add_project saves it (Devtop works out its parts and ports; check them and fix any with \
    update_project), check_env finds settings its .env is missing, add_domain gives a part a local domain such as \
    shop.test (switch_to_domain then moves the settings that still name its localhost port), and connect_mail sends its mail to Devtop's inbox (read it with read_mail, or wait_for_mail right after the app sends one). set_smoke saves addresses the project should answer, and smoke_project checks them. Then start_project and \
    wait_for_problem. Never edit Devtop's own files (stacks.json and the rest) by hand: use these tools.
    """

    /// Where things live; tests point these elsewhere.
    public struct Env: Sendable {
        public var stacks: @Sendable () -> [Stack] = { StackFile.load() }
        public var procs: @Sendable () -> [Proc] = { Sampler().sample().procs }
        public var routes: @Sendable () -> [DomainRoute] = {
            (try? DaemonClient().routes()) ?? FileManager.default.contents(atPath: LocalDomainsConfig.routesFile)
                .flatMap { try? JSONDecoder.devtop.decode([DomainRoute].self, from: $0) } ?? []
        }
        public var registry: @Sendable () -> PortRegistry? = {
            PortRegistry.current()
        }
        public var mail = NSHomeDirectory() + "/Library/Application Support/Devtop/Mail"
        /// Asks the Devtop app to start or stop parts (devtop://start?root=…), so it owns the processes.
        public var ask: @Sendable (URL) -> Bool = { url in
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-g", url.absoluteString]
            do { try p.run(); p.waitUntilExit(); return p.terminationStatus == 0 } catch { return false }
        }
        /// Parts the app (or devtopd) started that are still running.
        public var running: @Sendable () -> [StackRunner.Started] = { StackRunner.runningNow() }
        public var wait: TimeInterval = 30
        /// The environment parts start with (before their login shell sets PATH); tests give their own HOME and PATH.
        public var partEnv: @Sendable () -> [String: String] = { ProcessInfo.processInfo.environment }
        /// Whether something accepts connections on a port on this Mac.
        public var connects: @Sendable (UInt16) -> Bool = { Health.connects($0, timeout: 0.5) }
        /// Whether a part's health path on a port gets an answer below 500.
        public var healthAnswers: @Sendable (UInt16, String) -> Bool = { StartOrder.answers(port: $0, path: $1) }
        /// Follows every project's logs and crashes for wait_for_problem and the problems resources.
        public var problems = ProblemWatch()
        public init() {}
    }

    public static func all(_ env: Env = Env()) -> [MCPTool] {
        let project: [String: any Sendable] = ["type": "string", "description": "The project's folder name, such as shop. Leave out to use the project the folder below is in."]
        let folder: [String: any Sendable] = ["type": "string", "description": "The folder you are working in; Devtop picks the project it belongs to."]
        let part: [String: any Sendable] = ["type": "string", "description": "One part of the project, such as web or api. Leave out for all of them."]
        return [
            MCPTool("list_projects", "The developer's saved projects: each part with its command, port, whether it is running and its local domain. Also lists projects that are running without being saved. Call it first to learn the project and part names the other tools take; for every listening port, saved or not, use list_ports.") { _ in
                listProjects(env)
            },
            MCPTool("start_project", "Start a saved project, or one part of it, the way the developer set it up (their ports, env and log files). Waits up to 30 seconds for its ports to open and says what happened. Ends with a cursor from before the start: pass it to wait_for_problem as `since` to hear about anything that went wrong while it started.",
                    changes: true, properties: ["project": project, "folder": folder, "part": part]) { a in
                let reply = try withCursor(env) { try control("start", a, env) }
                // Before the cursor, which the answer ends with.
                guard a.string("part") == nil, let note = (try? stack(a, env)).flatMap({ missingNote($0, env) }) else { return reply }
                return note + "\n\n" + reply
            },
            MCPTool("stop_project", "Stop a saved project, or one part of it, that Devtop is running. For a server Devtop didn't start, use stop_port. Ends with a cursor for wait_for_problem's `since`.",
                    changes: true, properties: ["project": project, "folder": folder, "part": part]) { a in
                try withCursor(env) { try control("stop", a, env) }
            },
            MCPTool("restart_project", "Stop a saved project (or one part) and start it again, for example after changing .env or installing packages. Ends with a cursor from before the restart: pass it to wait_for_problem as `since`.",
                    changes: true, properties: ["project": project, "folder": folder, "part": part]) { a in
                try withCursor(env) {
                    _ = try control("stop", a, env)
                    return try control("start", a, env)
                }
            },
            MCPTool("read_logs", "The latest output of a saved project's parts: what its servers printed, errors included. To wait for the next crash or error instead, use wait_for_problem; for traffic through a local domain, recent_requests.",
                    properties: ["project": project, "folder": folder, "part": part,
                                 "lines": ["type": "integer", "description": "How many lines from the end of each part. 80 when left out; at most 500."],
                                 "errors_only": ["type": "boolean", "description": "Only lines that look like errors."]]) { a in
                try readLogs(a, env)
            },
            MCPTool("find_problems", "What is wrong right now: ports used by the wrong project, clashes, servers stuck at high CPU or with growing memory, processes left behind, and why parts of saved projects failed to start. Covers every project at once and changes nothing; for one project's setup (.env, packages, database), use project_health.") { _ in
                findProblems(env)
            },
            MCPTool("wait_for_problem", "Wait until something goes wrong in a project, then say what: a part crashed or stopped unexpectedly, or printed a new error (with the lines around it and the likely cause). Use it after start_project, restart_project, or a change to code, .env or config, to see whether it broke something; also while the developer tries the app. Returns at once when a problem is already waiting after `since`. Ends after timeout_seconds with \"No new problems\", naming parts that are still starting (their port or health path not answering yet). Every answer ends with a cursor: pass it as `since` next time so problems in between aren't missed. After start_project, stop_project or restart_project, pass the cursor they returned.",
                    concurrent: 4, properties: ["project": project, "folder": folder,
                                 "timeout_seconds": ["type": "number", "description": "How long to wait. 60 when left out; at most 300."],
                                 "since": ["type": "string", "description": "The cursor from the last wait_for_problem, start_project, stop_project or restart_project. Leave out to wait for problems from now on."]]) { a, call in
                try waitForProblem(a, env, call)
            },
            MCPTool("list_ports", "Every TCP port listening on this Mac: the process, its project, and which project the port registry gives it to. For one port, port_owner is quicker; for ports given out but not running, use port_registry.",
                    properties: ["project": ["type": "string", "description": "Only this project's ports."]]) { a in
                listPorts(a.string("project"), env)
            },
            MCPTool("port_owner", "What is listening on one port, and which project the registry gives it to. Use it when a server says its port is already in use.",
                    properties: ["port": ["type": "integer", "description": "The TCP port number, such as 8000."]], required: ["port"]) { a in
                guard let p = a.int("port").flatMap(UInt16.init(exactly:)) else { throw ToolFailure("Give a port number.") }
                return portOwner(p, env)
            },
            MCPTool("free_port", "A port that is free now and not given to another project in the developer's registry. Use it before adding a server or writing a port into .env or a config file.",
                    properties: ["from": ["type": "integer", "description": "Search from this port up. When left out: the registry's next free port for that kind, else 4000 for frontends and 8100 for backends."],
                                 "kind": ["type": "string", "enum": ["frontend", "backend"], "description": "Which range to take it from: frontend for web apps, backend for APIs and workers."]]) { a in
                try freePort(a, env)
            },
            MCPTool("stop_port", "Stop the server listening on a port, when it belongs to one of the developer's project folders. Won't touch Docker or anything outside a project. Ask the developer first unless you started it. For a saved project's parts, use stop_project.",
                    changes: true, properties: ["port": ["type": "integer", "description": "The TCP port the server listens on."]], required: ["port"]) { a in
                guard let p = a.int("port").flatMap(UInt16.init(exactly:)) else { throw ToolFailure("Give a port number.") }
                return try stopPort(p, env)
            },
            MCPTool("list_domains", "Local domains (such as shop.test) Devtop serves with HTTPS, the port each sends to, and whether that port answers. To find out why one doesn't work, use test_domain.") { _ in
                listDomains(env)
            },
            MCPTool("recent_requests", "The latest requests through Devtop's local domains: method, path, status and time. Shows 500s and slow responses while testing. For what a part printed, use read_logs.",
                    properties: ["domain": ["type": "string", "description": "Only this domain."],
                                 "failed_only": ["type": "boolean", "description": "Only responses of 400 and up, and errors."]]) { a in
                try recentRequests(a)
            },
            MCPTool("read_mail", "Email the developer's projects sent to Devtop's mail catcher (SMTP 127.0.0.1:8135): sign-up and password-reset messages, with their links and any verification code. Nothing reaches real inboxes. For mail that hasn't arrived yet, use wait_for_mail; to check how one renders in mail apps, check_mail. Ends with a cursor for wait_for_mail's `since`.",
                    properties: mailFilters.merging(["count": ["type": "integer", "description": "How many, newest first. 5 when left out; at most 20."]]) { a, _ in a }) { a in
                readMail(a, env)
            },
            MCPTool("check_mail", "Check the newest caught email that matches for what real mail apps will get wrong: HTML and CSS that Gmail, Outlook, Apple Mail and others don't support (from caniemail.com's tests, built in), each with its line in the email's HTML, and problems such as links to this Mac, missing alt text or no plain-text version. After changing a template, send the email again and check it again.",
                    properties: mailFilters.merging([
                        "platforms": ["type": "array", "items": ["type": "string", "enum": MailSupport.Platform.allCases.map(\.rawValue)], "description": "Only mail apps on these. All when left out."],
                    ]) { a, _ in a }) { a in
                try checkMail(a, env)
            },
            MCPTool("wait_for_mail", "Wait for an email to reach Devtop's mail catcher, such as the sign-up or password-reset mail the app sends after you submit a form, and return it as read_mail does (links and code included). Returns as soon as a message matching `to`, `subject` and `from` arrives after the call started, or after `since`. Ends after timeout_seconds with \"No new mail\".",
                    concurrent: 4, properties: mailFilters.merging([
                        "timeout_seconds": ["type": "number", "description": "How long to wait. 30 when left out; at most 120."],
                        "since": ["type": "string", "description": "The cursor from read_mail or the last wait_for_mail: mail that arrived after it counts, so a message sent before this call isn't missed."],
                    ]) { a, _ in a }) { a, call in
                try waitForMail(a, env, call)
            },
            MCPTool("save_checkpoint", "Save every uncommitted change in a project's git repository as a checkpoint, without changing the work, the index or the branch. Do this before a risky change; it can be restored with git.",
                    changes: true, properties: ["project": project, "folder": folder,
                                                "message": ["type": "string", "description": "What the checkpoint is for."]]) { a in
                try checkpoint(a, env)
            },
        ] + projectSetupTools(env) + setupTools(env) + devTools(env) + smokeTools(env) + codeTools(env) + portTools(env)
    }

    // MARK: - Projects

    /// The saved project named, else the one `folder` is in.
    static func stack(_ a: [String: Any], _ env: Env) throws -> Stack {
        let stacks = env.stacks()
        if stacks.isEmpty { throw ToolFailure("No projects are saved in Devtop yet. Save one with add_project.") }
        let names = stacks.map(\.name).sorted().joined(separator: ", ")
        if let name = a.string("project")?.lowercased() {
            if let s = stacks.first(where: { $0.name.lowercased() == name || $0.root.lowercased() == name }) { return s }
            let close = stacks.filter { $0.name.lowercased().contains(name) }
            if close.count == 1 { return close[0] }
            throw ToolFailure("No saved project called \(name); add_project saves one. Saved: \(names)")
        }
        if let f = a.string("folder").map({ URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL.path }),
           let s = stacks.filter({ f == $0.root || f.hasPrefix($0.root + "/") }).max(by: { $0.root.count < $1.root.count }) { return s }
        if a.string("folder") != nil { throw ToolFailure("That folder isn't in a saved project; save it with add_project. Saved: \(names)") }
        throw ToolFailure("Name the project (or give your folder). Saved: \(names)")
    }

    static func parts(_ st: Stack, _ a: [String: Any]) throws -> [StackPart] {
        guard let p = a.string("part") else { return st.parts }
        let found = st.parts.filter { $0.name.lowercased() == p.lowercased() }
        if found.isEmpty { throw ToolFailure("\(st.name) has no part called \(p). Parts: \(st.parts.map(\.name).joined(separator: ", "))") }
        return found
    }

    static func listProjects(_ env: Env) -> String {
        let procs = env.procs(), routes = env.routes()
        let open = Set(procs.flatMap { $0.listeners.map(\.port) })
        var out: [String] = []
        let stacks = env.stacks().sorted { $0.name.lowercased() < $1.name.lowercased() }
        // Apps in booted simulators talking to a part (an Expo or React Native app to Metro), and the simulators' names.
        let simApps = Simulators.apps(procs, ports: open)
        let sims = simApps.isEmpty ? [:] : Dictionary((Simulators.booted(procs: procs) ?? []).map { ($0.udid, "\($0.name) (\($0.runtime))") }, uniquingKeysWith: { a, _ in a })
        for st in stacks {
            let needed = StartOrder.dependents(of: st.root, stacks: stacks)
            let up = st.parts.contains { $0.port.map(open.contains) ?? false } || env.running().contains { $0.root == st.root }
            out.append("\(st.name) (\(up ? "running" : "stopped")) — \(st.root)")
            let started = Set(env.running().filter { $0.root == st.root }.map(\.part))
            for p in st.parts {
                var line = "  • \(p.name)"
                if let port = p.port {
                    line += " :\(port)" + (p.extraPorts ?? []).filter { $0 != port }.map { " :\($0)" }.joined() + " \(open.contains(port) ? "running" : "not running")"
                }
                else { line += started.contains(p.name) ? " running" : " not running" } // a worker: Devtop started it, or not
                if let r = routes.first(where: { $0.enabled && $0.localPort == p.port && p.port != nil }) { line += " · \(r.secure ? "https" : "http")://\(r.sampleHost)" }
                line += " · \(p.folder.isEmpty ? "" : p.folder + ": ")\(p.command)" + order(p)
                if p.watch == true { line += " · restarts when its code changes" }
                for a in simApps where p.ports.contains(where: a.ports.contains) {
                    line += " · app \(a.name) is open on the \(sims[a.udid] ?? "booted") simulator, connected to it"
                }
                let users = needed.filter { $0.on.part.name == p.name }.map(\.node.label)
                if !users.isEmpty { line += " · " + users.joined(separator: ", ") + " \(users.count == 1 ? "starts" : "start") after it" }
                out.append(line)
            }
            for m in missing(st, env) { out.append("  • \(m.part.name) isn't set up: \(m.why). add_missing_parts adds it") }
            for o in env.running().filter({ r in r.root == st.root && !st.parts.contains { $0.name == r.part } }) {
                out.append("  • \(o.part) running, but no longer one of its parts: stop_project with part \(o.part) stops it")
            }
        }
        let saved = Set(stacks.map(\.root))
        let others = Dictionary(grouping: procs.filter { $0.projectRoot.map { !saved.contains($0) } ?? false }, by: { $0.projectRoot! })
            .filter { $0.value.contains { $0.listeners.contains { AgentSession.served($0.port) } } }
        if !others.isEmpty {
            out.append(stacks.isEmpty ? "No saved projects. Running:" : "Running, not saved in Devtop:")
            for (root, ps) in others.sorted(by: { $0.key < $1.key }) {
                let ports = ps.flatMap { $0.listeners.map(\.port) }.filter(AgentSession.served).sorted().map { ":\($0)" }
                out.append("\((root as NSString).lastPathComponent) — \(root) · \(Set(ports).sorted().joined(separator: " "))")
            }
        }
        return out.isEmpty ? "No projects are saved and none are running." : out.joined(separator: "\n")
    }

    /// Runs a start or stop with a wait_for_problem cursor taken before it, at the end of the answer, so a crash while
    /// it starts is still there to hear about.
    static func withCursor(_ env: Env, _ work: () throws -> String) throws -> String {
        let w = env.problems
        w.start() // already running from `devtop mcp`'s start; this waits for its first look if it isn't done yet
        let n = w.current
        let text = try work()
        // Described after the work, so a crash during it shows as recorded since.
        return text + "\n\ncursor: \(w.cursor(n)) (\(w.describe(n)). Pass it as since to wait_for_problem to hear about crashes and errors from this point on; it moves on only when a problem is recorded)"
    }

    /// Parts Devtop started that aren't ready yet: their port doesn't accept connections, or their health path doesn't
    /// answer. "web (:3006 not answering yet)". `only` limits it to some parts.
    static func stillStarting(_ st: Stack, only: [StackPart]? = nil, _ env: Env) -> [String] {
        let started = Set(env.running().filter { $0.root == st.root }.map(\.part))
        return (only ?? st.parts).filter { started.contains($0.name) }.compactMap { p in
            guard let port = p.port else { return nil }
            guard env.connects(port) else { return "\(p.name) (:\(port) not answering yet)" }
            if let path = p.health, !env.healthAnswers(port, path) { return "\(p.name) (\(path.hasPrefix("/") ? path : "/" + path) on :\(port) not answering yet)" }
            return nil
        }
    }

    static func control(_ verb: String, _ a: [String: Any], _ env: Env) throws -> String {
        let st = try stack(a, env)
        // A part still running under a name the project no longer has (removed or renamed since it started) can be stopped.
        let orphan = verb == "stop" ? a.string("part").flatMap { p in
            env.running().first { $0.root == st.root && $0.part.lowercased() == p.lowercased() && !st.parts.contains { $0.name.lowercased() == p.lowercased() } }
        } : nil
        let chosen = try orphan.map { [StackPart(name: $0.part, command: "")] } ?? parts(st, a)
        var c = URLComponents(); c.scheme = "devtop"; c.host = verb
        c.queryItems = [URLQueryItem(name: "root", value: st.root)] + (a.string("part").map { _ in [URLQueryItem(name: "part", value: chosen[0].name)] } ?? [])
        guard let url = LinkKey.signed(c), env.ask(url) else { throw ToolFailure("Couldn't reach the Devtop app. Is it installed in Applications?") }
        let ports = chosen.compactMap(\.port), want = verb == "start"
        let label = st.name + (a.string("part") != nil ? " · \(chosen[0].name)" : "")
        // One part started on its own doesn't start what it starts after: say so when that isn't running.
        var pre = ""
        if want, a.string("part") != nil, let p = chosen.first {
            let open = Set(env.procs().flatMap { $0.listeners.map(\.port) })
            let down = StartOrder.deps(p, in: st.parts).compactMap { n in st.parts.first { $0.name == n } }.filter { d in
                d.port.map { !open.contains($0) } ?? !env.running().contains { $0.root == st.root && $0.part == d.name }
            }
            let closed = (p.waitFor ?? []).filter { !open.contains($0) }
            if !down.isEmpty { pre += "\(p.name) starts after \(down.map(\.name).joined(separator: ", ")), which \(down.count == 1 ? "isn't" : "aren't") running; start \(down.count == 1 ? "it" : "them") too (start_project with that part, or the whole project). " }
            if !closed.isEmpty { pre += "\(p.name) waits up to a minute for " + closed.map { ":\($0)" }.joined(separator: " ") + ", which nothing is listening on now. " }
        }
        // Parts of other projects named in `after`: the app starts them first, or waits for them when they are starting.
        let stacks = env.stacks()
        let order = StartOrder.plan(chosen, of: st, stacks: stacks)
        let chosenKeys = Set(chosen.map { st.root + "|" + $0.name })
        let upstream = want && orphan == nil ? order.nodes.filter { !chosenKeys.contains($0.key) } : []
        if !upstream.isEmpty {
            let open = Set(env.procs().flatMap { $0.listeners.map(\.port) })
            func up(_ n: StartOrder.Node) -> Bool {
                n.part.port.map(open.contains) ?? env.running().contains { $0.root == n.root && $0.part == n.part.name }
            }
            func who(_ n: StartOrder.Node) -> String {
                let users = order.nodes.filter { m in (order.waits[m.key] ?? []).contains { $0.key == n.key } }
                return users.isEmpty ? "" : " (" + users.map { $0.root == st.root ? $0.part.name : $0.label }.joined(separator: ", ") + " starts after it)"
            }
            let starting = upstream.filter { !up($0) }, already = upstream.filter(up)
            if !starting.isEmpty {
                pre += "Starts " + starting.map { $0.label + who($0) }.joined(separator: ", ") + " first, as \(starting.count == 1 ? "it isn't" : "they aren't") running. "
            }
            if !already.isEmpty {
                pre += "Waits until " + already.map { $0.label + who($0) }.joined(separator: ", ") + " \(already.count == 1 ? "is" : "are") ready (already running or starting). "
            }
        }
        if want, orphan == nil, !order.unresolved.isEmpty { pre += order.unresolved.map { $0.text + "." }.joined(separator: " ") + " " }
        if want, a.string("part") == nil, order.steps.count > 1 {
            pre += "Parts start in order: " + order.steps.map { $0.map { $0.root == st.root ? $0.part.name : $0.label }.joined(separator: " and ") }.joined(separator: ", then ") + ". "
        }
        // Stopping a part other saved projects start after: say which, and still stop it.
        var post = ""
        if !want, orphan == nil {
            let deps = StartOrder.dependents(of: st.root, parts: a.string("part") != nil ? chosen.map(\.name) : nil, stacks: stacks)
            if !deps.isEmpty {
                let running = env.running()
                post = "\nOther saved projects start after " + Set(deps.map(\.on.label)).sorted().joined(separator: ", ") + ": "
                    + deps.map { d in d.node.label + (running.contains { $0.root == d.node.root && $0.part == d.node.part.name } ? " (running)" : "") }.joined(separator: ", ")
                    + ". They may not work until it runs again; it was stopped anyway."
            }
        }
        // Parts that wait for others start later: allow for each step of the order.
        let steps = want ? order.steps.count + (order.nodes.contains { !($0.part.waitFor ?? []).isEmpty } ? 1 : 0) : 1
        let wait = env.wait * Double(min(max(steps, 1), 4))
        // Stopping the whole project waits for everything Devtop started for it, saved part or not.
        let names = Set(chosen.map(\.name)).union(verb == "stop" && a.string("part") == nil ? env.running().filter { $0.root == st.root }.map(\.part) : [])
        // Stopped means the processes have exited, not only that the ports closed, so a start right after works.
        func exited() -> Bool { !env.running().contains { $0.root == st.root && names.contains($0.part) } }
        guard !ports.isEmpty else {
            if !want { let end = Date().addingTimeInterval(wait); while !exited() && Date() < end { Thread.sleep(forTimeInterval: 0.25) } }
            return pre + "\(want ? "Starting" : exited() ? "Stopped" : "Stopping") \(label)." + (want ? " Its parts have no port to watch; see read_logs." : "") + post
        }
        let end = Date().addingTimeInterval(wait)
        while true {
            let open = Set(env.procs().flatMap { $0.listeners.map(\.port) })
            if ports.allSatisfy({ open.contains($0) == want }) && (want || exited()) {
                guard want else { return "\(label) stopped." + post }
                // Ports open, but a health path may not answer yet (the app is still compiling).
                let starting = chosen.contains { $0.health != nil } ? stillStarting(st, only: chosen.filter { $0.health != nil }, env) : []
                return pre + "\(label) is running on " + ports.map { ":\($0)" }.joined(separator: " ") + "."
                    + (starting.isEmpty ? "" : " Still starting: " + starting.joined(separator: ", ") + ".")
            }
            if Date() >= end { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        if !want { return "\(label) is still running after \(Int(wait)) seconds." + post }
        var reply = pre + "\(label) hasn't opened " + ports.filter { p in !env.procs().contains { $0.listeners.contains { $0.port == p } } }.map { ":\($0)" }.joined(separator: " ") + " after \(Int(wait)) seconds."
        let starting = stillStarting(st, only: chosen, env).map { $0.components(separatedBy: " (").first ?? $0 }
        if !starting.isEmpty { reply += " Still starting (running, not answering yet): " + starting.joined(separator: ", ") + "; wait_for_problem says if one crashes." }
        for p in chosen {
            let tail = StackRunner.tail(StackRunner.logPath(st.root, p.name), lines: 12)
            guard !tail.isEmpty else { continue }
            if let f = StartDiagnosis.diagnose(tail, root: st.root) { reply += "\n\(p.name): \(f.title). \(f.detail)" }
            reply += "\nLast output of \(p.name):\n" + tail.map { "  " + LogText.clean($0) }.joined(separator: "\n")
        }
        return reply
    }

    static func readLogs(_ a: [String: Any], _ env: Env) throws -> String {
        let st = try stack(a, env), chosen = try parts(st, a)
        let n = min(max(a.int("lines") ?? 80, 1), 500), errors = a.bool("errors_only")
        var out: [String] = []
        for p in chosen {
            let path = StackRunner.logPath(st.root, p.name)
            guard let h = FileHandle(forReadingAtPath: path) else { continue }
            let size = (try? h.seekToEnd()) ?? 0
            try? h.seek(toOffset: size > 256 * 1024 ? size - 256 * 1024 : 0)
            let text = LogText.clean(String(decoding: h.readDataToEndOfFile(), as: UTF8.self)); try? h.close()
            var lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            if errors { lines = lines.filter(LogErrors.isError) }
            out.append("── \(p.name) (\(path))")
            out.append(contentsOf: lines.suffix(n))
            if lines.isEmpty { out.append(errors ? "(no errors)" : "(empty)") }
        }
        return out.isEmpty ? "\(st.name) has no output yet. Start it with start_project." : out.joined(separator: "\n")
    }

    static func findProblems(_ env: Env) -> String {
        let s = Sampler(); _ = s.sample(); Thread.sleep(forTimeInterval: 0.7)
        let procs = s.sample().procs
        var out = Insights.find(procs, registry: env.registry(), tunnels: Tunnels.find(procs), started: Set(env.running().map(\.key))).map { "• \($0.title): \($0.text)" }
        let open = Set(procs.flatMap { $0.listeners.map(\.port) })
        for st in env.stacks() {
            for p in st.parts {
                guard let port = p.port, !open.contains(port) else { continue }
                let tail = StackRunner.tail(StackRunner.logPath(st.root, p.name), lines: 12)
                if let f = StartDiagnosis.diagnose(tail, root: st.root) { out.append("• \(st.name) · \(p.name) didn't start: \(f.title). \(f.detail)") }
            }
        }
        for c in SavedPorts.clashes(env.stacks()) {
            out.append("• Port \(c.port) is saved for more than one project: " + c.owners.map { "\(($0.root as NSString).lastPathComponent) · \($0.part)" }.joined(separator: ", "))
        }
        return out.isEmpty ? "Nothing is wrong right now." : out.joined(separator: "\n")
    }

    // MARK: - Problems as they happen

    static func waitForProblem(_ a: [String: Any], _ env: Env, _ call: MCPCall) throws -> String {
        let w = env.problems
        var roots: Set<String>? = nil, label = "your projects"
        if a.string("project") != nil || a.string("folder") != nil {
            let st = try stack(a, env); roots = [st.root]; label = st.name
        } else if env.stacks().isEmpty && env.running().isEmpty {
            throw ToolFailure("No projects are saved in Devtop and none are running, so there is nothing to watch.")
        }
        w.start()
        let timeout = min(max(a.double("timeout_seconds") ?? 60, 0), 300)
        var note = ""
        let after: Int
        if let since = a.string("since") {
            if let n = w.position(since) { after = n } else { after = w.current; note = "That cursor is from an earlier session of Devtop's tools, so this watched from now.\n" }
        } else { after = w.current }
        call.whenCancelled { w.wake() }
        let r = w.wait(after: after, roots: roots, until: w.sources.now().addingTimeInterval(timeout), cancelled: { call.isCancelled })
        if call.isCancelled { throw ToolFailure("Cancelled.") }
        let cursor = "\n\ncursor: \(w.cursor(r.next)) (\(w.describe(r.next)). Pass it as since to the next wait_for_problem; it moves on only when a problem is recorded)"
        if r.problems.isEmpty {
            let secs = timeout == timeout.rounded() ? "\(Int(timeout))" : String(format: "%.1f", timeout)
            // Quiet isn't the same as fine while parts are still coming up.
            let watched = env.stacks().filter { roots?.contains($0.root) ?? true }
            let starting = watched.flatMap { st in stillStarting(st, env).map { roots == nil ? "\(st.name) · \($0)" : $0 } }
            let still = starting.isEmpty ? "" : " Still starting: " + starting.joined(separator: ", ") + ". Wait again to hear if one fails."
            return note + "No new problems in \(label) in \(secs) seconds." + still + cursor
        }
        let shown = r.problems.suffix(10)
        let more = r.problems.count > shown.count ? "\(r.problems.count - shown.count) earlier problems not shown.\n\n" : ""
        return note + more + shown.map(\.text).joined(separator: "\n\n") + cursor
    }

    /// One resource per saved project, devtop://projects/<name>/problems: its recent problems as text. Subscribers
    /// hear when a new one arrives.
    public static func resources(_ env: Env = Env()) -> MCPResources {
        @Sendable func uri(_ st: Stack) -> String { "devtop://projects/\(st.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? st.name)/problems" }
        return MCPResources(list: {
            env.problems.start()
            return env.stacks().sorted { $0.name.lowercased() < $1.name.lowercased() }.map {
                .init(uri: uri($0), name: "\($0.name) problems", title: "\($0.name): problems",
                      description: "Crashes and new errors in \($0.name)'s parts while Devtop's tools are connected. Subscribe to hear about new ones.")
            }
        }, read: { u in
            guard let st = env.stacks().first(where: { uri($0) == u }) else { return nil }
            env.problems.start()
            let list = env.problems.recent(st.root)
            let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
            let from = env.problems.since.map { " since \(f.string(from: $0))" } ?? ""
            if list.isEmpty { return "No problems in \(st.name)\(from)." }
            return "Problems in \(st.name)\(from), newest last:\n\n" + list.map(\.text).joined(separator: "\n\n")
                + "\n\ncursor: \(env.problems.cursor(env.problems.current))"
        }, watch: { changed in
            let stacks = env.stacks
            env.problems.observe { p in
                // A project saved under another name than its folder still maps by its root.
                if let st = stacks().first(where: { $0.root == p.root }) { changed(uri(st)) }
            }
            env.problems.start()
        })
    }

    // MARK: - Ports

    static func listPorts(_ project: String?, _ env: Env) -> String {
        let r = env.registry()
        var rows = env.procs().flatMap { p in p.listeners.map { (p, $0) } }.sorted { $0.1.port < $1.1.port }
        if let project { rows = rows.filter { $0.0.project?.lowercased() == project.lowercased() } }
        var seen = Set<String>()
        let lines = rows.compactMap { p, l -> String? in
            guard seen.insert("\(l.port) \(p.key.pid)").inserted else { return nil }
            let owner = r?.owner(l.port).map { " · registry: \($0)" } ?? ""
            return ":\(l.port) \(l.address == "*" ? "all interfaces" : l.address) — \(p.label) (PID \(p.key.pid))\(p.project.map { " · project \($0)" } ?? "")\(owner)"
        }
        return lines.isEmpty ? "Nothing is listening\(project.map { " for \($0)" } ?? "")." : lines.joined(separator: "\n")
    }

    static func portOwner(_ port: UInt16, _ env: Env) -> String {
        let f = env.procs().filter { $0.listeners.contains { $0.port == port } }
        let reg = env.registry()?.owner(port).map { "The registry gives :\(port) to \($0)." } ?? "No project has :\(port) in the registry."
        if f.isEmpty { return "Nothing is listening on :\(port). \(reg)" }
        return f.map { "\($0.label) (PID \($0.key.pid))\n  project \($0.project ?? "-")\n  folder  \($0.cwd)\n  command \($0.command)" }.joined(separator: "\n") + "\n" + reg
    }

    static func freePort(_ a: [String: Any], _ env: Env) throws -> String {
        let used = Set(env.procs().flatMap { $0.listeners.map(\.port) }), r = env.registry()
        let saved = SavedPorts.all(env.stacks())
        let backend = a.string("kind") == "backend"
        // Without a starting point: the registry's "Next free" for this kind, else 4000 or 8100. Never below 1024.
        let declared = r?.declaredNext.filter { d in
            let words = Set(d.label.lowercased().split { !$0.isLetter }.map(String.init))
            return !words.isDisjoint(with: backend ? ["be", "api", "backend", "backends"] : ["fe", "web", "frontend", "frontends"])
        }.map(\.port) ?? []
        let base: UInt16 = backend ? 8100 : 4000
        let from = max(1024, a.int("from").flatMap(UInt16.init(exactly:)) ?? declared.first { $0 / 100 == base / 100 } ?? declared.first ?? (r?.own == true ? r?.range(api: backend)?.ports.lowerBound : nil) ?? base)
        let avoid = DevtopPorts.own.union([5000, 7000]) // Devtop's own, and AirPlay Receiver
        guard let p = (from...UInt16.max).first(where: { !used.contains($0) && !saved.contains($0) && !avoid.contains($0) && r?.owner($0) == nil }) else { throw ToolFailure("No free port above \(from).") }
        return "\(p)" + (r == nil ? "" : r!.own ? " (free now and nobody else's; it becomes the project's when you save it with add_project or update_project, or keep it with reserve_port)" : " (free now and not in the developer's port registry; add it there when you use it)")
    }

    static func stopPort(_ port: UInt16, _ env: Env) throws -> String {
        let f = env.procs().filter { $0.listeners.contains { $0.port == port } }
        if f.isEmpty { return "Nothing is listening on :\(port)." }
        if f.contains(where: DevServer.isContainerHost) { throw ToolFailure(":\(port) belongs to Docker. Stop its container instead, so the others keep running.") }
        if let p = f.first(where: { $0.projectRoot == nil }) { throw ToolFailure(":\(port) is \(p.label) (PID \(p.key.pid)), which isn't in a project folder. Devtop leaves it alone; ask the developer.") }
        for p in f { let r = Stop.signal(p.key, force: false); if r != .sent && r != .gone { throw ToolFailure("Couldn't stop \(p.label) (PID \(p.key.pid)).") } }
        for _ in 0..<50 { if !f.contains(where: { Stop.alive($0.key) }) { return "Stopped " + f.map { "\($0.label) (PID \($0.key.pid))" }.joined(separator: ", ") + "." }; Thread.sleep(forTimeInterval: 0.1) }
        throw ToolFailure("Still running after 5 seconds.")
    }

    // MARK: - Domains, requests, mail, git

    static func listDomains(_ env: Env) -> String {
        let routes = env.routes()
        if routes.isEmpty { return "No local domains. The developer adds them on Devtop's Domains screen." }
        return routes.map { r in
            let up = r.localPort.map { SystemLookup.connects(host: "127.0.0.1", port: $0, timeout: 0.3) ? "answering" : "not running" } ?? "remote"
            return "\(r.secure ? "https" : "http")://\(r.sampleHost) → \(r.target) · \(r.enabled ? up : "off")\(r.project.map { " · project \(($0 as NSString).lastPathComponent)" } ?? "")"
        }.joined(separator: "\n")
    }

    static func recentRequests(_ a: [String: Any]) throws -> String {
        // "shop.test", "https://Shop.test/", "shop.test:443/path" all mean shop.test.
        let domain = a.string("domain").map { d -> String in
            var h = d.trimmingCharacters(in: .whitespaces)
            if let r = h.range(of: "://") { h = String(h[r.upperBound...]) }
            if let slash = h.firstIndex(of: "/") { h = String(h[..<slash]) }
            return DomainName.normalize(h)
        }
        let all: [AccessEntry]
        do { all = try DaemonClient().logs(limit: 200, domain: domain) } catch { throw ToolFailure("Devtop's local domains aren't running, so there are no requests to show.") }
        let rows = a.bool("failed_only") ? all.filter { $0.status >= 400 || $0.error != nil } : all
        if rows.isEmpty { return "No \(a.bool("failed_only") ? "failed " : "")requests\(domain.map { " to \($0)" } ?? "") yet." }
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        return rows.prefix(60).map { e in "\(f.string(from: e.time)) \(e.status) \(e.method) \(e.domain)\(e.path) \(e.millis) ms\(e.error.map { " — \($0)" } ?? "")" }.joined(separator: "\n")
    }

    static func links(in s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"https?://[^\s"'<>)\]]+"#) else { return [] }
        var seen = Set<String>()
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s).map { String(s[$0]).replacingOccurrences(of: "&amp;", with: "&") } }
            .filter { seen.insert($0).inserted && !$0.contains("w3.org") }.prefix(15).map { $0 }
    }
    static func stripTags(_ html: String) -> String {
        html.replacingOccurrences(of: "<style[\\s\\S]*?</style>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\n\\s*\\n+", with: "\n\n", options: .regularExpression)
    }

    static func checkpoint(_ a: [String: Any], _ env: Env) throws -> String {
        let root: String
        if a.string("project") == nil, let f = a.string("folder") { root = (f as NSString).expandingTildeInPath }
        else { root = try stack(a, env).root }
        let s = try Checkpoint.save(root, message: a.string("message") ?? "Checkpoint")
        return "Saved \(s.files) changed files as \(s.ref) (commit \(s.commit.prefix(12))). Restore with: \(s.restoreCommand)"
    }
}
