import Foundation

extension DevtopTools {
    /// Smoke checks: a project's own list of addresses and the answers they should give, kept in Devtop (never in the
    /// project's files) and checked by smoke_project and project_health.
    static func smokeTools(_ env: Env) -> [MCPTool] {
        let project: [String: any Sendable] = ["type": "string", "description": "The project's folder name, such as shop. Leave out to use the project the folder below is in."]
        let folder: [String: any Sendable] = ["type": "string", "description": "The folder you are working in; Devtop picks the project it belongs to."]
        return [
            MCPTool("set_smoke", "Save a project's smoke checks in Devtop: addresses it should answer while it runs, each with the answer expected: a status (200), a class (2xx, 3xx) or \"redirect to <prefix>\" (a path such as /login, or host and path). smoke_project runs them, and project_health does while the project runs. The list replaces the saved one; an empty list removes them. Nothing is written to the project's own files.",
                    changes: true, properties: ["project": project, "folder": folder,
                                                "checks": ["type": "array", "description": "The checks, such as [{\"url\": \"https://shop.test/\", \"expect\": \"2xx\"}, {\"url\": \"https://shop.test/admin\", \"expect\": \"redirect to /login\"}].",
                                                           "items": ["type": "object", "properties": ["url": ["type": "string"], "expect": ["type": "string"]], "required": ["url", "expect"]]]],
                    required: ["checks"]) { a in
                try setSmoke(a, env)
            },
            MCPTool("smoke_project", "Run a project's smoke checks (saved with set_smoke) now: each address is asked once, without following redirects (HTTPS on Devtop's local domains trusts Devtop's certificate authority), with a ✓ or ✗ line giving the status and where a redirect points.",
                    properties: ["project": project, "folder": folder]) { a in
                try smokeProject(a, env)
            },
        ]
    }

    static func setSmoke(_ a: [String: Any], _ env: Env) throws -> String {
        let st = try stack(a, env)
        guard let raw = a["checks"] as? [Any] else { throw ToolFailure("Give `checks`, a list of {url, expect}; an empty list removes them.") }
        var checks: [SmokeCheck] = [], problems: [String] = []
        for (i, item) in raw.enumerated() {
            guard let o = item as? [String: Any], let url = o.string("url") else { problems.append("Item \(i + 1): give {\"url\": …, \"expect\": …}."); continue }
            let expect = o.string("expect") ?? o.int("expect").map(String.init) ?? ""
            let c = SmokeCheck(url: url.trimmingCharacters(in: .whitespaces), expect: expect.trimmingCharacters(in: .whitespaces))
            if let p = Smoke.problem(c) { problems.append("Item \(i + 1): \(p)") } else { checks.append(c) }
        }
        if !problems.isEmpty { throw ToolFailure("Nothing was saved. " + problems.joined(separator: " ")) }
        var found = false
        StackFile.update { all in
            guard let j = all.firstIndex(where: { $0.root == st.root }) else { return }
            all[j].smoke = checks.isEmpty ? nil : checks
            found = true
        }
        if !found { throw ToolFailure("\(st.name) isn't in Devtop's saved projects any more; save it with add_project first.") }
        if checks.isEmpty { return "Removed \(st.name)'s smoke checks." }
        return "Saved \(checks.count) smoke check\(checks.count == 1 ? "" : "s") for \(st.name):\n" + checks.map { "  \($0.url) → \(Smoke.Expect.parse($0.expect)!.text)" }.joined(separator: "\n")
            + "\nRun them with smoke_project; project_health runs them while \(st.name) is running."
    }

    static func smokeProject(_ a: [String: Any], _ env: Env) throws -> String {
        let st = try stack(a, env)
        guard let checks = st.smoke, !checks.isEmpty else { return "\(st.name) has no smoke checks yet. Save some with set_smoke, such as {\"url\": \"https://\(st.name.lowercased()).test/\", \"expect\": \"2xx\"}." }
        let results = Smoke.run(checks, routes: env.routes())
        let bad = results.filter { !$0.ok }.count
        var out = bad == 0 ? "\(st.name): all \(results.count) smoke checks pass." : "\(st.name): \(bad) of \(results.count) smoke checks fail."
        if bad > 0, !projectRunning(st, env) { out += " \(st.name) doesn't look like it's running; start_project starts it." }
        return out + "\n" + results.map(\.line).joined(separator: "\n")
    }

    /// Whether any part of the project is up: a saved port that answers, or a part Devtop started.
    static func projectRunning(_ st: Stack, _ env: Env) -> Bool {
        env.running().contains { $0.root == st.root } || st.parts.contains { $0.port.map(env.connects) ?? false }
    }

    /// The saved smoke checks as health checks, run only while the project is running.
    static func smokeHealthChecks(_ st: Stack?, _ env: Env) -> [ProjectHealth.Check] {
        guard let st, let checks = st.smoke, !checks.isEmpty, projectRunning(st, env) else { return [] }
        return Smoke.run(checks, routes: env.routes()).enumerated().map { i, r in
            ProjectHealth.Check(id: "smoke-\(i)", title: "Smoke \(r.check.url)", detail: r.summary, ok: r.ok)
        }
    }
}
