import AppKit
import Engine
import Security
import SwiftUI

/// One line in Domains › Setup: a check, what it found, and the button that fixes it.
struct SetupCheck: Identifiable, Equatable {
    enum State: Equatable { case ok, warning, failed }
    enum Fix: Equatable { case setUp, startService, installHelper, trust, none }
    let id: String
    let title: String
    let state: State
    let detail: String
    var fix: Fix = .none
}

/// Local domains as the app sees them: devtopd (the LaunchAgent that serves them), the root helper, certificate trust,
/// the domains themselves, and Setup's checks. Everything that blocks runs off the main thread.
@MainActor final class LocalDomainsStore: ObservableObject {
    enum Trust: Equatable { case trusted, notTrusted, noAuthority }

    @Published private(set) var status: DaemonStatus?
    @Published private(set) var routes: [DomainRoute] = []
    @Published private(set) var helper: HelperReply?
    @Published private(set) var trust: Trust = .noAuthority
    @Published private(set) var checks: [SetupCheck] = []
    @Published private(set) var logs: [AccessEntry] = []
    let savedRequests = SavedRequestStore()
    @Published private(set) var certificates: [CertificateInfo] = []
    @Published private(set) var loaded = false
    /// What is happening right now ("Setting up…"), shown on the screen.
    @Published var working: String?
    /// The last problem, shown until the next action.
    @Published var problem: String?
    @Published var test: DomainTest?
    @Published var settings = LocalDomainsSettings.load()

    nonisolated let client = DaemonClient()

