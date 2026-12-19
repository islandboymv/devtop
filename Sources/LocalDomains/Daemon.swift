import Darwin
import Engine
import Foundation
import NIOCore
import NIOPosix
import NIOSSL

/// devtopd: the proxy, DNS server and control API, run by launchd as this user (never as root).
public final class Daemon: @unchecked Sendable {
    let settings: LocalDomainsSettings
    let store: RouteStore
    let authority: Authority
    let log = AccessLog()
    let group = MultiThreadedEventLoopGroup(numberOfThreads: 2)
    private var channels: [Channel] = []
    /// Network listeners for phones: route id → channel, port and when it closes.
    private var lan: [String: (channel: Channel, port: Int, until: Date)] = [:]
    private let lanLock = NSLock()
    private let started = Date()
    private var proxy: ProxyContext!
    private var dns: DNSServer!
    private let helperLock = NSLock()
    private var helperCache: (at: Date, reply: HelperReply?) = (.distantPast, nil)

    public init(settings: LocalDomainsSettings = .load()) {
        self.settings = settings
        store = RouteStore()
        authority = Authority()
    }

    /// Read once at launch, so a devtopd still running after Devtop updated reports the version it was
    /// started from, not the one now on disk. "1.0.0 (189)": the build tells two builds of one version apart.
    public static let version: String = {
        // devtopd sits in Devtop.app/Contents/Helpers; the app's Info.plist has the version.
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let info = exe.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
        guard let d = NSDictionary(contentsOf: info), let v = d["CFBundleShortVersionString"] as? String else { return "dev" }
        return (d["CFBundleVersion"] as? String).map { "\(v) (\($0))" } ?? v
    }()

    /// Opens a route to the local network over HTTPS, with a certificate for the Mac's addresses, for two hours.
    func lanOpen(_ id: String, ips: [String]) throws -> LanShare {
        guard let r = store.get(id) else { throw RouteStore.Failure.missing }
        lanLock.lock(); defer { lanLock.unlock() }
        if let x = lan[id] { return LanShare(route: id, port: x.port, until: x.until, addresses: ips) }
        let issued = try authority.issue(r.sampleHost, ips: ips)
        var cfg = TLSConfiguration.makeServerConfiguration(certificateChain: try NIOSSLCertificate.fromPEMBytes(Array(issued.pem.utf8)).map { .certificate($0) },
                                                           privateKey: .privateKey(try NIOSSLPrivateKey(bytes: Array(issued.key.utf8), format: .pem)))
        cfg.applicationProtocols = ["http/1.1"]
        let ch = try Proxy.serve(proxy, host: "0.0.0.0", port: 0, secure: true, fixed: id, certificate: try NIOSSLContext(configuration: cfg))
        let port = ch.localAddress?.port ?? 0, until = Date().addingTimeInterval(2 * 3600)
        lan[id] = (ch, port, until)
        say("network access for \(r.sampleHost) on port \(port) until \(until)")
        DispatchQueue.global().asyncAfter(deadline: .now() + 2 * 3600) { [weak self] in self?.lanClose(id) }
        return LanShare(route: id, port: port, until: until, addresses: ips)
    }
    func lanClose(_ id: String) {
        lanLock.lock(); let x = lan.removeValue(forKey: id); lanLock.unlock()
        if let x { x.channel.close(promise: nil); say("network access closed for \(id)") }
    }
    func lanList() -> [LanShare] {
        lanLock.lock(); defer { lanLock.unlock() }
        return lan.map { LanShare(route: $0.key, port: $0.value.port, until: $0.value.until, addresses: []) }
    }

    func say(_ s: String) { print("\(ISO8601DateFormatter().string(from: Date())) \(s)"); fflush(stdout) }

    public func run() throws -> Never {
        signal(SIGPIPE, SIG_IGN)
        try authority.authority()
        proxy = try ProxyContext(store: store, authority: authority, log: log, group: group, settings: settings)
        proxy.forwarded = { [weak self] in self?.helper()?.forwarding ?? false }
        dns = DNSServer(store: store, settings: settings, address: { [weak self] in self?.answerAddress() ?? "127.0.0.1" })
        channels.append(try Proxy.serve(proxy, host: "127.0.0.1", port: Int(settings.httpPort), secure: false))
        channels.append(try Proxy.serve(proxy, host: "127.0.0.1", port: Int(settings.httpsPort), secure: true))
        listenOnAlias()
        channels += try dns.start(group: group)
        channels.append(try API(self).serve(group: group, socket: LocalDomainsConfig.socket))
        store.changed = { [weak self] _ in self?.syncHelper() }
        say("devtopd \(Self.version) listening: http 127.0.0.1:\(settings.httpPort), https :\(settings.httpsPort), dns :\(settings.dnsPort), \(store.all.count) domains")

        let n = LocalDockImport.runOnce(into: store)
        if n.routes + n.projects > 0 { say("imported from LocalDock: \(n.routes) domains, \(n.projects) projects") }
        syncHelper()
        DispatchQueue.global().async { Autostart.runOncePerBoot(self.say) }
        // The helper adds the alias after devtopd starts (and again after a restart of the Mac): listen there once it exists.
        let aliasTimer = DispatchSource.makeTimerSource(queue: .main)
        aliasTimer.schedule(deadline: .now() + 2, repeating: 5)
        aliasTimer.setEventHandler { [weak self] in self?.listenOnAlias() }
        aliasTimer.resume()
        Self.timers.append(aliasTimer)

        for s in [SIGTERM, SIGINT] {
            signal(s, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: s, queue: .main)
            src.setEventHandler { self.stop() }
            src.resume()
            Self.signals.append(src)
        }
        dispatchMain()
    }
    private static var signals: [DispatchSourceSignal] = []
    private static var timers: [DispatchSourceTimer] = []
    private var aliasChannels: [Channel] = []

