import Engine
import XCTest
@testable import LocalDomains
import SwiftASN1
import X509

final class LocalDomainsTests: XCTestCase {
    func route(_ d: String, _ t: String = "http://127.0.0.1:3000", enabled: Bool = true) -> DomainRoute {
        DomainRoute(domain: d, target: t, enabled: enabled)
    }

    func testMatchingPrefersExactThenOneLabelWildcard() {
        let rs = [route("*.shop.test", "http://127.0.0.1:1"), route("api.shop.test", "http://127.0.0.1:2"), route("off.test", enabled: false)]
        XCTAssertEqual(DomainName.match("API.shop.test.:443", in: rs)?.target, "http://127.0.0.1:2")
        XCTAssertEqual(DomainName.match("tenant.shop.test", in: rs)?.target, "http://127.0.0.1:1")
        XCTAssertNil(DomainName.match("shop.test", in: rs))
        XCTAssertNil(DomainName.match("a.b.shop.test", in: rs))
        XCTAssertNil(DomainName.match("off.test", in: rs))
    }

    func testDomainValidation() {
        XCTAssertTrue(DomainName.valid("app.test"))
        XCTAssertTrue(DomainName.valid("admin.example.com"))
        XCTAssertTrue(DomainName.valid("*.app.test", wildcard: true))
        XCTAssertFalse(DomainName.valid("*.app.test"))
        XCTAssertFalse(DomainName.valid("app"))
        XCTAssertFalse(DomainName.valid("-a.test"))
        XCTAssertFalse(DomainName.valid("a_b.test"))
        XCTAssertFalse(DomainName.valid("127.0.0.1"))
        XCTAssertFalse(DomainName.valid("a.*.test", wildcard: true))
        XCTAssertEqual(DomainName.suggestion("/Users/me/dev/My Shop_v2"), "my-shop-v2.test")
        XCTAssertEqual(DomainName.list("a.test, b.test;\nA.test  c.test"), ["a.test", "b.test", "c.test"])
        XCTAssertEqual(DomainName.resolverName("*.shop.test"), "shop.test")
    }

    func testPathRoutesUseLongestPrefix() {
        var r = route("shop.test")
        r.paths = [PathRoute(prefix: "/api", target: "http://127.0.0.1:8100"), PathRoute(prefix: "/api/v2", target: "http://127.0.0.1:8200")]
        XCTAssertEqual(r.target(forPath: "/api"), "http://127.0.0.1:8100")
        XCTAssertEqual(r.target(forPath: "/api/users"), "http://127.0.0.1:8100")
        XCTAssertEqual(r.target(forPath: "/api/v2/x"), "http://127.0.0.1:8200")
        XCTAssertEqual(r.target(forPath: "/apiary"), "http://127.0.0.1:3000")
        XCTAssertEqual(r.localPort, 3000)
        XCTAssertTrue(r.problems().isEmpty)
        r.target = "ftp://x"; r.tls = .custom
        XCTAssertEqual(r.problems().count, 2)
    }

    func testUpstreamURIJoinsPathsAndQueries() {
        let t = URLComponents(string: "http://127.0.0.1:3000/base/?k=1")!
        XCTAssertEqual(Proxy.upstreamURI(target: t, request: "/x?y=2"), "/base/x?k=1&y=2")
        XCTAssertEqual(Proxy.upstreamURI(target: URLComponents(string: "http://h")!, request: "/a/b"), "/a/b")
        XCTAssertEqual(Proxy.upstreamURI(target: URLComponents(string: "http://h/p")!, request: "/"), "/p/")
    }

    func testDNSAnswers() {
        let q = DNS.query("Shop.test", id: 0x1234)
        let question = DNS.question(q)
        XCTAssertEqual(question?.name, "shop.test")
        XCTAssertEqual(question?.type, 1)
        let a = DNS.answer(q, question!, ipv4: [127, 77, 0, 1])
        XCTAssertEqual(Array(a[0..<2]), [0x12, 0x34])
        XCTAssertEqual(a[2] & 0x80, 0x80)          // a response
        XCTAssertEqual(a[2] & 0x04, 0x04)          // authoritative
        XCTAssertEqual(DNS.addresses(a), ["127.77.0.1"])
        var aaaa = q; aaaa[aaaa.count - 3] = 28    // AAAA: no records, no error
        let empty = DNS.answer(aaaa, DNS.question(aaaa)!, ipv4: [127, 0, 0, 1])
        XCTAssertEqual(empty[7], 0)
        XCTAssertEqual(empty[3] & 0x0f, 0)
        XCTAssertNil(DNS.question([1, 2, 3]))
    }

