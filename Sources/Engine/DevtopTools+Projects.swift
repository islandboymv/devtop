import Foundation

extension DevtopTools {
    /// Adding, changing and removing saved projects.
    static func projectSetupTools(_ env: Env) -> [MCPTool] {
        let project: [String: any Sendable] = ["type": "string", "description": "The project's folder name, such as shop. Leave out to use the project the folder below is in."]
        let folder: [String: any Sendable] = ["type": "string", "description": "The folder you are working in; Devtop picks the project it belongs to."]
        let extraPorts: [String: any Sendable] = ["type": "array", "items": ["type": "integer"] as [String: any Sendable],
                                                  "description": "More ports the same command serves, such as an admin console beside the app. They are this project's, like its port."]
        let after: [String: any Sendable] = ["type": "array", "items": ["type": "string"] as [String: any Sendable],
                                             "description": "Parts that must be ready first: a part of this project by name (api), or a part of another saved project as project:part, the project named as list_projects names it (identity:auth). When this part starts, it waits until they answer (up to a minute); a part of another project that isn't running is started first."]
        let waitFor: [String: any Sendable] = ["type": "array", "items": ["type": "integer"] as [String: any Sendable],
                                               "description": "Ports that must accept connections before this part starts, such as a database or another project's server (up to a minute)."]
        let envSpec: [String: any Sendable] = ["type": "object", "additionalProperties": ["type": ["string", "null"]] as [String: any Sendable],
                                               "description": "Environment variables for this part only, such as {\"LOGTO_ENDPOINT\": \"http://localhost:3001\"}. They are added to the ones it has; null removes one. They override the project's .env for this part."]
        let trustCA: [String: any Sendable] = ["type": "boolean",
                                               "description": "Let this part's own server code trust Devtop's local HTTPS when it calls a local domain itself (an SSO issuer, a webhook), through its environment only: Node gets NODE_EXTRA_CA_CERTS; PHP gets PHP_INI_SCAN_DIR (and Herd's own variable) adding a Devtop .ini that points curl.cainfo and openssl.cafile at a bundle of the system's roots and Devtop's certificate authority; Python gets SSL_CERT_FILE and REQUESTS_CA_BUNDLE naming that bundle. php.ini and the project's files aren't changed. false takes it all off."]
        let watch: [String: any Sendable] = ["type": "boolean",
                                             "description": "Restart it whenever the code in its folder changes (vendor, node_modules, storage, logs and builds aside), while Devtop's window is open. For workers that load the code once, such as Laravel's queue:work or Horizon: a Laravel queue:listen part becomes queue:work, which is faster, and goes back to queue:listen when this is turned off."]
        let watchIgnore: [String: any Sendable] = ["type": "array", "items": ["type": "string"] as [String: any Sendable],
                                                   "description": "Extra folders to ignore when restarting on code changes, relative to this part's folder. Replaces the previous list. Use [] to clear it."]
        let partSpec: [String: any Sendable] = [
            "type": "object",
            "properties": [
                "name": ["type": "string", "description": "Short name, such as web, api or queue."],
                "folder": ["type": "string", "description": "Where it runs, relative to the project; leave out for the project's own folder."],
                "command": ["type": "string", "description": "What starts it, such as php artisan serve --port=8010."],
                "port": ["type": "integer", "description": "The port it listens on, if it is a server."],
                "health": ["type": "string", "description": "A path that answers once it is ready, such as /up."],
                "extra_ports": extraPorts, "after": after, "wait_for_port": waitFor, "env": envSpec, "trust_devtop_ca": trustCA,
                "restart_on_change": watch, "watch_ignore": watchIgnore,
            ] as [String: any Sendable],
            "required": ["name", "command"],
        ]
        // What one change to a part takes, at the top level of update_project or in each of its `parts`.
        let changeFields: [String: [String: any Sendable]] = [
            "command": ["type": "string", "description": "Its new command."] as [String: any Sendable],
            "port": ["type": "integer", "description": "Its new port. 0 means it has none to watch."] as [String: any Sendable],
            "part_folder": ["type": "string", "description": "Where it runs, relative to the project; \"\" for the project's own folder."] as [String: any Sendable],
            "health": ["type": "string", "description": "A path that answers once it is ready, such as /up; \"\" for none."] as [String: any Sendable],
            "extra_ports": extraPorts.merging(["description": "Its extra ports, replacing the ones it has; [] for none."]) { $1 },
            "after": after.merging(["description": "The parts it starts after, replacing the ones it has; [] for none. A part of this project by name, or of another saved project as project:part (the project as list_projects names it): that one is started first when it isn't running."]) { $1 },
            "wait_for_port": waitFor.merging(["description": "Ports it waits for before starting, replacing the ones it has; [] for none."]) { $1 },
            "env": envSpec, "trust_devtop_ca": trustCA, "restart_on_change": watch, "watch_ignore": watchIgnore,
            "remove": ["type": "boolean", "description": "Remove this part. A running part is refused unless stop is true."] as [String: any Sendable],
            "stop": ["type": "boolean", "description": "With remove: stop the part first when it is running (as stop_project does), wait until it has exited, then remove it."] as [String: any Sendable],
        ]
        let partName: [String: any Sendable] = ["type": "string", "description": "The part to change, add or remove."]
        var entry = changeFields; entry["part"] = partName
        var updateFields = changeFields
        updateFields["project"] = project; updateFields["folder"] = folder; updateFields["part"] = partName
        updateFields["parts"] = ["type": "array",
                                 "items": ["type": "object", "properties": entry, "required": ["part"], "additionalProperties": false] as [String: any Sendable],
                                 "description": "Several changes at once, instead of part and its fields: each names its part and takes the same fields. Applied in order and saved as one change; if one can't be made, nothing is saved."]
        updateFields["auto_start"] = ["type": "boolean", "description": "Start the project when the developer logs in."]
        updateFields["auto_restart"] = ["type": "boolean", "description": "Start a part again when it crashes."]
        return [
            // The window notices the saved list changed within a few seconds, and at once when asked to start a project it hasn't read yet.
            MCPTool("add_project", "Save a project folder in Devtop so it can be started, stopped and watched with the other tools. Leave out parts and Devtop works them out the way its Add Project window does (Laravel, Next.js, Vite, Django, Rails, Go, Procfiles, monorepos with an app per folder, a queue worker when the app uses a queue), with ports from the developer's port registry. Check the parts it answers with, and change any with update_project.",
                    changes: true, properties: [
                        "path": ["type": "string", "description": "The project's folder (absolute, or starting with ~)."],
                        "parts": ["type": "array", "items": partSpec, "description": "What to run, when you know better than Devtop's guess."],
                        "auto_start": ["type": "boolean", "description": "Start it when the developer logs in."],
                        "domain": ["type": "string", "description": "The name its suggested local domains end in, such as id.shop.test (the front end gets it, the API api.id.shop.test). Leave out to use the folder's name."],
                    ], required: ["path"]) { a in
                try addProject(a, env)
            },
            MCPTool("update_project", "Change parts of a saved project, add parts, or remove them: a part's command, port, folder, health path, start order or its own environment variables. Name an existing part to change it, a new name with a command to add it. For one part give its fields at the top level; for several, give parts: a list of changes applied in order and saved together (if any of them can't be made, none is). Restart the project afterwards for a running part to use the change.",
                    changes: true, properties: updateFields) { a in
                try updateProject(a, env)
            },
            MCPTool("remove_project", "Take a project off Devtop's list. Its folder, files and databases are left alone. Stop it first if it is running.",
                    changes: true, properties: ["project": project, "folder": folder]) { a in
                try removeProject(a, env)
            },
        ]
    }