    /// Listens on Devtop's loopback address as well, where the helper's pf rules send ports 80 and 443. Done once the
    /// address is on lo0; until then only 127.0.0.1 is used (an older helper forwards there).
    func listenOnAlias() {
        guard aliasChannels.isEmpty, settings.address != "127.0.0.1", Self.hasAddress(settings.address) else { return }
        do {
            let http = try Proxy.serve(proxy, host: settings.address, port: Int(settings.httpPort), secure: false)
            do { aliasChannels = [http, try Proxy.serve(proxy, host: settings.address, port: Int(settings.httpsPort), secure: true)] }
            catch { try? http.close().wait(); throw error }
            channels += aliasChannels
            say("listening on \(settings.address) too: http :\(settings.httpPort), https :\(settings.httpsPort)")
        } catch { say("couldn't listen on \(settings.address): \(error)") }
    }

    func stop() {
        say("stopping")
        for c in channels { try? c.close().wait() }
        unlink(LocalDomainsConfig.socket)
        exit(0)
    }

    // MARK: State

    func status() -> DaemonStatus {
        DaemonStatus(version: Self.version, pid: getpid(), started: started, settings: settings, routes: store.all.count, ca: authority.info())
    }

    /// The helper's state, asked at most every 5 seconds.
    func helper(fresh: Bool = false) -> HelperReply? {
        helperLock.lock(); defer { helperLock.unlock() }
        if !fresh, Date().timeIntervalSince(helperCache.at) < 5 { return helperCache.reply }
        let r = LocalDomainsHelper.installed ? try? LocalDomainsHelper.status() : nil
        helperCache = (Date(), r)
        return r
    }

    /// The alias when it is on lo0, else 127.0.0.1 (names then work with explicit ports).
    func answerAddress() -> String { Self.hasAddress(settings.address) ? settings.address : "127.0.0.1" }

