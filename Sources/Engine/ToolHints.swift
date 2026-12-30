import Foundation

/// What tools/list tells apps about each tool beyond its name and description: a title people read, and
/// MCP's behaviour hints. A tool's `changes` gives the default (read only, or destructive); these correct it
/// where that is too coarse: starting a project or adding a domain changes things but destroys nothing.
public struct ToolHints: Sendable {
    public let title: String
    /// nil: from the tool's `changes`.
    public var readOnly: Bool?
    public var destructive: Bool?
    /// Calling it again with the same arguments changes nothing more. Only said of tools that change things.
    public var idempotent: Bool?
    /// Talks to services outside this Mac (GitHub, package audits).
    public var openWorld = false

    init(_ title: String, readOnly: Bool? = nil, destructive: Bool? = nil, idempotent: Bool? = nil, openWorld: Bool = false) {
        self.title = title; self.readOnly = readOnly; self.destructive = destructive; self.idempotent = idempotent; self.openWorld = openWorld
    }

    /// The annotations object for a tool, with `changes` as the fallback.
    public func annotations(changes: Bool) -> [String: Any] {
        let ro = readOnly ?? !changes
        var a: [String: Any] = ["title": title, "readOnlyHint": ro, "openWorldHint": openWorld]
        if !ro {
            a["destructiveHint"] = destructive ?? true
            if let idempotent { a["idempotentHint"] = idempotent }
        } else {
            a["destructiveHint"] = false
        }
        return a
    }

    public static func of(_ name: String) -> ToolHints? { table[name] }

    static let table: [String: ToolHints] = [
        // Projects
        "list_projects": .init("List projects"),
        "start_project": .init("Start a project", destructive: false, idempotent: true),
        "stop_project": .init("Stop a project", destructive: true, idempotent: true),
        "restart_project": .init("Restart a project", destructive: true, idempotent: false),
        "add_project": .init("Add a project", destructive: false, idempotent: false),
        "update_project": .init("Change a project's parts", destructive: true, idempotent: false),
        "remove_project": .init("Remove a project from Devtop", destructive: true, idempotent: true),
        "review_projects": .init("Find missing background parts"),
        "add_missing_parts": .init("Add missing background parts", destructive: false, idempotent: true),
        // Problems and logs
        "read_logs": .init("Read a project's logs"),
        "find_problems": .init("Find problems on this Mac"),
        "wait_for_problem": .init("Wait for a crash or error"),
        "project_health": .init("Check a project can run", openWorld: true),
        "read_dumps": .init("Read PHP dump() output"),
        // Ports
        "list_ports": .init("List listening ports"),
        "port_owner": .init("Who is using a port"),
        "free_port": .init("Find a free port"),
        "stop_port": .init("Stop the server on a port", destructive: true, idempotent: true),
        "port_registry": .init("Show the port registry"),
        "reserve_port": .init("Reserve a port", destructive: false),
        "release_port": .init("Release a reserved port", destructive: true, idempotent: true),
        // Domains and requests
        "list_domains": .init("List local domains"),
        "add_domain": .init("Add a local domain", destructive: false),
        "remove_domain": .init("Remove a local domain", destructive: true, idempotent: true),
        "test_domain": .init("Test a local domain"),
        "switch_to_domain": .init("Move settings to a local domain", destructive: true, idempotent: true),
        "recent_requests": .init("Recent requests to local domains"),
        // Mail
        "read_mail": .init("Read caught email"),
        "wait_for_mail": .init("Wait for an email"),
        "check_mail": .init("Check an email for mail apps"),
        "connect_mail": .init("Send a project's mail to Devtop", destructive: true, idempotent: true),
        // Env
        "check_env": .init("Check a project's .env"),
        "fill_env_from_example": .init("Fill .env from .env.example", destructive: false, idempotent: true),
        // Tests
        "run_tests": .init("Run a project's tests", readOnly: false, destructive: false, idempotent: false),
        "last_test_results": .init("Last test results"),
        "set_smoke": .init("Save smoke checks", destructive: true, idempotent: true),
        "smoke_project": .init("Run smoke checks"),
        // Background jobs and databases
        "list_jobs": .init("List background jobs"),
        "retry_failed_jobs": .init("Retry failed jobs", destructive: false, idempotent: false),
        "list_databases": .init("List a project's databases"),
        "query_database": .init("Query a database (read only)"),
        // Git and CI
        "save_checkpoint": .init("Save a git checkpoint", destructive: false, idempotent: false),
        "git_status": .init("Git status of a project"),
        "ci_status": .init("CI/CD status on GitHub", openWorld: true),
        "read_ci_log": .init("Read a CI run's log", openWorld: true),
    ]
}