    /// One request in full from devtopd, or a made-up one in demo mode.
    func exchange(_ e: AccessEntry) async -> Exchange? {
        if Demo.on { return Self.demoExchange(e) }
        guard let id = e.id else { return nil }
        let client = client
        return await Task.detached { try? client.exchange(id) }.value
    }
    nonisolated static func demoExchange(_ e: AccessEntry) -> Exchange {
        let post = e.method == "POST"
        let req: [[String]] = [["host", e.domain], ["user-agent", "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_0) Safari/605.1.15"], ["accept", "application/json"],
                               ["cookie", "session=8f2c…; theme=dark"]] + (post ? [["content-type", "application/json"]] : [])
        let res: [[String]] = [["content-type", "application/json; charset=utf-8"], ["cache-control", "no-store"], ["x-powered-by", "Next.js"]]
        let body = #"{"items":[{"id":1,"name":"Linen shirt","price":4900},{"id":2,"name":"Canvas tote","price":2500}],"total":2}"#
        return Exchange(entry: e, upstream: "http://127.0.0.1:4000", requestHeaders: req, responseHeaders: res,
                        requestBody: post ? .init(text: #"{"email":"test@example.com","remember":true}"#, bytes: 44, contentType: "application/json") : nil,
                        responseBody: e.status >= 500 ? nil : .init(text: body, bytes: body.utf8.count, contentType: "application/json"))
    }
    private var refreshing = false
    private var restartedForUpdate = false

    // MARK: Derived state

    var running: Bool { status != nil }
    /// devtopd's LaunchAgent is installed (it may still be starting).
    var installed: Bool { FileManager.default.fileExists(atPath: LocalDomainsConfig.agentPlist) || Demo.on }
    var helperInstalled: Bool { helper != nil || Demo.on }
    /// Clean addresses (no port) work: the alias is up and ports 80 and 443 are forwarded.
    var forwarded: Bool { Demo.on || (helper?.aliased == true && helper?.forwarding == true) }
    var ready: Bool { running && forwarded && trust == .trusted }
    func url(_ r: DomainRoute) -> String { r.url(settings, forwarded: forwarded) }
    func routes(for root: String) -> [DomainRoute] { routes.filter { $0.project == root } }
    /// A project's domains for one part of its stack: those saved with the part's name, and those added for the project
    /// without one (in Domains, or from a server card) that go to the part's port.
    func routes(for root: String, part: String, port: UInt16?) -> [DomainRoute] {
        routes.filter { r in
            guard r.project == root else { return false }
            if r.part == part { return true }
            return r.part == nil && port != nil && URL(string: r.target)?.port.map(UInt16.init) == port
        }
    }
    func project(_ r: DomainRoute) -> String? { r.project.map { ($0 as NSString).lastPathComponent } }

    /// devtopd's domains as `LocalDomain`s, so server cards and the domains sheet show them with the others.
    var asLocalDomains: [LocalDomain] {
        routes.filter(\.enabled).map { r in
            LocalDomain(name: r.sampleHost, via: .devtop, port: r.localPort, proxyPort: forwarded ? (r.secure ? 443 : 80) : (r.secure ? settings.httpsPort : settings.httpPort),
                        secure: r.secure, resolves: helperInstalled, ours: true)
        }
    }

    // MARK: Reading

    func refresh(logs wantLogs: Bool = false) {
        if Demo.on { demo(); return }
        guard !refreshing else { return }
        refreshing = true
        let client = client
        Task {
            let r = await Task.detached { () -> (DaemonStatus?, [DomainRoute], HelperReply?, Trust, [AccessEntry]?, [CertificateInfo]?) in
                let s = try? client.status()
                let routes = s == nil ? [] : (try? client.routes()) ?? []
                let h = LocalDomainsHelper.installed ? try? LocalDomainsHelper.status() : nil
                let t = Self.trustState()
                let l = s != nil && wantLogs ? try? client.logs(limit: 300) : nil
                let c = s != nil && wantLogs ? try? client.certificates() : nil
                return (s, routes, h, t, l, c)
            }.value
            if status != r.0 { status = r.0 }
            if routes != r.1 { routes = r.1 }
            if helper != r.2 { helper = r.2 }
            if trust != r.3 { trust = r.3 }
            if let l = r.4, l != logs { logs = l }
            if let c = r.5, c != certificates { certificates = c }
            settings = r.0?.settings ?? LocalDomainsSettings.load()
            // After Devtop updated itself, the devtopd still running is the old one: restart it once.
            if let v = r.0?.version, v != "dev", v != Self.ownVersion, !restartedForUpdate {
                restartedForUpdate = true
                restartService()
            }
            checks = makeChecks()
            loaded = true
            refreshing = false
        }
    }

    /// The same "1.0.0 (189)" form devtopd reports. A devtopd from before builds were reported says only
    /// "1.0.0", which never matches, so it is restarted once too.
    static let ownVersion: String = {
        let i = Bundle.main.infoDictionary ?? [:]
        let v = i["CFBundleShortVersionString"] as? String ?? "dev"
        return (i["CFBundleVersion"] as? String).map { "\(v) (\($0))" } ?? v
    }()

    func makeChecks() -> [SetupCheck] {
        var out: [SetupCheck] = []
        out.append(running ? .init(id: "service", title: "Local domains service", state: .ok, detail: "devtopd \(status!.version) is running (PID \(status!.pid)).")
                   : installed ? .init(id: "service", title: "Local domains service", state: .failed, detail: "devtopd is installed but isn't answering.", fix: .startService)
                   : .init(id: "service", title: "Local domains service", state: .failed, detail: "Not set up yet.", fix: .setUp))
        if let h = helper {
            if h.version < LocalDomainsHelper.version {
                out.append(.init(id: "helper", title: "Network helper", state: .warning, detail: "The helper is from an older Devtop.", fix: .installHelper))
            } else {
                out.append(.init(id: "helper", title: "Network helper", state: .ok, detail: "Installed. It writes resolver files and forwards ports 80 and 443 for Devtop's address only."))
            }
            out.append(h.aliased && h.forwarding
                       ? .init(id: "ports", title: "Addresses without ports", state: .ok, detail: "Ports 80 and 443 on \(settings.address) go to Devtop. Whatever uses 127.0.0.1:80 keeps working.")
                       : .init(id: "ports", title: "Addresses without ports", state: .warning, detail: "Forwarding isn't on yet, so addresses need :\(settings.httpsPort).", fix: .setUp))
            let names = h.state?.resolvers.count ?? 0
            out.append(h.conflicts.isEmpty
                       ? .init(id: "dns", title: "macOS DNS", state: .ok, detail: "\(names) resolver file\(names == 1 ? " sends" : "s send") Devtop's names to devtopd.")
                       : .init(id: "dns", title: "macOS DNS", state: .warning, detail: "Another tool owns the resolver file for \(h.conflicts.joined(separator: ", ")), so Devtop left it alone. Pick another domain, or remove that file."))
        } else {
            out.append(.init(id: "helper", title: "Network helper", state: .failed,
                             detail: "Not installed. It lets macOS find names such as shop.test and opens them without a port. Installing asks for your password once.", fix: .installHelper))
        }
        switch trust {
        case .trusted: out.append(.init(id: "trust", title: "HTTPS trust", state: .ok, detail: "macOS trusts Devtop's certificate authority, so Safari and Chrome show no warnings."))
        case .notTrusted: out.append(.init(id: "trust", title: "HTTPS trust", state: .failed, detail: "macOS doesn't trust Devtop's certificate authority yet, so browsers warn on HTTPS.", fix: .trust))
        case .noAuthority: out.append(.init(id: "trust", title: "HTTPS trust", state: running ? .warning : .failed, detail: "The certificate authority is made when local domains first start.", fix: running ? .trust : .setUp))
        }
        return out
    }

    // MARK: Certificate trust (this user's trust settings: macOS asks for the password, no root involved)

    nonisolated static func caCertificate() -> SecCertificate? {
        guard let pem = try? String(contentsOfFile: LocalDomainsConfig.caCertificate, encoding: .utf8) else { return nil }
        let b64 = pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
        guard let der = Data(base64Encoded: b64) else { return nil }
        return SecCertificateCreateWithData(nil, der as CFData)
    }
    nonisolated static func trustState() -> Trust {
        guard let cert = caCertificate() else { return .noAuthority }
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(cert, SecPolicyCreateBasicX509(), &trust) == errSecSuccess, let trust else { return .notTrusted }
        return SecTrustEvaluateWithError(trust, nil) ? .trusted : .notTrusted
    }

    func trustAuthority() {
        guard !Demo.on else { return }
        perform("Asking macOS to trust Devtop's certificate authority…") {
            guard let cert = Self.caCertificate() else { return "Start local domains first: they make the certificate authority." }
            let add: [String: Any] = [kSecClass as String: kSecClassCertificate, kSecValueRef as String: cert]
            let a = SecItemAdd(add as CFDictionary, nil)
            guard a == errSecSuccess || a == errSecDuplicateItem else { return "Couldn't add the certificate to your keychain (\(a))." }
            let policy: [String: Any] = [kSecTrustSettingsPolicy as String: SecPolicyCreateSSL(true, nil), kSecTrustSettingsResult as String: SecTrustSettingsResult.trustRoot.rawValue]
            let basic: [String: Any] = [kSecTrustSettingsPolicy as String: SecPolicyCreateBasicX509(), kSecTrustSettingsResult as String: SecTrustSettingsResult.trustRoot.rawValue]
            let r = SecTrustSettingsSetTrustSettings(cert, .user, [policy, basic] as CFArray)
            if r == errAuthorizationCanceled || r == errSecAuthFailed || r == -128 { return "Nothing was changed." }
            return r == errSecSuccess ? nil : "macOS didn't change the trust settings (\(r))."
        }
    }

    func removeTrust() {
        guard !Demo.on else { return }
        perform("Removing trust…") {
            guard let cert = Self.caCertificate() else { return nil }
            let r = SecTrustSettingsRemoveTrustSettings(cert, .user)
            SecItemDelete([kSecClass as String: kSecClassCertificate, kSecValueRef as String: cert] as CFDictionary)
            return r == errSecSuccess || r == errSecItemNotFound ? nil : "macOS didn't remove the trust settings (\(r))."
        }
    }

    // MARK: Installing

    nonisolated static func bundled(_ name: String) -> String? { LocalDomainsInstaller.bundled(name) }

    /// Everything in one go, each step only when needed: devtopd, the helper (one password prompt), and trust (another).
    func setUp() {
        guard !Demo.on else { return }
        problem = nil
        Task {
            if !running { working = "Starting local domains…"; if let e = await startService() { problem = e; working = nil; return } }
            if helper == nil || (helper?.version ?? 0) < LocalDomainsHelper.version {
                working = "Installing the network helper…"
                if let e = await installHelper() { problem = e; working = nil; refresh(); return }
            }
            working = "Connecting the helper…"
            _ = await Task.detached { [client] in try? client.reload() }.value
            try? await Task.sleep(for: .milliseconds(500))
            refresh()
            try? await Task.sleep(for: .milliseconds(400))
            working = nil
            if Self.trustState() != .trusted { trustAuthority() }
        }
    }

    /// Writes the LaunchAgent and starts devtopd; waits for its socket.
    func startService() async -> String? {
        guard let bin = Self.bundled("devtopd") else { return "devtopd is missing from Devtop.app. Reinstall Devtop." }
        let e = await Task.detached { LocalDomainsInstaller.startService(binary: bin) }.value
        refresh()
        return e
    }

    func restartService() {
        perform("Restarting local domains…") { LocalDomainsInstaller.restartService() }
    }
    func stopService() {
        perform("Stopping local domains…") { LocalDomainsInstaller.stopService(); return nil }
    }
    func start() { Task { working = "Starting local domains…"; problem = await startService(); working = nil } }

    /// Saves new ports or the address, then restarts devtopd so they take effect (the helper follows on its next sync).
    func save(_ s: LocalDomainsSettings) {
        do { try s.save(); settings = s } catch { problem = "Couldn't save the settings: \(error.localizedDescription)"; return }
        if installed { restartService() }
    }

    /// Installs the helper as a LaunchDaemon with one administrator prompt.
    func installHelper() async -> String? {
        guard let bin = Self.bundled("devtop-helper") else { return "The network helper is missing from Devtop.app. Reinstall Devtop." }
        let e = await Task.detached { LocalDomainsInstaller.installHelper(binary: bin, admin: Self.administratorSync) }.value
        if e == nil { helper = await Task.detached { try? LocalDomainsHelper.status() }.value }
        return e
    }

    /// Takes local domains off this Mac: resolver files, forwarding, the helper, trust and devtopd. Settings and domains stay
    /// unless `everything`, so setting up again brings them back.
    func removeAll(everything: Bool) {
        guard !Demo.on else { return }
        let wasTrusted = trust == .trusted
        Task {
            working = "Removing local domains…"
            if wasTrusted, let cert = Self.caCertificate() {
                _ = SecTrustSettingsRemoveTrustSettings(cert, .user)
                SecItemDelete([kSecClass as String: kSecClassCertificate, kSecValueRef as String: cert] as CFDictionary)
            }
            let e = await Task.detached { LocalDomainsInstaller.remove(everything: everything, admin: Self.administratorSync) }.value
            if let e { problem = e }
            status = nil; helper = nil; routes = []
            working = nil
            refresh()
        }
    }

    // MARK: Domains

    func add(_ r: DomainRoute, done: @escaping (String?) -> Void = { _ in }) {
        mutate(done) { c in _ = try c.add(r) }
    }
    func update(_ r: DomainRoute, done: @escaping (String?) -> Void = { _ in }) {
        mutate(done) { c in _ = try c.update(r) }
    }
    func remove(_ r: DomainRoute) { mutate({ _ in }) { c in try c.remove(r.id) } }
    func setEnabled(_ r: DomainRoute, _ on: Bool) { var x = r; x.enabled = on; update(x) }

    /// Keeps a project part's domains in step with its card: its names, HTTPS and port.
    func link(project root: String, part: String, port: UInt16, domains: [String], https: Bool, done: @escaping (String?) -> Void = { _ in }) {
        let existing = routes(for: root, part: part, port: port)
        let wanted = domains.map(DomainName.normalize).filter { !$0.isEmpty }
        mutate(done) { c in
            for r in existing where !wanted.contains(r.domain) { try c.remove(r.id) }
            for d in wanted {
                if var r = existing.first(where: { $0.domain == d }) {
                    r.target = "http://127.0.0.1:\(port)"; r.part = part; r.tls = https ? (r.tls == .none ? .local : r.tls) : .none; r.preserveHost = true; r.enabled = true
                    _ = try c.update(r)
                } else {
                    _ = try c.add(DomainRoute(domain: d, target: "http://127.0.0.1:\(port)", tls: https ? .local : .none, preserveHost: true, project: root, part: part))
                }
            }
        }
    }

    func runTest(_ domain: String) {
        if Demo.on {
            test = DomainTest(domain: domain, target: routes.first { $0.domain == domain }?.target, checks: [
                .init("Devtop DNS", .ok, "\(domain) → 127.77.0.1"), .init("macOS DNS", .ok, "macOS sends \(domain) to Devtop."),
                .init("Certificate", .ok, "Valid until 7 Dec 2027, from Devtop Local CA."), .init("App", .ok, "The app is answering."),
                .init("HTTP", .ok, "Answered 307."), .init("HTTPS", .ok, "Answered 200 with a valid certificate."),
            ]); return
        }
        working = "Testing \(domain)…"
        Task {
            let r = await Task.detached { [client] in Result { try client.test(domain) } }.value
            working = nil
            switch r {
            case .success(let t): test = t
            case .failure(let e): problem = e.localizedDescription
            }
        }
    }

    func renewCertificates() {
        perform("Renewing certificates…") { [client] in
            do { try client.renew(); return nil } catch { return error.localizedDescription }
        }
    }

    // MARK: Plumbing

    private func mutate(_ done: @escaping (String?) -> Void, _ work: @escaping @Sendable (DaemonClient) throws -> Void) {
        guard !Demo.on else { done("Demo mode: domains can't be changed."); return }
        let client = client
        Task {
            let e = await Task.detached { () -> String? in
                do { try work(client); return nil } catch { return error.localizedDescription }
            }.value
            if let e { problem = e } else { problem = nil }
            done(e)
            refresh()
        }
    }

    private func perform(_ what: String, _ work: @escaping @Sendable () -> String?) {
        working = what; problem = nil
        Task {
            let e = await Task.detached(operation: work).value
            working = nil
            if let e, e != "Nothing was changed." { problem = e }
            refresh(logs: true)
        }
    }

    /// Runs a shell script as root through macOS's administrator prompt. Nil when it worked.
    nonisolated static func administratorSync(_ script: String, _ reason: String) -> String? {
        do {
            let dir = NSTemporaryDirectory() + "devtop-" + UUID().uuidString
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(atPath: dir) }
            let file = dir + "/setup.sh"
            guard FileManager.default.createFile(atPath: file, contents: Data(script.utf8), attributes: [.posixPermissions: 0o600]) else { return "Couldn't prepare the setup script." }
            let apple = "do shell script \"/bin/sh \" & quoted form of \"\(file)\" with administrator privileges with prompt \"Devtop wants to \(reason).\""
            let p = Process(), err = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-e", apple]
            p.standardError = err; p.standardOutput = Pipe()
            guard (try? p.run()) != nil else { return "Couldn't ask for your password." }
            p.waitUntilExit()
            if p.terminationStatus == 0 { return nil }
            let e = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return e.contains("-128") ? "Nothing was changed." : "That didn't work: \(e.trimmingCharacters(in: .whitespacesAndNewlines))"
        }
    }