    static func hasAddress(_ a: String) -> Bool {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return false }
        defer { freeifaddrs(list) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let i = p {
            if let sa = i.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                var sin = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                inet_ntop(AF_INET, &sin.sin_addr, &buf, socklen_t(buf.count))
                if String(cString: buf) == a { return true }
            }
            p = i.pointee.ifa_next
        }
        return false
    }

    /// Tells the helper which resolver files to keep, after every change to the routes.
    func syncHelper() {
        guard LocalDomainsHelper.installed else { return }
        let names = Set(store.all.filter(\.enabled).map { DomainName.resolverName($0.domain) } + [LocalDomainsConfig.statusDomain])
        let state = HelperState(address: settings.address, httpTarget: settings.httpPort, httpsTarget: settings.httpsPort,
                                dnsPort: settings.dnsPort, resolvers: names.sorted())
        do {
            let r = try LocalDomainsHelper.send(HelperRequest(op: .apply, state: state))
            if let e = r.error { say("helper: \(e)") }
            if !r.conflicts.isEmpty { say("helper left alone (owned by another tool): \(r.conflicts.joined(separator: ", "))") }
            helperLock.lock(); helperCache = (Date(), r); helperLock.unlock()
        } catch { say("helper unreachable: \(error)") }
    }

    // MARK: Testing a domain

    func test(_ name: String) -> DomainTest {
        let domain = DomainName.normalize(name)
        let isStatus = domain == LocalDomainsConfig.statusDomain
        let route = isStatus ? nil : store.all.first { $0.domain == domain } ?? store.match(domain)
        let host = route?.sampleHost ?? domain
        var checks: [DomainTest.Check] = []
        guard isStatus || route != nil else {
            return DomainTest(domain: domain, target: nil, checks: [.init("Domain", .failed, "Devtop has no domain called \(domain).", fix: "Add it in Domains, or give a project this domain.")])
        }
        if let r = route, !r.enabled {
            return DomainTest(domain: domain, target: r.target, checks: [.init("Domain", .failed, "\(r.domain) is switched off.", fix: "Switch it on in Domains.")])
        }
        let want = answerAddress()
        // devtopd's own DNS answer.
        let direct = DNS.exchange(DNS.query(host), server: "127.0.0.1", port: settings.dnsPort, timeout: 2).map(DNS.addresses) ?? []
        checks.append(direct.contains(want) ? .init("Devtop DNS", .ok, "\(host) → \(want)")
                      : .init("Devtop DNS", .failed, "Devtop's DNS server didn't answer for \(host).", fix: "Restart local domains from Domains › Setup."))
        // What the rest of macOS sees, through the resolver files.
        let system = SystemLookup.addresses(host)
        if system.contains(want) { checks.append(.init("macOS DNS", .ok, "macOS sends \(host) to Devtop.")) }
        else {
            let conflict = helper()?.conflicts.contains(DomainName.resolverName(route?.domain ?? domain)) == true
            checks.append(.init("macOS DNS", .failed, system.isEmpty ? "macOS can't find \(host)." : "macOS finds \(host) at \(system.joined(separator: ", ")), not Devtop.",
                                fix: conflict ? "Another tool already has a resolver file for this name. Remove it, or pick another domain."
                                    : "Run Fix in Domains › Setup so macOS asks Devtop for this name."))
        }
        // The certificate.
        if let r = route, r.secure {
            do {
                let c = try authority.certificate(for: r)
                checks.append(.init("Certificate", .ok, "Valid until \(c.notAfter.formatted(date: .abbreviated, time: .omitted)), from \(c.issuer)."))
            } catch {
                checks.append(.init("Certificate", .failed, error.localizedDescription, fix: r.tls == .custom ? "Choose a certificate that covers \(r.domain)." : "Renew certificates in Domains › HTTPS."))
            }
        } else if !isStatus { checks.append(.init("Certificate", .skipped, "HTTP only.")) }
        // The app behind it.
        if let r = route {
            let target = URLComponents(string: r.target(forPath: "/"))
            let th = target?.host ?? "", tp = UInt16(target?.port ?? (target?.scheme == "https" ? 443 : 80))
            if SystemLookup.connects(host: th, port: tp, timeout: 2) { checks.append(.init("App", .ok, "\(r.target) is answering.")) }
            else {
                let project = r.project.map { ($0 as NSString).lastPathComponent }
                checks.append(.init("App", .failed, "Nothing answers at \(r.target).", fix: project.map { "Start \($0) from Projects." } ?? "Start the app that should answer there."))
            }
        }
        // Through the proxy, the way a browser goes: ports 80 and 443 on the alias when they are forwarded (pf then keeps direct
        // connections to the listeners from working), else the listeners' own ports.
        let fwd = helper()?.forwarding == true && Self.hasAddress(settings.address)
        let (ip, hp, sp) = fwd ? (settings.address, UInt16(80), UInt16(443)) : ("127.0.0.1", settings.httpPort, settings.httpsPort)
        func port(_ p: UInt16, _ def: UInt16) -> String { p == def ? "" : ":\(p)" }
        let httpAnswer = Self.curl(["--resolve", "\(host):\(hp):\(ip)", "http://\(host)\(port(hp, 80))/"])
        let http = httpAnswer?.code
        var location = httpAnswer?.location ?? ""
        checks.append(http.map { $0 < 500 && $0 > 0 ? .init("HTTP", .ok, "Answered \($0).") : .init("HTTP", .failed, "Answered \($0).", fix: "Look at the app's own log.") }
                      ?? .init("HTTP", .failed, "No answer on \(ip):\(hp).", fix: "Restart local domains from Domains › Setup."))
        if isStatus || route?.secure == true {
            var args = ["--resolve", "\(host):\(sp):\(ip)", "https://\(host)\(port(sp, 443))/"]
            if isStatus || route?.tls == .local { args = ["--cacert", authority.caPath] + args }
            let httpsAnswer = Self.curl(args)
            let https = httpsAnswer?.code
            location = httpsAnswer?.location ?? ""
            checks.append(https.map { $0 < 500 && $0 > 0 ? .init("HTTPS", .ok, "Answered \($0) with a valid certificate.") : .init("HTTPS", .failed, "Answered \($0).", fix: "Look at the app's own log.") }
                          ?? .init("HTTPS", .failed, "The secure connection failed.", fix: "Renew certificates in Domains › HTTPS, then test again."))
        }
        // An app that still thinks it lives on localhost sends the browser back there (a sign-in redirect, an issuer URL).
        // Another local domain (id.shop.test → auth.shop.test for sign-in) is normal, and noted.
        if let c = DomainTest.redirectCheck(location, host: host, local: { [store] in $0 == LocalDomainsConfig.statusDomain || store.match($0) != nil }) {
            checks.append(c)
        }
        return DomainTest(domain: domain, target: route?.target, checks: checks)
    }

    /// The status code curl gets and where a redirect points, or nil when it couldn't connect or the TLS check failed.
    static func curl(_ args: [String]) -> (code: Int, location: String)? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        p.arguments = ["-sS", "-o", "/dev/null", "-w", "%{http_code} %{redirect_url}", "--max-time", "6"] + args
        p.standardOutput = out; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let parts = String(decoding: d, as: UTF8.self).split(separator: " ", maxSplits: 1).map(String.init)
        guard p.terminationStatus == 0, let first = parts.first, let code = Int(first) else { return nil }
        return (code, parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : "")
    }
}
