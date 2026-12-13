import XCTest
@testable import Engine

final class TunnelTests: XCTestCase {
    private var pid: Int32 = 100
    private func proc(_ command: String, ports: [UInt16] = [], address: String = "127.0.0.1", root: String? = nil) -> Proc {
        pid += 1
        let args = command.split(separator: " ").map(String.init)
        let name = (args[0] as NSString).lastPathComponent
        return Proc(key: ProcKey(pid: pid, start: 1), ppid: 1, uid: 501, name: name,
                    label: RuntimeLabel.label(name: name, args: args), command: command, projectRoot: root,
                    listeners: ports.map { Listener(port: $0, address: address) })
    }
    private func one(_ command: String) -> Tunnel? { Tunnels.find([proc(command)]).first }

    func testNgrok() {
        let t = one("ngrok http 4000")
        XCTAssertEqual(t?.kind, .ngrok); XCTAssertEqual(t?.port, 4000); XCTAssertNil(t?.url)
        XCTAssertEqual(one("ngrok http localhost:4001")?.port, 4001)
        let u = one("ngrok http https://localhost:3000 --url=shop.ngrok.app")
        XCTAssertEqual(u?.port, 3000); XCTAssertEqual(u?.url, "https://shop.ngrok.app")
        XCTAssertEqual(one("ngrok http --domain example.ngrok.dev 8080")?.port, 8080)
        XCTAssertEqual(one("ngrok http --domain example.ngrok.dev 8080")?.url, "https://example.ngrok.dev")
        XCTAssertEqual(one("ngrok http shop.test")?.port, 80, "a host without a port means 80")
        XCTAssertEqual(RuntimeLabel.label(name: "ngrok", args: ["ngrok", "http", "4000"]), "ngrok http")
    }

    func testCloudflared() {
        let t = one("cloudflared tunnel --url http://localhost:8080")
        XCTAssertEqual(t?.kind, .cloudflared); XCTAssertEqual(t?.port, 8080)
        let named = one("cloudflared tunnel run office")
        XCTAssertEqual(named?.kind, .cloudflared); XCTAssertNil(named?.port, "named tunnels route from a config file")
        XCTAssertNil(one("cloudflared access login https://example.com"), "not every cloudflared command is a tunnel")
        XCTAssertEqual(RuntimeLabel.label(name: "cloudflared", args: ["cloudflared", "tunnel", "run"]), "Cloudflare Tunnel")
    }

    func testExposeAndLocaltunnel() {
        let e = one("php /Users/me/.composer/vendor/bin/expose share http://localhost:8000 --subdomain=shop")
        XCTAssertEqual(e?.kind, .expose); XCTAssertEqual(e?.port, 8000)
        XCTAssertEqual(RuntimeLabel.label(name: "php", args: ["php", "/Users/me/.composer/vendor/bin/expose", "share", "http://localhost:8000"]), "Expose share")
        let l = one("node /opt/homebrew/bin/lt --port 4000 --subdomain shop")
        XCTAssertEqual(l?.kind, .localtunnel); XCTAssertEqual(l?.port, 4000); XCTAssertEqual(l?.url, "https://shop.loca.lt")
        XCTAssertNil(one("node /opt/homebrew/bin/lt --port 4000 --subdomain shop --host https://tunnel.example.com")?.url,
                     "a custom server means the loca.lt address would be wrong")
        XCTAssertEqual(RuntimeLabel.label(name: "node", args: ["node", "/opt/homebrew/bin/lt", "--port", "4000"]), "localtunnel")
    }

    func testOrdinaryProcessesAreNotTunnels() {
        XCTAssertNil(one("node /Users/me/shop/node_modules/.bin/next dev"))
        XCTAssertNil(one("php artisan serve --port=8100"))
        XCTAssertNil(one("ssh -R 80:localhost:4000 example.com"))
    }

