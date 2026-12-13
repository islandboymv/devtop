import Engine
import Foundation
import SQLite3

/// Brings domains and projects over from LocalDock (whose features are now part of Devtop), once, if its database exists.
/// LocalDock's own files are left exactly as they were.
public enum LocalDockImport {
    public static var database = NSHomeDirectory() + "/Library/Application Support/LocalDock/localdock.db"
    static var marker: String { LocalDomainsConfig.directory + "/localdock-imported" }

    struct Row { var values: [String: String] }

    static func rows(_ db: OpaquePointer, _ sql: String) -> [Row] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [Row] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            var r: [String: String] = [:]
            for i in 0..<sqlite3_column_count(stmt) {
                let name = String(cString: sqlite3_column_name(stmt, i))
                if let t = sqlite3_column_text(stmt, i) { r[name] = String(cString: t) }
            }
            out.append(Row(values: r))
        }
        return out
    }

    static func json<T: Decodable>(_ s: String?, _ t: T.Type) -> T? { s.flatMap { try? JSONDecoder().decode(T.self, from: Data($0.utf8)) } }
    static func command(_ cmd: String, _ argsJSON: String?) -> String {
        ([cmd] + (json(argsJSON, [String].self) ?? [])).filter { !$0.isEmpty }.map(Shell.quote).joined(separator: " ")
    }
    static func tls(_ enabled: String?, _ mode: String?) -> TLSMode {
        guard enabled == "1" else { return .none }
        return mode == "custom_cert" ? .custom : .local
    }

    /// Imports once; returns how many domains and projects were added.
    @discardableResult
    public static func runOnce(into store: RouteStore, stacksFile: String = StackFile.path) -> (routes: Int, projects: Int) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: database), !fm.fileExists(atPath: marker) else { return (0, 0) }
        var db: OpaquePointer?
        guard sqlite3_open_v2(database, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else { return (0, 0) }
        defer { sqlite3_close(db) }
        let result = importAll(db, store: store, stacksFile: stacksFile)
        fm.createFile(atPath: marker, contents: Data("\(Date())\n".utf8), attributes: [.posixPermissions: 0o600])
        return result
    }

    static func importAll(_ db: OpaquePointer, store: RouteStore, stacksFile: String) -> (routes: Int, projects: Int) {
        let projects = rows(db, "SELECT * FROM projects")
        let envs = rows(db, "SELECT * FROM project_environments")
        let routes = rows(db, "SELECT * FROM routes")
        StackFile.path = stacksFile
        var stacks = StackFile.load()
        var newRoutes: [DomainRoute] = []
        var addedProjects = 0
        var portOwner: [UInt16: String] = [:]

        for p in projects {
            let v = p.values
            guard let root = v["path"], !root.isEmpty, let cmd = v["command"] else { continue }
            let port = v["port"].flatMap { UInt16($0) }
            let part = StackPart(name: "app", command: command(cmd, v["args_json"]), port: port, env: json(v["env_json"], [String: String].self))
            let environments = envs.filter { $0.values["project_id"] == v["id"] }.map { e -> StackEnvironment in
                let ev = e.values, name = ev["name"] ?? "Environment", lp = ev["port"].flatMap { UInt16($0) } ?? port ?? 0
                let https = tls(ev["ssl_enabled"], ev["ssl_mode"]) != .none
                if ev["kind"] == "kubernetes" {
                    return .kubernetes(name: name, context: ev["kube_context"], namespace: ev["kube_namespace"], resource: ev["kube_resource"] ?? "",
                                       localPort: ev["kube_local_port"].flatMap { UInt16($0) } ?? lp, remotePort: ev["kube_remote_port"].flatMap { UInt16($0) } ?? 80,
                                       domain: ev["domain"], https: https)
                }
                let folder = ev["path"].flatMap { $0.isEmpty || $0 == root ? nil : $0 }
                var c = command(ev["command"] ?? cmd, ev["args_json"])
                if let folder { c = "cd \(Shell.quote(folder)) && " + c }
                return StackEnvironment(name: name, parts: [StackPart(name: "app", command: c, port: lp, env: json(ev["env_json"], [String: String].self))],
                                        domain: ev["domain"], https: https)
            }
            if !stacks.contains(where: { $0.root == root }) {
                stacks.append(Stack(root: root, parts: [part], autoStart: v["auto_start"] == "1" ? true : nil, environments: environments.isEmpty ? nil : environments))
                addedProjects += 1
            }
            if let port { portOwner[port] = root }
            if let d = v["domain"], !d.isEmpty, let port {
                newRoutes.append(DomainRoute(domain: d, target: "http://127.0.0.1:\(port)", tls: tls(v["ssl_enabled"], v["ssl_mode"]),
                                             preserveHost: true, project: root, part: "app"))
            }
        }
        for r in routes {
            let v = r.values
            guard let d = v["domain"], let target = v["target"], !newRoutes.contains(where: { $0.domain == d }) else { continue }
            let paths = (json(v["path_routes_json"], [[String: String]].self) ?? []).compactMap { p -> PathRoute? in
                guard let pre = p["prefix"], let t = p["target"] else { return nil }
                return PathRoute(prefix: pre, target: t)
            }
            var route = DomainRoute(domain: d, target: target, paths: paths, enabled: v["enabled"] != "0", tls: tls(v["ssl_enabled"], v["ssl_mode"]),
                                    certPath: v["cert_path"].flatMap { $0.isEmpty ? nil : $0 }, keyPath: v["key_path"].flatMap { $0.isEmpty ? nil : $0 },
                                    preserveHost: v["preserve_host"] == "1", insecureUpstream: v["allow_insecure_upstream"] == "1")
            // Extra domains of a project point at its port.
            if let p = route.localPort, let root = portOwner[p] { route.project = root; route.part = "app"; route.enabled = true; route.preserveHost = true }
            newRoutes.append(route)
        }
        if addedProjects > 0 { StackFile.save(stacks) }
        return (store.merge(newRoutes), addedProjects)
    }
}