    func testDNSServerAnswersOwnNamesOnly() {
        let dir = NSTemporaryDirectory() + UUID().uuidString
        let store = RouteStore(path: dir + "/routes.json")
        try? store.add(route("shop.test"))
        var s = LocalDomainsSettings(); s.upstreams = ["127.0.0.1#1"] // nothing there: unknown names fail fast
        let server = DNSServer(store: store, settings: s, address: { "127.77.0.1" })
        let done = expectation(description: "answers")
        done.expectedFulfillmentCount = 3
        server.handle(DNS.query("shop.test")) { r in XCTAssertEqual(DNS.addresses(r), ["127.77.0.1"]); done.fulfill() }
        server.handle(DNS.query("devtop.test")) { r in XCTAssertEqual(DNS.addresses(r), ["127.77.0.1"]); done.fulfill() }
        server.handle(DNS.query("other.test")) { r in XCTAssertEqual(r[3] & 0x0f, 3); done.fulfill() }
        wait(for: [done], timeout: 10)
    }

    func testStoreRefusesDuplicatesAndReservedNames() throws {
        let dir = NSTemporaryDirectory() + UUID().uuidString
        let store = RouteStore(path: dir + "/routes.json")
        let a = try store.add(route("Shop.Test"))
        XCTAssertEqual(a.domain, "shop.test")
        XCTAssertThrowsError(try store.add(route("shop.test"))) { XCTAssertEqual($0 as? RouteStore.Failure, .duplicate("shop.test")) }
        XCTAssertThrowsError(try store.add(route("devtop.test"))) { XCTAssertEqual($0 as? RouteStore.Failure, .reserved) }
        var b = a; b.target = "http://127.0.0.1:4000"
        try store.update(b)
        XCTAssertEqual(RouteStore(path: dir + "/routes.json").all.first?.target, "http://127.0.0.1:4000")
        let mode = (try FileManager.default.attributesOfItem(atPath: dir + "/routes.json")[.posixPermissions] as? Int)
        XCTAssertEqual(mode, 0o600)
        try store.remove(a.id)
        XCTAssertTrue(store.all.isEmpty)
    }

    func testAuthorityAddsNetworkAddresses() throws {
        let auth = Authority(folder: NSTemporaryDirectory() + UUID().uuidString)
        let made = try auth.issue("shop.test", ips: ["192.168.1.24", "not-an-ip"])
        let cert = try Certificate(pemEncoded: made.pem)
        let names = try XCTUnwrap(cert.extensions.subjectAlternativeNames)
        XCTAssertTrue(names.contains(.ipAddress(ASN1OctetString(contentBytes: [192, 168, 1, 24]))))
        XCTAssertTrue(names.contains(.dnsName("shop.test")))
        XCTAssertEqual(names.count, 2)
    }

    func testAuthorityIssuesWildcardWithApexAndValidatesCustom() throws {
        let dir = NSTemporaryDirectory() + UUID().uuidString
        let auth = Authority(folder: dir)
        let made = try auth.issue("*.shop.test")
        XCTAssertNoThrow(try Authority.validate(certificate: made.pem, key: made.key, domain: "*.shop.test"))
        XCTAssertNoThrow(try Authority.validate(certificate: made.pem, key: made.key, domain: "shop.test"))
        XCTAssertNoThrow(try Authority.validate(certificate: made.pem, key: made.key, domain: "a.shop.test"))
        XCTAssertThrowsError(try Authority.validate(certificate: made.pem, key: made.key, domain: "a.b.shop.test"))
        let other = try auth.issue("other.test")
        XCTAssertThrowsError(try Authority.validate(certificate: made.pem, key: other.key, domain: "shop.test"))
        XCTAssertEqual(auth.info()?.name, "Devtop Local CA")
        let keyMode = try FileManager.default.attributesOfItem(atPath: dir + "/devtop-local-ca-key.pem")[.posixPermissions] as? Int
        XCTAssertEqual(keyMode, 0o600)
        // A certificate for a route is reused from disk.
        let r = route("shop.test")
        let first = try auth.local(r.domain), again = try auth.local(r.domain)
        XCTAssertEqual(first.notAfter, again.notAfter)
    }