    static func projectPath(_ raw: String) throws -> String {
        let path = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath().path
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &dir), dir.boolValue else { throw ToolFailure("There's no folder at \(path).") }
        guard path != NSHomeDirectory(), path != "/" else { throw ToolFailure("Give the project's own folder, not \(path).") }
        return path
    }

    static func addProject(_ a: [String: Any], _ env: Env) throws -> String {
        guard let raw = a.string("path") else { throw ToolFailure("Give the project's folder as path.") }
        let root = try projectPath(raw)
        let saved = env.stacks()
        if let s = saved.first(where: { $0.root == root }) {
            throw ToolFailure("\(s.name) is already saved:\n" + describe(s) + "\nChange a part with update_project.")
        }
        if let outer = saved.first(where: { root.hasPrefix($0.root + "/") }) {
            throw ToolFailure("\(root) is inside \(outer.name), which is already saved. Add a part to it with update_project instead.")
        }
        let procs = env.procs()
        let others = SavedPorts.others(saved, besides: root)
        let own = procs.filter { $0.projectRoot == root || $0.cwd == root || $0.cwd.hasPrefix(root + "/") }
            .flatMap { $0.listeners.map(\.port) }.filter(AgentSession.served)
        let listening = Set(procs.flatMap { $0.listeners.map(\.port) }).subtracting(own)
        var parts: [StackPart]
        var guessed = false
        if let given = a["parts"] as? [[String: Any]], !given.isEmpty {
            parts = try given.map { try part(from: $0, root: root) }
        } else {
            parts = StackSuggest.parts(root: root, registry: env.registry(), taken: others.union(listening), own: Array(Set(own)))
            guessed = true
        }
        guard !parts.isEmpty else {
            throw ToolFailure("Devtop can't tell what runs in \(root): no package.json dev script, artisan, manage.py, Procfile or compose file. Give the parts yourself.")
        }
        try check(parts, root: root, others: others, registry: env.registry(), stacks: saved)
        var st = Stack(root: root, parts: parts)
        spell(&st, among: saved)
        if a["auto_start"] != nil { st.autoStart = a.bool("auto_start") ? true : nil }
        StackFile.update { $0.removeAll { $0.root == root }; $0.append(st) }
        var reply = "Saved \(st.name) in Devtop\(guessed ? ", with the parts it found" : ""):\n" + describe(st)
        let busy = parts.flatMap(\.ports).filter { listening.contains($0) }
        if !busy.isEmpty { reply += "\nSomething else is listening on " + busy.map { ":\($0)" }.joined(separator: " ") + " now; port_owner says what." }
        if guessed { reply += "\nIf a command or port is wrong, change it with update_project. Start it with start_project." }
        // A monorepo whose root script starts every app (turbo, nx, concurrently): one part per app was chosen.
        if guessed, parts.contains(where: { !$0.folder.isEmpty }), let s = StackSuggest.script(root, "dev"), StackSuggest.orchestrates(s) {
            reply += "\nThe root's dev script (\(s)) starts every app at once. Devtop gave each app its own part so each is watched, logged and "
                + "restarted on its own; to run the root script as one part instead, give parts yourself: [{name: dev, command: \(StackSuggest.runner(root)) run dev}]."
        }
        var base: String? = nil
        if let d = a.string("domain") {
            let n = DomainName.normalize(d)
            base = n.hasSuffix(".test") ? String(n.dropLast(5)) : n.contains(".") ? nil : n
            if base == nil { reply += "\n\(d) doesn't end in .test, so the suggestions below use the folder's name." }
        }
        let names = domainSuggestions(st, taken: Set(env.routes().map(\.domain)), base: base)
        if !names.isEmpty {
            reply += "\nLocal domains it could have, as Devtop's Domains screen offers (ask the developer first; sign-in callbacks, CORS and "
                + "APP_URL-style settings that name localhost would need the domain too):\n"
                + names.map { "  add_domain domain=\($0.name) project=\(st.name) part=\($0.part)" }.joined(separator: "\n")
        }
        return reply
    }

    /// The fields one change to a part takes, at the top level of update_project or in each entry of `parts`.
    static let changeKeys: Set<String> = ["part", "command", "port", "part_folder", "health", "extra_ports", "after", "wait_for_port",
                                          "env", "trust_devtop_ca", "restart_on_change", "watch_ignore", "remove", "stop"]

    static func updateProject(_ a: [String: Any], _ env: Env) throws -> String {
        var st = try stack(a, env)
        let changes: [[String: Any]]
        if let raw = a["parts"], !(raw is NSNull) {
            guard let list = raw as? [Any], let dicts = list as? [[String: Any]], !dicts.isEmpty else {
                throw ToolFailure("Give parts as a list of changes, such as [{\"part\": \"web\", \"after\": [\"api\"]}, {\"part\": \"queue\", \"after\": [\"api\"]}].")
            }
            let top = changeKeys.filter { a[$0] != nil }.sorted()
            if !top.isEmpty { throw ToolFailure("Give either parts or one part's fields, not both: move \(top.joined(separator: ", ")) into parts. Nothing was saved.") }
            for (i, d) in dicts.enumerated() {
                let unknown = d.keys.filter { !changeKeys.contains($0) }.sorted()
                if !unknown.isEmpty {
                    throw ToolFailure("Change \(i + 1) in parts has \(unknown.joined(separator: ", ")), which a part doesn't take, so nothing was saved. Each change takes: \(changeKeys.sorted().joined(separator: ", ")).")
                }
            }
            changes = dicts
        } else if a["part"] != nil {
            changes = [a.filter { changeKeys.contains($0.key) }]
        } else if a["auto_start"] != nil || a["auto_restart"] != nil {
            changes = []
        } else {
            throw ToolFailure("Name the part to change, add or remove (part), or give several changes as parts.")
        }
        let running = env.running()
        var lines: [String] = [], stopping: [String] = [], removed: [String] = []
        for (i, c) in changes.enumerated() {
            do { lines.append(try change(c, in: &st, running: running, stopping: &stopping, removed: &removed)) }
            catch let f as ToolFailure where changes.count > 1 {
                let m = f.message.trimmingCharacters(in: .whitespacesAndNewlines)
                throw ToolFailure("Change \(i + 1) (\(c.string("part") ?? "no part named")): \(m)\(m.hasSuffix(".") ? "" : ".") Nothing was saved.")
            }
        }
        if a["auto_start"] != nil { st.autoStart = a.bool("auto_start") ? true : nil }
        if a["auto_restart"] != nil { st.autoRestart = a.bool("auto_restart") ? true : nil }
        if changes.isEmpty { lines.append("Changed \(st.name).") }
        guard !st.parts.isEmpty else { throw ToolFailure("That would leave \(st.name) with nothing to run. Remove the project with remove_project instead.") }
        let saved0 = env.stacks()
        let registry = env.registry()
        // A locked port is written down somewhere else (a sign-in provider, say): the part keeps it.
        if let was = saved0.first(where: { $0.root == st.root }), let fixed = registry?.locked {
            for p in was.parts {
                guard let now = st.parts.first(where: { $0.name == p.name }), let lost = p.ports.first(where: { fixed.contains($0) && !now.ports.contains($0) }) else { continue }
                throw ToolFailure(":\(lost) is locked for \(st.name) \(p.name), so it can't be changed here. Ask the developer: they can unlock it in Devtop, on Servers under Port registry.")
            }
        }
        try check(st.parts, root: st.root, others: SavedPorts.others(saved0, besides: st.root), registry: registry, stacks: saved0)
        spell(&st, among: saved0)
        // Everything checked: now stop the parts to remove that are running, the way stop_project does.
        var stopped: [String] = []
        for name in stopping {
            let answer = try control("stop", ["project": st.root, "part": name], env)
            if env.running().contains(where: { $0.root == st.root && $0.part == name }) {
                throw ToolFailure(answer + "\nSo \(name) wasn't removed, and nothing was saved.")
            }
            stopped.append(answer)
        }
        // Parts gone for good (not added again later in the same call): other projects no longer start after them.
        let gone = removed.filter { n in !st.parts.contains { $0.name.lowercased() == n.lowercased() } }
        let final = st
        var unlinked: [String] = []
        StackFile.update { all in
            if !gone.isEmpty { unlinked = unlink(root: final.root, parts: gone, in: &all) }
            if let j = all.firstIndex(where: { $0.root == final.root }) { all[j] = final }
        }
        let ca = changes.filter { $0["trust_devtop_ca"] != nil }.compactMap { c in
            c.string("part").flatMap { n in st.parts.first { $0.name.lowercased() == n.lowercased() } }.flatMap(caNote)
        }
        let isRunning = env.running().contains { $0.root == st.root }
        return (stopped + lines).joined(separator: "\n") + "\n" + describe(st) + ca.map { "\n" + $0 }.joined()
            + unlinked.map { "\n" + $0 }.joined() + (isRunning ? "\nIt is running: restart_project to use the change." : "")
    }

    /// One change to a part of `st`: changes, adds or removes it. A running part to remove is noted in `stopping`
    /// when the change says stop, and refused otherwise.
    static func change(_ a: [String: Any], in st: inout Stack, running: [StackRunner.Started], stopping: inout [String], removed: inout [String]) throws -> String {
        guard let name = a.string("part") else { throw ToolFailure("Name the part to change, add or remove.") }
        let i = st.parts.firstIndex { $0.name.lowercased() == name.lowercased() }
        if a.bool("remove") {
            guard let i else { throw ToolFailure("\(st.name) has no part called \(name). Parts: \(st.parts.map(\.name).joined(separator: ", "))") }
            let real = st.parts[i].name
            if running.contains(where: { $0.root == st.root && $0.part == real }) {
                guard a.bool("stop") else { throw ToolFailure("\(real) is running. Stop it with stop_project first, or pass stop: true with remove to stop it and then remove it.") }
                if !stopping.contains(real) { stopping.append(real) }
            }
            st.parts.remove(at: i)
            // Parts that started after it no longer wait for it.
            for j in st.parts.indices {
                st.parts[j].after = st.parts[j].after?.filter { $0.lowercased() != real.lowercased() }
                if st.parts[j].after?.isEmpty == true { st.parts[j].after = nil }
            }
            removed.append(real)
            return "Removed \(real) from \(st.name)."
        }
        if a.bool("stop") { throw ToolFailure("stop goes with remove: true. To stop \(name) and keep it, use stop_project.") }
        if let i {
            var p = st.parts[i]
            if let c = a.string("command") { p.command = c }
            if let port = a.int("port") { p = try port == 0 ? { var q = p; q.port = nil; return q }() : p.withPort(try validPort(port)) }
            if let f = a["part_folder"] as? String { p.folder = try relative(f, root: st.root) }
            if let h = a["health"] as? String { p.health = h.isEmpty ? nil : (h.hasPrefix("/") ? h : "/" + h) }
            try lists(a, into: &p, root: st.root)
            st.parts[i] = p
            return "Changed \(st.name) · \(p.name)."
        }
        guard let command = a.string("command") else { throw ToolFailure("\(st.name) has no part called \(name). Give a command to add it, or pick one of: \(st.parts.map(\.name).joined(separator: ", "))") }
        var spec: [String: Any] = ["name": name, "command": command]
        spec["port"] = a["port"]; spec["folder"] = a["part_folder"]; spec["health"] = a["health"]
        spec["extra_ports"] = a["extra_ports"]; spec["after"] = a["after"]; spec["wait_for_port"] = a["wait_for_port"]
        spec["env"] = a["env"]; spec["trust_devtop_ca"] = a["trust_devtop_ca"]; spec["restart_on_change"] = a["restart_on_change"]
        spec["watch_ignore"] = a["watch_ignore"]
        st.parts.append(try part(from: spec, root: st.root))
        return "Added \(name) to \(st.name)."
    }

    /// Takes parts of the project at `root` (all of them when `parts` is nil) out of other projects' `after` lists, and
    /// says which no longer start after them.
    static func unlink(root: String, parts: [String]?, in all: inout [Stack]) -> [String] {
        let deps = StartOrder.dependents(of: root, parts: parts, stacks: all)
        var out: [String] = []
        for d in deps {
            guard let s = all.firstIndex(where: { $0.root == d.node.root }), let p = all[s].parts.firstIndex(where: { $0.name == d.node.part.name }) else { continue }
            let left = (all[s].parts[p].after ?? []).filter { $0 != d.name }
            all[s].parts[p].after = left.isEmpty ? nil : left
            out.append("\(d.node.label) no longer starts after \(d.on.label).")
        }
        return out
    }

    /// Writes names of other projects' parts the way they are saved: "orchard:auth", in the project's and part's own case.
    static func spell(_ st: inout Stack, among stacks: [Stack]) {
        let all = stacks.filter { $0.root != st.root } + [st]
        for i in st.parts.indices {
            st.parts[i].after = st.parts[i].after?.map { a in
                guard StartOrder.isReference(a), case .success(let n) = StartOrder.resolve(a, from: st.root, stacks: all) else { return a }
                return StartOrder.spelled(n, stacks: all)
            }
        }
    }

    static func removeProject(_ a: [String: Any], _ env: Env) throws -> String {
        let st = try stack(a, env)
        if env.running().contains(where: { $0.root == st.root }) { throw ToolFailure("\(st.name) is running. Stop it with stop_project first.") }
        var unlinked: [String] = []
        StackFile.update { all in
            unlinked = unlink(root: st.root, parts: nil, in: &all)
            all.removeAll { $0.root == st.root }
        }
        return "Took \(st.name) off Devtop's list. Its folder and files are unchanged; add_project saves it again." + unlinked.map { "\n" + $0 }.joined()
    }

    // MARK: - Helpers

    /// The names the Domains screen suggests: the front end gets name.test, an API api.name.test, anything else
    /// <part>.name.test. Parts without a port get none.
    static func domainSuggestions(_ st: Stack, taken: Set<String>, base given: String? = nil) -> [(part: String, name: String)] {
        let base = given ?? String(DomainName.suggestion(st.root).dropLast(5))
        func api(_ p: StackPart) -> Bool {
            let c = p.command.lowercased()
            return ["artisan serve", "artisan octane", "manage.py", "rails server", "go run", "uvicorn", "flask", "fastapi"].contains(where: c.contains)
                || ["api", "backend", "server"].contains { p.name.lowercased().contains($0) }
        }
        let served = st.parts.filter { $0.port != nil && !$0.name.lowercased().contains("reverb") && !$0.command.contains("reverb:start") }
        let ordered = served.sorted { (api($0) ? 1 : 0, $0.port!) < (api($1) ? 1 : 0, $1.port!) }
        var used = taken, out: [(String, String)] = []
        for (i, p) in ordered.enumerated() {
            let role = api(p) ? "api" : p.name
            var name = (i == 0 ? "" : role + ".") + base + ".test"
            if used.contains(name) { name = role + "." + base + ".test" }
            if used.contains(name) { continue }
            used.insert(name); out.append((p.name, name))
        }
        return out
    }

    static func part(from d: [String: Any], root: String) throws -> StackPart {
        guard let name = d.string("name"), let command = d.string("command") else { throw ToolFailure("Each part needs a name and a command.") }
        guard name.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$", options: .regularExpression) != nil else {
            throw ToolFailure("\(name) can't be a part's name: use letters, digits, dots, dashes or underscores.")
        }
        var p = StackPart(name: name, folder: try relative((d["folder"] as? String) ?? "", root: root), command: command,
                          port: try d.int("port").flatMap { $0 == 0 ? nil : try validPort($0) })
        if let h = d.string("health") { p.health = h.hasPrefix("/") ? h : "/" + h }
        try lists(d, into: &p, root: root)
        return p
    }

    /// extra_ports, after, wait_for_port and watch_ignore, when given: each replaces what the part had; an empty list clears it.
    static func lists(_ d: [String: Any], into p: inout StackPart, root: String? = nil) throws {
        func ints(_ key: String) throws -> [UInt16]? {
            guard let raw = d[key], !(raw is NSNull) else { return nil }
            guard let list = raw as? [Any] else { throw ToolFailure("Give \(key) as a list of port numbers, such as [3002].") }
            return try list.map { v in
                guard let n = (v as? NSNumber)?.intValue ?? (v as? String).flatMap({ Int($0) }) else { throw ToolFailure("\(v) in \(key) isn't a port number.") }
                return try validPort(n)
            }
        }
        if let e = try ints("extra_ports") { var seen = Set<UInt16>(); let kept = e.filter { $0 != p.port && seen.insert($0).inserted }; p.extraPorts = kept.isEmpty ? nil : kept }
        if let w = try ints("wait_for_port") { p.waitFor = w.isEmpty ? nil : w }
        if let raw = d["watch_ignore"], !(raw is NSNull) {
            guard let list = raw as? [String] else { throw ToolFailure("Give watch_ignore as a list of folders.") }
            let folders = try list.map { folder in
                let parts = folder.split(separator: "/").filter { $0 != "." }
                guard !folder.hasPrefix("/"), !parts.isEmpty, !parts.contains("..") else {
                    throw ToolFailure("Give watch_ignore folders relative to the part's folder.")
                }
                return parts.joined(separator: "/")
            }
            p.watchIgnore = folders.isEmpty ? nil : folders
        }
        if let raw = d["restart_on_change"], !(raw is NSNull) {
            guard let on = (raw as? NSNumber)?.boolValue else { throw ToolFailure("Give restart_on_change as true or false.") }
            p.watch = on ? true : nil
            // A command given in the same change is used as it is.
            if d["command"] == nil { p.command = LaravelJobs.watched(p.command, on) }
        }
        if let raw = d["env"], !(raw is NSNull) {
            guard let map = raw as? [String: Any] else { throw ToolFailure("Give env as an object of names and values, such as {\"API_URL\": \"http://localhost:8010\"}.") }
            var env = p.env ?? [:]
            for (k, v) in map {
                guard k.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil else { throw ToolFailure("\(k) can't be an environment variable's name.") }
                if v is NSNull { env[k] = nil }
                else if let t = v as? String { env[k] = t }
                else if let n = v as? NSNumber { env[k] = n.stringValue }
                else { throw ToolFailure("Give \(k)'s value as text.") }
            }
            p.env = env.isEmpty ? nil : env
        }
        if let raw = d["trust_devtop_ca"], !(raw is NSNull) {
            var env = p.env ?? [:]
            DevtopTrust.remove(from: &env)
            if d.bool("trust_devtop_ca") {
                let runtimes = DevtopTrust.runtimes(command: p.command, folder: root.map { p.folder.isEmpty ? $0 : $0 + "/" + p.folder })
                if runtimes.contains(where: { $0 != .node }) {
                    do { try DevtopTrust.refresh() } catch { throw ToolFailure("Couldn't write Devtop's certificate bundle: \(error.localizedDescription)") }
                }
                env.merge(DevtopTrust.environment(runtimes)) { $1 }
            }
            p.env = env.isEmpty ? nil : env
        }
        if let raw = d["after"], !(raw is NSNull) {
            guard let list = raw as? [Any], list.allSatisfy({ $0 is String }) else { throw ToolFailure("Give after as a list of part names, such as [\"logto\"].") }
            let names = (list as! [String]).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            p.after = names.isEmpty ? nil : names
        }
    }

    static func validPort(_ n: Int) throws -> UInt16 {
        guard (1024...65535).contains(n) else { throw ToolFailure("\(n) isn't a port a project can use: pick one from 1024 to 65535 (free_port finds one).") }
        return UInt16(n)
    }

    /// A folder inside the project, as the path relative to it.
    static func relative(_ f: String, root: String) throws -> String {
        let t = f.trimmingCharacters(in: CharacterSet(charactersIn: " /"))
        if t.isEmpty || t == "." { return "" }
        let full = f.hasPrefix("/") || f.hasPrefix("~") ? URL(fileURLWithPath: (f as NSString).expandingTildeInPath).standardizedFileURL.path
            : URL(fileURLWithPath: root + "/" + t).standardizedFileURL.path
        guard full.hasPrefix(root + "/") else { throw ToolFailure("\(f) isn't inside \(root).") }
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: full, isDirectory: &dir), dir.boolValue else { throw ToolFailure("There's no folder \(f) in \(root).") }
        return String(full.dropFirst(root.count + 1))
    }

    static func check(_ parts: [StackPart], root: String, others: Set<UInt16>, registry: PortRegistry? = nil, stacks: [Stack] = []) throws {
        // The developer's port registry gives each port to a project (by its folder or an enclosing one); a shared
        // service's port (MySQL, Redis) belongs to no project and can't be a part's either.
        let owners = Set(([(root as NSString).lastPathComponent] + (root as NSString).pathComponents.dropLast().suffix(2)).map { $0.lowercased() })
        for p in parts {
            for port in p.ports {
                guard let entries = registry?.entries[port], !entries.isEmpty else { continue }
                if !entries.contains(where: { e in e.projects.contains { owners.contains($0.lowercased()) } }) {
                    throw ToolFailure(":\(port) is given to \(registry?.owner(port) ?? "another project") in the developer's port registry. Use one of this project's ports, or free_port for a new one\(registry?.own == true ? "" : " (and add it to the registry)").")
                }
            }
        }
        var names = Set<String>()
        for p in parts where !names.insert(p.name.lowercased()).inserted { throw ToolFailure("Two parts are called \(p.name).") }
        let ports = parts.flatMap(\.ports)
        if Set(ports).count != ports.count { throw ToolFailure("Two parts use the same port.") }
        if let taken = ports.first(where: others.contains) { throw ToolFailure("Another saved project starts on :\(taken). Pick another port (free_port finds one).") }
        if let bad = ports.first(where: { [5000, 7000].contains($0) }) { throw ToolFailure(":\(bad) belongs to macOS (AirPlay Receiver). Pick another port.") }
        if let why = StartOrder.problem(Stack(root: root, parts: parts), among: stacks) { throw ToolFailure(why) }
    }

    /// " · starts after logto · waits for :5432", or "".
    static func order(_ p: StackPart) -> String {
        (p.after.map { " · starts after " + $0.joined(separator: ", ") } ?? "") + (p.waitFor.map { " · waits for " + $0.map { ":\($0)" }.joined(separator: " ") } ?? "")
    }

    /// Its own environment, names only (values can be secrets), and whether it trusts Devtop's certificates.
    static func envNote(_ p: StackPart) -> String {
        guard let env = p.env, !env.isEmpty else { return "" }
        let trusts = DevtopTrust.trusted(env)
        let names = env.filter { !DevtopTrust.isOurs($0.key, $0.value) }.keys.sorted()
        let how = trusts.map { $0 == .php ? "PHP" : $0 == .node ? "Node" : "Python" }.joined(separator: ", ")
        return (names.isEmpty ? "" : " · sets " + names.joined(separator: ", ")) + (trusts.isEmpty ? "" : " · trusts Devtop's HTTPS (\(how))")
    }

    /// What trust_devtop_ca set for a part, per runtime, and what it can't do.
    static func caNote(_ p: StackPart) -> String? {
        let trusts = DevtopTrust.trusted(p.env)
        guard !trusts.isEmpty else { return nil }
        var lines = ["\(p.name) trusts Devtop's local HTTPS through its environment (php.ini and the project's files aren't changed):"]
        if trusts.contains(.node) { lines.append("  Node: NODE_EXTRA_CA_CERTS names Devtop's certificate authority, \(LocalDomainsConfig.caCertificate).") }
        if trusts.contains(.php) {
            lines.append("  PHP: PHP_INI_SCAN_DIR adds \(DevtopTrust.phpFolder) after PHP's own scan folder; its .ini points curl.cainfo and openssl.cafile at \(DevtopTrust.bundle) (the system's roots and Devtop's authority). "
                         + "Herd's PHP ignores PHP_INI_SCAN_DIR, so when the part starts it also gets HERD_PHP_<version>_INI_SCAN_DIR: Herd's own folder, then Devtop's. An HTTP client given its own CA file (Guzzle's verify option) still uses that one.")
        }
        if trusts.contains(.python) { lines.append("  Python: SSL_CERT_FILE and REQUESTS_CA_BUNDLE name \(DevtopTrust.bundle).") }
        let c = p.command.lowercased()
        if !trusts.contains(.php), !trusts.contains(.python), ["rails", "bundle ", "ruby", "go run", "cargo", "dotnet", "java", "gradle", "mvn"].contains(where: c.contains) {
            lines.append("  \(p.name) doesn't look like Node, PHP or Python, so these won't help it: give its HTTP client \(DevtopTrust.bundle) (the system's roots and Devtop's authority).")
        }
        if !FileManager.default.fileExists(atPath: LocalDomainsConfig.caCertificate) {
            lines.append("  Devtop's local domains aren't set up yet, so there's no certificate authority to trust until the developer sets them up in Devtop › Domains; the bundle picks it up then.")
        }
        return lines.joined(separator: "\n")
    }

    static func describe(_ st: Stack) -> String {
        st.parts.map { p in
            "  • \(p.name)" + (p.ports.isEmpty ? "" : " " + p.ports.map { ":\($0)" }.joined(separator: " ")) + " · " + (p.folder.isEmpty ? "" : p.folder + ": ") + p.command
                + (p.health.map { " · ready when \($0) answers" } ?? "") + order(p) + envNote(p)
        }.joined(separator: "\n") + (st.autoStart == true ? "\n  Starts when the developer logs in." : "")
    }

}

extension StackPart {
    /// The same part on a new port, its command changed to match where it names the old one.
    func withPort(_ new: UInt16) -> StackPart { port == nil ? { var p = self; p.port = new; return p }() : moved(to: new) }
}