    // MARK: Demo

    private func demo() {
        if routes.isEmpty {
            routes = [
                DomainRoute(domain: "shop.test", target: "http://127.0.0.1:4000", preserveHost: true, project: Demo.shop, part: "web"),
                DomainRoute(domain: "*.shop.test", target: "http://127.0.0.1:4000", preserveHost: true, project: Demo.shop, part: "web"),
                DomainRoute(domain: "api.test", target: "http://127.0.0.1:8100", paths: [PathRoute(prefix: "/billing", target: "http://127.0.0.1:8101")], preserveHost: true, project: Demo.api, part: "app"),
                DomainRoute(domain: "admin.test", target: "http://127.0.0.1:4003", preserveHost: true, project: Demo.admin, part: "web"),
                DomainRoute(domain: "blog.test", target: "http://127.0.0.1:4001", preserveHost: true, project: Demo.blog, part: "web"),
                DomainRoute(domain: "mobile.test", target: "http://127.0.0.1:4002", preserveHost: true, project: Demo.mobile, part: "metro"),
                DomainRoute(domain: "billing.test", target: "http://127.0.0.1:8101", preserveHost: true, project: Demo.billing, part: "api"),
                DomainRoute(domain: "ml.test", target: "http://127.0.0.1:8103", preserveHost: true, project: Demo.ml, part: "api"),
                DomainRoute(domain: "staging.example.com", target: "https://staging.example.com", tls: .local, insecureUpstream: true),
                DomainRoute(domain: "docs.test", target: "http://127.0.0.1:4004", tls: .none, preserveHost: true, project: Demo.dev + "/docs", part: "site"),
            ]
        }
        status = DaemonStatus(version: "1.0.0", pid: 812, started: Date() - 7200, settings: settings, routes: routes.count,
                              ca: CAInfo(path: LocalDomainsConfig.caCertificate, name: LocalDomainsConfig.caName, notAfter: Date() + 3600 * 24 * 3600, sha256: "A3 77 B2 0C"))
        helper = HelperReply(ok: true, version: LocalDomainsHelper.version, state: HelperState(address: settings.address, httpTarget: settings.httpPort, httpsTarget: settings.httpsPort, dnsPort: settings.dnsPort, resolvers: routes.map { DomainName.resolverName($0.domain) }), aliased: true, forwarding: true, conflicts: [])
        trust = .trusted
        certificates = routes.filter(\.secure).map { CertificateInfo(domain: $0.domain, issuer: LocalDomainsConfig.caName, notAfter: Date() + 300 * 86400, path: nil) }
        let now = Date()
        logs = (0..<24).map { i in
            let r = routes[i % 4]
            return AccessEntry(time: now - Double(24 - i) * 7, domain: r.sampleHost, route: r.id, method: i % 5 == 0 ? "POST" : "GET",
                               path: ["/", "/api/products", "/_next/static/chunks/main.js", "/billing/invoices", "/login"][i % 5],
                               status: i == 17 ? 502 : (i % 7 == 0 ? 304 : 200), millis: 4 + (i * 13) % 90, error: i == 17 ? "Nothing is listening on port 4003." : nil, secure: true, id: "demo-\(i)")
        }
        checks = makeChecks()
        loaded = true
    }
}