    func testHelperRefusesUnsafeStates() {
        let ok = HelperState(address: "127.77.0.1", httpTarget: 8180, httpsTarget: 8143, dnsPort: 8153, resolvers: ["shop.test"])
        XCTAssertTrue(LocalDomainsHelper.problems(ok).isEmpty)
        var s = ok; s.address = "127.0.0.1"; XCTAssertFalse(LocalDomainsHelper.problems(s).isEmpty)
        s = ok; s.address = "10.0.0.1"; XCTAssertFalse(LocalDomainsHelper.problems(s).isEmpty)
        s = ok; s.httpTarget = 80; XCTAssertFalse(LocalDomainsHelper.problems(s).isEmpty)
        s = ok; s.httpsTarget = nil; XCTAssertFalse(LocalDomainsHelper.problems(s).isEmpty)
        s = ok; s.resolvers = ["../../etc/passwd"]; XCTAssertFalse(LocalDomainsHelper.problems(s).isEmpty)
        s = ok; s.resolvers = ["shop.test/x"]; XCTAssertFalse(LocalDomainsHelper.problems(s).isEmpty)
        XCTAssertTrue(LocalDomainsHelper.resolverFile("shop.test", dnsPort: 8153).hasPrefix(LocalDomainsHelper.marker))
        XCTAssertTrue(LocalDomainsHelper.rules(address: "127.77.0.1", http: 8180, https: 8143).contains("to 127.77.0.1 port 80 -> 127.77.0.1 port 8180"))
        XCTAssertFalse(LocalDomainsHelper.rules(address: "127.77.0.1", http: 8180, https: 8143).contains("-> 127.0.0.1"), "127.0.0.1:8180 must not be a redirect target")
    }

    func testKubernetesEnvironmentCommand() {
        let e = StackEnvironment.kubernetes(name: "Staging", context: "minikube", namespace: "my ns", resource: "svc/api", localPort: 9000, remotePort: 80, domain: nil, https: nil)
        XCTAssertEqual(e.parts.first?.command, "kubectl --context minikube -n 'my ns' port-forward svc/api 9000:80")
        XCTAssertEqual(e.parts.first?.port, 9000)
    }

    func testStacksWithoutNewFieldsStillDecode() throws {
        let old = #"[{"root":"/a","parts":[{"name":"web","folder":"","command":"npm run dev","port":3000}]}]"#
        let s = try JSONDecoder().decode([Stack].self, from: Data(old.utf8))
        XCTAssertNil(s[0].autoStart)
        XCTAssertNil(s[0].parts[0].env)
    }

    func testProjectConfigReadsLocalDockFiles() {
        let c = ProjectConfig.parse("""
        # LocalDock project
        name: sample
        command: npm
        args: [run, dev, "--", --port, "4000"]
        env:
          APP_ENV: local
          QUOTED: "a b"
        port: 4000
        domain: Sample.test
        domains:
          - auth.sample.test
          - sample.test
        ssl_enabled: true
        auto_start: yes
        """)
        XCTAssertEqual(c.name, "sample")
        XCTAssertEqual(c.commandLine, "npm run dev -- --port 4000")
        XCTAssertEqual(c.env, ["APP_ENV": "local", "QUOTED": "a b"])
        XCTAssertEqual(c.port, 4000)
        XCTAssertEqual(c.domains, ["sample.test", "auth.sample.test"])
        XCTAssertEqual(c.https, true)
        XCTAssertEqual(c.autoStart, true)
        XCTAssertEqual(c.part?.port, 4000)
        XCTAssertEqual(ProjectConfig.parse("command: go\nargs: run .\nssl_mode: none\nssl_enabled: true").https, false)
    }

