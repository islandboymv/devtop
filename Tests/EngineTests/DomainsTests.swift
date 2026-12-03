import XCTest
@testable import Engine

final class DomainsTests: XCTestCase {
    let hosts = """
    ##
    # Host Database
    127.0.0.1\tlocalhost
    255.255.255.255\tbroadcasthost
    ::1             localhost
    127.0.0.1 shop.local mail.local # added by hand
    10.0.0.5 nas.home
    127.0.0.1\tapi.local\t# devtop :8100
    ::1\tapi.local\t# devtop :8100
    """

    func testHostsLocalNames() {
        let l = Hosts.local(hosts)
        XCTAssertEqual(Set(l.keys), ["shop.local", "mail.local", "api.local"])
        XCTAssertEqual(l["api.local"]?.ours, true)
        XCTAssertEqual(l["api.local"]?.port, 8100)
        XCTAssertEqual(l["shop.local"]?.ours, false)
    }

    func testHostsAddAndRemoveTouchOnlyDevtopLines() {
        let added = Hosts.adding("Blog.Local", port: 4001, to: hosts)
        XCTAssertTrue(added.hasPrefix(hosts))
        XCTAssertTrue(added.contains("127.0.0.1\tblog.local\t# devtop :4001\n::1\tblog.local\t# devtop :4001\n"))
        XCTAssertEqual(Hosts.removing("blog.local", from: added).trimmingCharacters(in: .newlines), hosts)
        // A name someone wrote by hand is never removed.
        XCTAssertEqual(Hosts.removing("shop.local", from: hosts), hosts)
        XCTAssertFalse(Hosts.removing("api.local", from: hosts).contains("api.local"))
        // Adding again doesn't duplicate.
        XCTAssertEqual(Hosts.adding("api.local", port: 8100, to: hosts).components(separatedBy: "api.local").count - 1, 2)
    }

    func testValidNames() {
        XCTAssertTrue(Hosts.valid("shop.local")); XCTAssertTrue(Hosts.valid("api.shop-2.test"))
        for bad in ["shop", "shop..local", ".shop.local", "shop.local.", "sh op.local", "shop.local; rm -rf /", "-a.local", "a\".local"] { XCTAssertFalse(Hosts.valid(bad), bad) }
    }

    func testResolves() {
        let h: Set = ["shop.local"]
        XCTAssertTrue(Domains.resolves("shop.local", hosts: h, tlds: []))
        XCTAssertTrue(Domains.resolves("app.localhost", hosts: h, tlds: []))
        XCTAssertTrue(Domains.resolves("blog.test", hosts: h, tlds: ["test"]))
        XCTAssertFalse(Domains.resolves("mail.local", hosts: h, tlds: ["test"]))
    }

    func testCaddyDockerLabels() {
        let r = Domains.caddyRoutes(["caddy": "http://a.local, http://a.localhost", "caddy.reverse_proxy": "{{upstreams 8025}}",
                                     "caddy_1": "b.local", "caddy_1.reverse_proxy": "host.docker.internal:4000", "caddy.header": "x"])
        XCTAssertEqual(r.count, 2)
        XCTAssertEqual(r[0], .init(names: ["a.local", "a.localhost"], containerPort: 8025, hostPort: nil, secure: false))
        XCTAssertEqual(r[1], .init(names: ["b.local"], containerPort: nil, hostPort: 4000, secure: true))
    }

    func testTraefikLabels() {
        let r = Domains.traefikRoutes(["traefik.enable": "true", "traefik.http.routers.web.rule": "Host(`a.local`) || Host(`b.local`, `c.local`)",
                                       "traefik.http.routers.web.entrypoints": "websecure", "traefik.http.services.web.loadbalancer.server.port": "3000"])
        XCTAssertEqual(r, [.init(names: ["a.local", "b.local", "c.local"], containerPort: 3000, hostPort: nil, secure: true)])
        XCTAssertTrue(Domains.traefikRoutes(["traefik.enable": "false", "traefik.http.routers.x.rule": "Host(`x.local`)"]).isEmpty)
    }

