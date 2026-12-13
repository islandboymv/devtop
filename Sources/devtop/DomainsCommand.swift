import Engine
import Foundation

let domainsUsage = """
devtop domains [--json]                         your local domains
devtop domains add <domain> <port|url> [options] add one
    --http                 HTTP only (HTTPS from Devtop's authority is the default)
    --cert <file> --key <file>   your own certificate instead
    --project <folder> [--part <name>]   show it on that project's card
    --path /api=<url>      send a path elsewhere (repeat for more)
    --keep-host            send the domain as the Host header to a remote target
    --insecure             accept any certificate from an HTTPS target
devtop domains rm <domain>                      remove one
devtop domains on|off <domain>                  switch one on or off
devtop domains test <domain>                    check DNS, certificate, app and proxy
devtop domains log [domain]                     recent requests
devtop domains status                           what is set up, and what isn't
devtop domains setup                            set everything up (asks for your password)
devtop domains trust                            trust Devtop's certificate authority
devtop domains restart | stop                   control devtopd
devtop domains remove [--all]                   take local domains off this Mac
"""

func domainsCommand(_ a: [String]) -> Never {
    let c = DaemonClient()
    func flag(_ f: String) -> Bool { a.contains(f) }
    func value(_ f: String) -> String? { a.firstIndex(of: f).flatMap { a.indices.contains($0 + 1) ? a[$0 + 1] : nil } }
    func values(_ f: String) -> [String] { a.indices.filter { a[$0] == f && a.indices.contains($0 + 1) }.map { a[$0 + 1] } }
    func need<T>(_ work: () throws -> T) -> T {
        do { return try work() } catch { fail(error.localizedDescription) }
    }
    func find(_ name: String) -> DomainRoute {
        let n = DomainName.normalize(name)
        guard let r = need({ try c.routes() }).first(where: { $0.domain == n }) else { fail("There's no domain called \(n). See: devtop domains") }
        return r
    }
    let positional = a.dropFirst().filter { !$0.hasPrefix("--") && !["--cert", "--key", "--project", "--part", "--path"].contains(a[max(0, (a.firstIndex(of: $0) ?? 0) - 1)]) }

    switch a.first {
    case nil, "list", "--json":
        let routes = need { try c.routes() }
        let s = (try? c.status())?.settings ?? .load()
        let forwarded = (try? LocalDomainsHelper.status()).map { $0.aliased && $0.forwarding } ?? false
        if flag("--json") {
            let d = try! JSONEncoder.devtop.encode(routes)
            print(String(decoding: d, as: UTF8.self))
        } else if routes.isEmpty { print("No domains yet. Add one: devtop domains add shop.test 4000") }
        else {
            for r in routes {
                let up = r.localPort.map { SystemLookup.connects(host: "127.0.0.1", port: $0, timeout: 0.3) ? "answering" : "not running" } ?? "remote"
                print("\(r.domain)\t\(r.url(s, forwarded: forwarded))\t→ \(r.target)\t\(r.enabled ? up : "off")\(r.project.map { "\t\(($0 as NSString).lastPathComponent)" } ?? "")")
                for p in r.paths { print("    \(p.prefix) → \(p.target)") }
            }
        }
    case "add":
        guard positional.count >= 2 else { fail("Usage: devtop domains add shop.test 4000", 2) }
        let target = UInt16(positional[1]).map { "http://127.0.0.1:\($0)" } ?? positional[1]
        var r = DomainRoute(domain: positional[0], target: target, tls: flag("--http") ? .none : value("--cert") != nil ? .custom : .local,
                            certPath: value("--cert"), keyPath: value("--key"), preserveHost: flag("--keep-host"), insecureUpstream: flag("--insecure"))
        if let p = value("--project") {
            r.project = URL(fileURLWithPath: (p as NSString).expandingTildeInPath).standardizedFileURL.path
            r.part = value("--part") ?? StackFile.load().first { $0.root == r.project }?.parts.first { $0.port == r.localPort }?.name
        }
        r.paths = values("--path").compactMap { p in p.firstIndex(of: "=").map { PathRoute(prefix: String(p[..<$0]), target: String(p[p.index(after: $0)...])) } }
        let made = need { try c.add(r) }
        let s = (try? c.status())?.settings ?? .load()
        print("Added \(made.domain): \(made.url(s, forwarded: (try? LocalDomainsHelper.status())?.forwarding ?? false))")
    case "rm", "remove" where positional.count == 1:
        let r = find(positional[0]); need { try c.remove(r.id) }; print("Removed \(r.domain).")
    case "on", "off":
        guard let n = positional.first else { fail("Usage: devtop domains \(a[0]) shop.test", 2) }
        var r = find(n); r.enabled = a[0] == "on"; _ = need { try c.update(r) }; print("\(r.domain) is \(a[0]).")
    case "test":
        guard let n = positional.first else { fail("Usage: devtop domains test shop.test", 2) }
        let t = need { try c.test(n) }
        for k in t.checks {
            print("\(k.state == .ok ? "OK     " : k.state == .skipped ? "SKIPPED" : "FAILED ") \(k.name): \(k.message)")
            if k.state == .failed, let f = k.fix { print("        \(f)") }
        }
        exit(t.ok ? 0 : 1)
    case "log", "logs":
        for e in need({ try c.logs(limit: 100, domain: positional.first) }) {
            print("\(e.time.formatted(date: .omitted, time: .standard))  \(e.status)  \(e.method) \(e.domain)\(e.path)  \(e.millis) ms\(e.error.map { "  \($0)" } ?? "")")
        }
    case "status", "doctor":
        var bad = 0
        func line(_ ok: Bool?, _ title: String, _ detail: String) { print("\(ok == true ? "OK   " : ok == nil ? "CHECK" : "FAILED") \(title): \(detail)"); if ok != true { bad += 1 } }
        let st = try? c.status()
        line(st != nil, "devtopd", st.map { "\($0.version), PID \($0.pid), \($0.routes) domains" } ?? "not running (devtop domains setup)")
        let h = try? LocalDomainsHelper.status()
        line(h != nil, "Network helper", h.map { "version \($0.version)" } ?? "not installed (devtop domains setup)")
        if let h {
            line(h.aliased && h.forwarding, "Ports 80 and 443", h.aliased && h.forwarding ? "forwarded on \(h.state?.address ?? "")" : "not forwarded")
            line(h.conflicts.isEmpty ? true : nil, "Resolver files", h.conflicts.isEmpty ? "\(h.state?.resolvers.count ?? 0) names" : "left alone (another tool owns them): \(h.conflicts.joined(separator: ", "))")
        }
        let t = LocalDomainsInstaller.trusted()
        line(t, "HTTPS trust", t == nil ? "no certificate authority yet" : t! ? "trusted" : "not trusted (devtop domains trust)")
        exit(bad == 0 ? 0 : 1)
    case "setup":
        if !c.reachable {
            guard let bin = LocalDomainsInstaller.bundled("devtopd") else { fail("devtopd isn't next to this devtop. Use the one in Devtop.app/Contents/Helpers.") }
            print("Starting devtopd…")
            if let e = LocalDomainsInstaller.startService(binary: bin) { fail(e) }
        }
        if (try? LocalDomainsHelper.status())?.version ?? 0 < LocalDomainsHelper.version {
            guard let bin = LocalDomainsInstaller.bundled("devtop-helper") else { fail("devtop-helper isn't next to this devtop.") }
            if let e = LocalDomainsInstaller.installHelper(binary: bin, admin: LocalDomainsInstaller.sudo) { fail(e) }
        }
        try? c.reload()
        if LocalDomainsInstaller.trusted() != true, let e = LocalDomainsInstaller.trustWithSecurityTool() { fail(e) }
        print("Local domains are set up. Try: open https://\(LocalDomainsConfig.statusDomain)")
    case "trust":
        if let e = LocalDomainsInstaller.trustWithSecurityTool() { fail(e) }
        print("macOS trusts Devtop's certificate authority.")
    case "restart":
        if let e = LocalDomainsInstaller.restartService() { fail(e) }
        print("devtopd restarted.")
    case "stop":
        LocalDomainsInstaller.stopService(); print("devtopd stopped. Start it again with: devtop domains setup")
    case "remove", "uninstall":
        if let e = LocalDomainsInstaller.remove(everything: flag("--all"), admin: LocalDomainsInstaller.sudo) { fail(e) }
        print("Local domains are off this Mac.\(flag("--all") ? "" : " Your domains are kept for next time.") Remove trust in Keychain Access if you added it: \(LocalDomainsConfig.caName).")
    case "help", "-h", "--help": print(domainsUsage)
    default: fail(domainsUsage, 2)
    }
    exit(0)
}