    func testLocalDockImport() throws {
        let dir = NSTemporaryDirectory() + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let db = dir + "/localdock.db"
        let sql = """
        CREATE TABLE routes (id TEXT, domain TEXT, target TEXT, enabled INT, ssl_enabled INT, ssl_mode TEXT, cert_path TEXT, key_path TEXT, preserve_host INT, allow_insecure_upstream INT, path_routes_json TEXT, created_at TEXT, updated_at TEXT);
        CREATE TABLE projects (id TEXT, name TEXT, path TEXT, command TEXT, args_json TEXT, env_json TEXT, port INT, domain TEXT, ssl_enabled INT, ssl_mode TEXT, auto_start INT, status TEXT, pid INT, route_id TEXT, created_at TEXT, updated_at TEXT);
        CREATE TABLE project_environments (id TEXT, project_id TEXT, name TEXT, kind TEXT, path TEXT, command TEXT, args_json TEXT, env_json TEXT, port INT, domain TEXT, ssl_enabled INT, ssl_mode TEXT, auto_start INT, kube_context TEXT, kube_namespace TEXT, kube_resource TEXT, kube_local_port INT, kube_remote_port INT, created_at TEXT, updated_at TEXT);
        INSERT INTO projects VALUES ('p1','shop','/Users/me/dev/shop','npm','["run","dev"]','{"A":"1"}',4000,'shop.test',1,'auto_local_ca',1,'stopped',0,'r1','','');
        INSERT INTO routes VALUES ('r1','shop.test','http://127.0.0.1:4000',0,1,'auto_local_ca','','',1,0,'[]','','');
        INSERT INTO routes VALUES ('r2','auth.shop.test','http://127.0.0.1:4000',0,1,'auto_local_ca','','',1,0,'[]','','');
        INSERT INTO routes VALUES ('r3','staging.test','https://staging.example.com',1,0,'none','','',0,1,'[{"prefix":"/api","target":"http://127.0.0.1:8100"}]','','');
        INSERT INTO project_environments VALUES ('e1','p1','Staging','kubernetes','','','[]','{}',9000,'staging.shop.test',1,'auto_local_ca',0,'minikube','default','svc/shop',9000,80,'','');
        """
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3"); p.arguments = [db, sql]
        try p.run(); p.waitUntilExit()
        LocalDockImport.database = db
        setenv("DEVTOP_DOMAINS_DIR", dir + "/domains", 1)
        defer { unsetenv("DEVTOP_DOMAINS_DIR") }
        let store = RouteStore(path: dir + "/routes.json")
        let n = LocalDockImport.runOnce(into: store, stacksFile: dir + "/stacks.json")
        XCTAssertEqual(n.projects, 1)
        XCTAssertEqual(n.routes, 3)
        let stack = StackFile.load().first
        XCTAssertEqual(stack?.parts.first?.command, "npm run dev")
        XCTAssertEqual(stack?.parts.first?.env, ["A": "1"])
        XCTAssertEqual(stack?.autoStart, true)
        XCTAssertEqual(stack?.environments?.first?.kind, .kubernetes)
        XCTAssertEqual(stack?.environments?.first?.parts.first?.command, "kubectl --context minikube -n default port-forward svc/shop 9000:80")
        let shop = store.all.first { $0.domain == "shop.test" }, auth = store.all.first { $0.domain == "auth.shop.test" }
        XCTAssertEqual(shop?.project, "/Users/me/dev/shop")
        XCTAssertEqual(shop?.enabled, true)
        XCTAssertEqual(auth?.project, "/Users/me/dev/shop")
        XCTAssertEqual(store.all.first { $0.domain == "staging.test" }?.paths.first?.prefix, "/api")
        XCTAssertEqual(store.all.first { $0.domain == "staging.test" }?.insecureUpstream, true)
        // Only once.
        XCTAssertEqual(LocalDockImport.runOnce(into: store, stacksFile: dir + "/stacks.json").routes, 0)
    }
}