    func testLocalAPIs() throws {
        let agent = proc("ngrok http 4000", ports: [4040])
        XCTAssertEqual(Tunnels.apiPorts(agent), [4040])
        XCTAssertEqual(Tunnels.apiPorts(proc("node server.js", ports: [4000])), [], "only tunnel agents are asked")
        let json = #"{"tunnels":[{"name":"web","public_url":"https://ab12.ngrok-free.app","proto":"https","config":{"addr":"http://localhost:4000","inspect":true}}],"uri":"/api/tunnels"}"#
        let found = Tunnels.ngrokTunnels(Data(json.utf8), key: agent.key)
        XCTAssertEqual(found, [Tunnel(kind: .ngrok, key: agent.key, port: 4000, url: "https://ab12.ngrok-free.app")])
        XCTAssertEqual(Tunnels.ngrokTunnels(Data("not json".utf8), key: agent.key), [])
        XCTAssertEqual(Tunnels.cloudflaredURL(Data(#"{"hostname":"calm-river-1234.trycloudflare.com"}"#.utf8)), "https://calm-river-1234.trycloudflare.com")
        XCTAssertNil(Tunnels.cloudflaredURL(Data(#"{"hostname":""}"#.utf8)))
        // What the API reports wins over the command line.
        XCTAssertEqual(Tunnels.find([agent], known: [agent.key: found]), found)
    }

    func testHostHeaderNamesTheSite() throws {
        let agent = proc("ngrok http 8180 --log stdout --url https://acre.ngrok-free.dev --host-header api.portal.test", ports: [4040])
        XCTAssertEqual(Tunnels.find([agent]).first?.host, "api.portal.test")
        // What the API reports keeps the host from the command line.
        let reported = Tunnels.find([agent], known: [agent.key: [Tunnel(kind: .ngrok, key: agent.key, port: 8180, url: "https://acre.ngrok-free.dev")]])
        XCTAssertEqual(reported.first?.host, "api.portal.test")
        XCTAssertNil(one("ngrok http 4000 --host-header=rewrite")?.host, "rewrite names no site")
        XCTAssertEqual(one("cloudflared tunnel --url http://127.0.0.1:8180 --http-host-header shop.test")?.host, "shop.test")
        let i = try XCTUnwrap(Insights.find([agent], tunnels: reported).first { $0.kind == .tunnel })
        XCTAssertEqual(i.title, "api.portal.test is public at https://acre.ngrok-free.dev")
        XCTAssertTrue(i.text.contains("sends api.portal.test only"), i.text)
    }

    func testInsight() throws {
        let web = proc("node /Users/me/shop/node_modules/.bin/next dev", ports: [4000], root: "/Users/me/shop")
        let agent = proc("ngrok http 4000", ports: [4040])
        let tunnels = Tunnels.find([web, agent], known: [agent.key: [Tunnel(kind: .ngrok, key: agent.key, port: 4000, url: "https://ab12.ngrok-free.app")]])
        let i = try XCTUnwrap(Insights.find([web, agent], tunnels: tunnels).first { $0.kind == .tunnel })
        XCTAssertEqual(i.title, "Port 4000 is public at https://ab12.ngrok-free.app")
        XCTAssertTrue(i.text.hasPrefix("ngrok forwards it to \(web.label) in shop."), i.text)
        XCTAssertEqual(i.port, 4000); XCTAssertEqual(i.key, agent.key)

        let quick = proc("cloudflared tunnel --url http://localhost:4000")
        let j = try XCTUnwrap(Insights.find([web, quick], tunnels: Tunnels.find([web, quick])).first { $0.kind == .tunnel })
        XCTAssertEqual(j.title, "Port 4000 is open to the internet")
        XCTAssertTrue(Insights.find([web], tunnels: []).allSatisfy { $0.kind != .tunnel })
    }
}

/// Runs against a real tunnel: `ngrok http <port>` must be running. Skipped otherwise.
///   DEVTOP_LIVE_TUNNEL=8133 swift test --filter TunnelLiveTests
final class TunnelLiveTests: XCTestCase {
    func testRealNgrokTunnel() async throws {
        guard let v = ProcessInfo.processInfo.environment["DEVTOP_LIVE_TUNNEL"], let port = UInt16(v) else { throw XCTSkip("set DEVTOP_LIVE_TUNNEL to a port shared with ngrok") }
        let s = Sampler(); _ = s.sample(); usleep(200_000)
        let procs = s.sample().procs
        let agent = try XCTUnwrap(procs.first { Tunnels.kind($0) == .ngrok }, "no ngrok process found")
        let fromArgs = try XCTUnwrap(Tunnels.find([agent]).first)
        XCTAssertEqual(fromArgs.port, port, agent.command)
        let apiPort = try XCTUnwrap(Tunnels.apiPorts(agent).first, "ngrok's inspector port was not seen")
        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(apiPort)\(Tunnels.apiPath(.ngrok))")!)
        let reported = Tunnels.ngrokTunnels(data, key: agent.key)
        let t = try XCTUnwrap(reported.first { $0.port == port })
        XCTAssertTrue(t.url?.hasPrefix("https://") == true)
        let insight = try XCTUnwrap(Insights.find(procs, tunnels: Tunnels.find(procs, known: [agent.key: reported])).first { $0.kind == .tunnel && $0.port == port })
        XCTAssertEqual(insight.title, "Port \(port) is public at \(t.url!)")
        print("LIVE insight:", insight.title.replacingOccurrences(of: t.url!, with: "<url>"), "|", insight.text)
    }
}

final class LoopbackTests: XCTestCase {
    /// A tunnel dials the address that answers: an IPv6-only server must not be dialled on 127.0.0.1, nor the other way round.
    func testLoopbackPicksTheAddressThatAnswers() throws {
        for (family, host) in [(AF_INET, "127.0.0.1"), (AF_INET6, "::1")] {
            let fd = socket(family, SOCK_STREAM, 0)
            XCTAssertGreaterThanOrEqual(fd, 0)
            defer { close(fd) }
            var port: UInt16 = 0
            if family == AF_INET {
                var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1")
                _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
                var len = socklen_t(MemoryLayout<sockaddr_in>.size)
                _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
                port = UInt16(bigEndian: a.sin_port)
            } else {
                var on: Int32 = 1; setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &on, socklen_t(MemoryLayout<Int32>.size))
                var a = sockaddr_in6(); a.sin6_family = sa_family_t(AF_INET6); a.sin6_addr = in6addr_loopback
                _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) } }
                var len = socklen_t(MemoryLayout<sockaddr_in6>.size)
                _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
                port = UInt16(bigEndian: a.sin6_port)
            }
            XCTAssertEqual(listen(fd, 4), 0)
            let found = ProjectService.loopback(port, settings: .init())
            XCTAssertEqual(found.host, host)
            XCTAssertEqual(found.port, port)
            XCTAssertEqual(ProjectService.loopbackURL(port), host.contains(":") ? "http://[::1]:\(port)" : "http://127.0.0.1:\(port)")
        }
    }
}