    func testContainersMapToPublishedAndProxyPorts() {
        let proxy = Container(id: "p", name: "caddy", image: "lucaslorentz/caddy-docker-proxy", state: "running", status: "", compose: nil, folder: nil, ports: [80], published: [80: 80])
        let mail = Container(id: "m", name: "mailpit", image: "axllent/mailpit", state: "running", status: "", compose: nil, folder: nil, ports: [1025],
                             published: [1025: 1025], labels: ["caddy": "http://mail.local", "caddy.reverse_proxy": "{{upstreams 8025}}"])
        let efaas = Container(id: "e", name: "efaas", image: "mock", state: "running", status: "", compose: nil, folder: nil, ports: [8012],
                              published: [36445: 8012], labels: ["caddy": "http://efaas.local", "caddy.reverse_proxy": "{{upstreams 36445}}"])
        let d = Domains.fromContainers([proxy, mail, efaas])
        XCTAssertEqual(d.first { $0.name == "mail.local" }?.port, nil)
        XCTAssertEqual(d.first { $0.name == "mail.local" }?.proxyPort, 80)
        XCTAssertEqual(d.first { $0.name == "efaas.local" }?.port, 8012)
        XCTAssertEqual(Domains.on(80, d).map(\.name), ["mail.local", "efaas.local"])
        XCTAssertEqual(Domains.on(8012, d).map(\.name), ["efaas.local"])
        XCTAssertEqual(d.first { $0.name == "efaas.local" }?.url, "http://efaas.local")
    }

    func testCaddyAdminConfig() {
        let json = """
        {"apps":{"http":{"servers":{"srv0":{"listen":[":80"],"routes":[
          {"@id":"devtop-shop-local","match":[{"host":["shop.local"]}],"handle":[{"handler":"reverse_proxy","upstreams":[{"dial":"127.0.0.1:4000"}]}]},
          {"match":[{"host":["api.local"]}],"handle":[{"handler":"subroute","routes":[{"handle":[{"handler":"reverse_proxy","upstreams":[{"dial":"localhost:8100"}]}]}]}]}
        ]}}}}}
        """
        let d = Domains.caddyConfig(Data(json.utf8))
        XCTAssertEqual(d.map(\.name), ["shop.local", "api.local"])
        XCTAssertEqual(d.map(\.port), [4000, 8100])
        XCTAssertEqual(d.map(\.ours), [true, false])
        XCTAssertEqual(CaddyAdmin.server(Data(json.utf8)), "srv0")
        XCTAssertEqual(CaddyAdmin.id("Shop.Local"), "devtop-shop-local")
    }

    func testTraefikAPI() {
        let routers = #"[{"rule":"Host(`a.local`)","service":"a","provider":"file"},{"rule":"Host(`d.local`)","service":"d@docker","provider":"docker"}]"#
        let services = #"[{"name":"a@file","loadBalancer":{"servers":[{"url":"http://host.docker.internal:4000"}]}}]"#
        let d = Domains.traefikAPI(routers: Data(routers.utf8), services: Data(services.utf8))
        XCTAssertEqual(d.map(\.name), ["a.local"]); XCTAssertEqual(d.first?.port, 4000)
    }

    func testHerdProxies() throws {
        let dir = NSTemporaryDirectory() + "herd-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try "server { listen 127.0.0.1:443 ssl; location / { proxy_pass http://127.0.0.1:4000; } }".write(toFile: dir + "/shop.test", atomically: true, encoding: .utf8)
        try "server { fastcgi_pass unix:/x/herd82.sock; }".write(toFile: dir + "/blog.test", atomically: true, encoding: .utf8)
        let d = Domains.herdProxies(dir)
        XCTAssertEqual(d.map(\.name), ["shop.test"]); XCTAssertEqual(d.first?.port, 4000); XCTAssertEqual(d.first?.url, "https://shop.test")
    }

    func testMergeKeepsDevtopHostsNamesWithoutRoutes() {
        let routes = [LocalDomain(name: "mail.local", via: .caddy, proxyPort: 80, container: "mailpit")]
        let d = Domains.merge(hosts: Hosts.local(hosts), tlds: [], routes: routes)
        XCTAssertEqual(d.map(\.name), ["api.local", "mail.local"])
        XCTAssertEqual(d.first { $0.name == "api.local" }?.port, 8100)
        XCTAssertEqual(d.first { $0.name == "mail.local" }?.resolves, true)
        XCTAssertEqual(d.first { $0.name == "api.local" }?.url, "http://api.local:8100")
    }
}
