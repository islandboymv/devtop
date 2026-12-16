import XCTest
@testable import Engine

final class SSHTests: XCTestCase {
    func testConfigHostsWithIncludesAndDefaults() throws {
        let dir = NSTemporaryDirectory() + "ssh-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir + "/conf.d", withIntermediateDirectories: true)
        try """
        Include \(dir)/conf.d/*
        Host web 203.0.113.5
          HostName 203.0.113.5
          User deploy
          LocalForward 5433 localhost:5432
        Host db-*
          User admin
          ProxyJump web
        Host db-main
          HostName 10.0.0.4
        Host *
          User fallback
          Port 2222
        """.write(toFile: dir + "/config", atomically: true, encoding: .utf8)
        try "Host \"staging\"\n  HostName=staging.example.com\n".write(toFile: dir + "/conf.d/work", atomically: true, encoding: .utf8)

        let hosts = SSHConfig.hosts(file: dir + "/config")
        XCTAssertEqual(hosts.map(\.alias), ["staging", "web", "db-main"])
        let web = try XCTUnwrap(hosts.first { $0.alias == "web" })
        XCTAssertEqual(web.user, "deploy"); XCTAssertEqual(web.port, 2222)
        XCTAssertEqual(web.forwards, [SSHForward(local: 5433, remoteHost: "localhost", remotePort: 5432)])
        let db = try XCTUnwrap(hosts.first { $0.alias == "db-main" })
        XCTAssertEqual(db.user, "admin"); XCTAssertEqual(db.jump, "web"); XCTAssertEqual(db.address, "10.0.0.4")
        XCTAssertEqual(hosts.first?.hostName, "staging.example.com")
        XCTAssertEqual(hosts.first?.user, "fallback")
    }

    func testForwardsAndTunnelCommands() {
        XCTAssertEqual(SSHForward.parse("127.0.0.1:5433:db.internal:5432"), SSHForward(local: 5433, remoteHost: "db.internal", remotePort: 5432))
        XCTAssertEqual(SSHForward.parse("6380 localhost:6379")?.phrase, "6380 → localhost:6379")
        let f = SSHForward(local: 5433, remotePort: 5432)
        let cmd = SSHConfig.tunnelCommand(host: "web", f)
        XCTAssertTrue(cmd.contains("ExitOnForwardFailure=yes") && cmd.contains("BatchMode=yes"))
        let back = SSHConfig.tunnel(in: cmd)
        XCTAssertEqual(back?.host, "web"); XCTAssertEqual(back?.forward, f)
        XCTAssertNil(SSHConfig.tunnel(in: "php artisan serve"))
    }

    func testReachUsesNoLogin() throws {
        // A local listener stands in for a server: reaching it only opens and closes a connection.
        let l = try XCTUnwrap(LocalListener())
        XCTAssertNotNil(SSHConfig.reach(SSHHost(alias: "local", hostName: "127.0.0.1", port: l.port)))
        XCTAssertNil(SSHConfig.reach(SSHHost(alias: "behind", jump: "web")))
    }
}

/// A TCP listener on a free local port, for the length of a test.
final class LocalListener {
    let fd: Int32, port: UInt16
    init?() {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        self.fd = fd
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1"); a.sin_port = 0
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &a) { p in p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(fd, $0, len) == 0 && listen(fd, 4) == 0 && getsockname(fd, $0, &len) == 0 } }
        guard ok else { close(fd); return nil }
        port = UInt16(bigEndian: a.sin_port)
    }
    deinit { close(fd) }
}

/// Servers used before, saving one, what ssh says, what a server answers, keys and deploy workflows: all made up.
final class SSHServersTests: XCTestCase {
    var dir = ""
    override func setUp() { dir = NSTemporaryDirectory() + "sshs-\(UUID().uuidString.prefix(8))"; try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
    override func tearDown() { SSHServer.config = nil; try? FileManager.default.removeItem(atPath: dir) }
    func write(_ p: String, _ t: String) { try! FileManager.default.createDirectory(atPath: (dir + "/" + p as NSString).deletingLastPathComponent, withIntermediateDirectories: true); try! t.write(toFile: dir + "/" + p, atomically: true, encoding: .utf8) }
    func read(_ p: String) -> String { (try? String(contentsOfFile: dir + "/" + p, encoding: .utf8)) ?? "" }

    func testServersUsedBefore() {
        write("known_hosts", """
        # a note
        github.com ssh-ed25519 G
        203.0.113.5 ssh-ed25519 A
        203.0.113.5 ssh-rsa B
        192.168.1.20 ssh-ed25519 C
        [old.example.com]:2222 ssh-ed25519 D
        |1|abc=|def= ssh-ed25519 E
        203.0.113.9 ssh-ed25519 F
        bakery.example.com ssh-ed25519 F
        kiln.example.com,203.0.113.30 ssh-ed25519 H
        203.0.113.40 ssh-ed25519 I
        """)
        let k = SSHKnown.servers(file: dir + "/known_hosts", saved: [SSHHost(alias: "orchard", hostName: "203.0.113.40")])
        XCTAssertEqual(k.map(\.id), ["kiln.example.com", "bakery.example.com", "old.example.com:2222", "203.0.113.5", "192.168.1.20"], "latest first, your own network last, code hosts and saved ones out")
        XCTAssertEqual(k.last?.local, true)
    }

    func testSavingKeepsTheRestOfTheFile() throws {
        let f = dir + "/config"
        write("config", "Host old\n  HostName 203.0.113.1\n\n# for every server\nHost *\n  User fallback\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f)
        try SSHConfig.add(SSHHost(alias: "kiln", hostName: "203.0.113.9", user: "deploy", port: 2222, identity: "~/.ssh/kiln"), file: f)
        XCTAssertEqual(read("config"), "Host old\n  HostName 203.0.113.1\n\nHost kiln\n  HostName 203.0.113.9\n  User deploy\n  Port 2222\n  IdentityFile ~/.ssh/kiln\n  IdentitiesOnly yes\n\n# for every server\nHost *\n  User fallback\n")
        XCTAssertEqual(SSHConfig.hosts(file: f).first { $0.alias == "kiln" }?.user, "deploy", "before Host *, so its own user counts")
        XCTAssertTrue(read("config.before-devtop").hasPrefix("Host old"))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: f)[.posixPermissions] as? Int, 0o600)
        XCTAssertThrowsError(try SSHConfig.add(SSHHost(alias: "kiln", hostName: "x"), file: f))
        XCTAssertThrowsError(try SSHConfig.add(SSHHost(alias: "a", hostName: "x\n  ProxyCommand evil"), file: f))
        XCTAssertThrowsError(try SSHConfig.add(SSHHost(alias: "-oProxyCommand", hostName: "x"), file: f))
        try SSHConfig.add(SSHHost(alias: "first", hostName: "203.0.113.2"), file: dir + "/new/config")
        XCTAssertEqual(read("new/config"), "Host first\n  HostName 203.0.113.2\n")
    }

    func testWhatSSHSays() {
        let h = SSHHost(alias: "kiln", hostName: "203.0.113.9")
        let said: [(String, SSHTrouble.Kind)] = [("root@203.0.113.9: Permission denied (publickey).", .denied), ("Host key verification failed.", .newServer),
            ("@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @\nHost key verification failed.", .changedKey), ("ssh: connect to host 203.0.113.9 port 22: Operation timed out", .silent),
            ("ssh: connect to host 203.0.113.9 port 22: Connection refused", .refused), ("ssh: Could not resolve hostname kiln: nodename nor servname", .noSuchName),
            ("Received disconnect from 203.0.113.9 port 22:2: Too many authentication failures", .tooMany), ("something new", .other)]
        for (t, k) in said { XCTAssertEqual(SSHTrouble.read(t, h).kind, k, t) }
    }

    func testWhatAServerAnswers() throws {
        let now = Date(timeIntervalSince1970: 1_796_000_000) // 29 Nov 2026
        let h = try XCTUnwrap(ServerHealth.parse("""
        Welcome to the bakery!
        @system
        Ubuntu 26.04 LTS
        Linux 7.0.0
        @uptime
        90061.5
        @load
        5.10
        @cores
        2
        @memory
        MemTotal:        4000000 kB
        MemAvailable:     200000 kB
        @disk
        Filesystem 1024-blocks Used Available Capacity Mounted on
        tmpfs 4000000 10 10 1% /run
        /dev/vda1 80000000 77000000 100 97% /
        /dev/vda1 80000000 77000000 100 97% /var/lib/docker/overlay2
        /dev/vda15 100000 6000 90000 6% /boot/efi
        /dev/sdb 90000000 9000000 100 10% /mnt/flour
        @reboot
        yes
        @updates
        14 updates can be applied immediately.
        3 of these updates are standard security updates.
        @failed
        oven.service loaded failed failed The oven
        ● kiln.service loaded failed failed The kiln
        @containers
        web|running|Up 2 days (healthy)|bakery/web:1
        queue|exited|Exited (1) 3 hours ago|bakery/web:1
        once|exited|Exited (0) 3 hours ago|bakery/job:1
        @ports
        LISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=1,fd=3))
        LISTEN 0 128 [::]:22 [::]:* users:(("sshd",pid=1,fd=4))
        LISTEN 0 244 127.0.0.1:5432 0.0.0.0:* users:(("postgres",pid=9,fd=5))
        @certificates
        notAfter=Dec  4 10:00:00 2026 GMT|subject=CN = bakery.example.com|/etc/letsencrypt/live/bakery/cert.pem
        @end
        """, now: now))
        XCTAssertEqual(h.system, "Ubuntu 26.04 LTS"); XCTAssertEqual(h.uptime, 90061.5); XCTAssertEqual(h.disks.map(\.mount), ["/", "/mnt/flour"])
        XCTAssertEqual(h.failed, ["oven.service", "kiln.service"]); XCTAssertEqual(h.security, 3); XCTAssertEqual(h.updates, 14)
        XCTAssertEqual(h.ports, [.init(port: 22, program: "sshd", open: true), .init(port: 5432, program: "postgres", open: false)]); XCTAssertEqual(h.services.map(\.name), ["PostgreSQL"])
        let f = h.findings.map(\.text)
        for x in ["The disk is 96% full", "oven.service has failed", "The container queue stopped with an error", "Almost no memory is left", "3 security updates waiting", "It needs a restart to finish an update"] { XCTAssertTrue(f.contains(x), "\(x) in \(f)") }
        XCTAssertTrue(f.contains { $0.hasPrefix("The certificate for bakery.example.com ends in") }, "\(f)")
        XCTAssertFalse(f.contains { $0.contains("once") })
        XCTAssertNil(ServerHealth.parse("This account is restricted."))
    }

    func testPortsOfAMac() {
        let h = ServerHealth.parse("@ports\ntcp4  0  0  127.0.0.1.5432  *.*  LISTEN\ntcp46  0  0  *.8080  *.*  LISTEN\n@end\n")
        XCTAssertEqual(h?.ports, [.init(port: 5432, program: nil, open: false), .init(port: 8080, program: nil, open: true)])
    }

    func testDeployWorkflows() {
        XCTAssertNil(DeployServer.hint(dir, servers: []))
        write(".github/workflows/test.yml", "run: npm test\n# ssh is not used\nuses: webfactory/ssh-agent\n")
        XCTAssertNil(DeployServer.hint(dir, servers: ["203.0.113.5"]))
        write(".github/workflows/deploy.yml", "run: |\n  ssh -i key \"$USER@203.0.113.50\" '/srv/bakery/deploy.sh'\n")
        XCTAssertEqual(DeployServer.hint(dir, servers: ["203.0.113.5"]), .init(workflow: "deploy.yml", server: nil, folder: "/srv/bakery"), "another server's address isn't this one")
        XCTAssertEqual(DeployServer.hint(dir + "/web", servers: ["203.0.113.50"])?.server, "203.0.113.50", "the repository may be the folder above")
    }

    /// A real ssh server of its own on this Mac, with made-up keys.
    func testSigningInForReal() throws {
        func tool(_ t: String, _ a: [String]) -> Int32 { GitCLI.launch(t, a, environment: ProcessInfo.processInfo.environment, timeout: 20).status }
        for k in ["host", "kiln", "wrong"] { XCTAssertEqual(tool("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", k == "wrong" ? "secret" : "", "-C", k, "-f", dir + "/" + k]), 0) }
        write("authorized", read("kiln.pub"))
        let s = socket(AF_INET, SOCK_STREAM, 0); var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1"); var n = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = Darwin.bind(s, $0, n); _ = getsockname(s, $0, &n) } }
        let port = UInt16(bigEndian: a.sin_port); close(s)
        write("sshd", "Port \(port)\nListenAddress 127.0.0.1\nHostKey \(dir)/host\nAuthorizedKeysFile \(dir)/authorized\nStrictModes no\nUsePAM no\nPidFile none\nPasswordAuthentication no\nKbdInteractiveAuthentication no\n")
        let d = Process(); d.executableURL = URL(fileURLWithPath: "/usr/sbin/sshd"); d.arguments = ["-D", "-f", dir + "/sshd"]; d.standardError = FileHandle.nullDevice
        try d.run(); defer { d.terminate(); d.waitUntilExit() }
        func config(_ key: String) { write("config", "Host kiln\n  HostName 127.0.0.1\n  Port \(port)\n  IdentityFile \(dir)/\(key)\n  IdentitiesOnly yes\n  IdentityAgent none\n  UserKnownHostsFile \(dir)/known\n  GlobalKnownHostsFile /dev/null\n") }
        config("kiln"); SSHServer.config = dir + "/config"
        let h = SSHConfig.hosts(file: dir + "/config")[0]
        var up = false, tries = 0
        while !up, tries < 50 { up = SSHConfig.reach(h)?.time != nil; tries += 1; usleep(100_000) }
        try XCTSkipIf(!up, "sshd doesn't run here")
        guard case .failure(let new) = SSHServer.look(h) else { return XCTFail("an unknown server isn't trusted") }
        XCTAssertEqual(new.kind, .newServer); XCTAssertEqual(read("known"), "", "nothing is remembered without you")
        write("known", "[127.0.0.1]:\(port) " + read("host.pub"))
        switch SSHServer.look(h) {
        case .success(let x): XCTAssertGreaterThan(x.memoryTotal, 1 << 30); XCTAssertFalse(x.disks.isEmpty); XCTAssertFalse(x.system.isEmpty); XCTAssertNotNil(x.uptime);
        case .failure(let t): XCTFail("\(t)")
        }
        if case .failure(let t) = SSHServer.accepts(h, key: dir + "/kiln") { XCTFail("\(t)") }
        config("wrong")
        guard case .failure(let no) = SSHServer.look(h) else { return XCTFail() }; XCTAssertEqual(no.kind, .denied)
        write("known", "[127.0.0.1]:\(port) " + read("wrong.pub"))
        guard case .failure(let other) = SSHServer.look(h) else { return XCTFail() }; XCTAssertEqual(other.kind, .changedKey)
        // A tunnel of its own: to the ssh server itself, and closed again.
        config("kiln"); write("known", "[127.0.0.1]:\(port) " + read("host.pub"))
        let f = SSHForward(local: port &+ 1, remoteHost: "127.0.0.1", remotePort: port)
        XCTAssertNil(SSHServer.open("kiln", f)); XCTAssertNotNil(SSHConfig.reach(SSHHost(alias: "t", hostName: "127.0.0.1", port: f.local))?.time)
        XCTAssertNotNil(SSHServer.open("kiln", f), "its port is taken now")
        _ = tool("/usr/bin/pkill", ["-f", "\(dir)/config"])
        // Keys, as the tools describe them.
        let keys = SSHKey.all(folder: dir); XCTAssertEqual(keys.map(\.name), ["host", "kiln", "wrong"]); XCTAssertEqual(keys[1].type, "Ed25519")
        XCTAssertEqual(SSHKey.passphrase(keys[1]), false); XCTAssertEqual(SSHKey.passphrase(keys[2]), true)
        XCTAssertEqual(keys[1].servers([h]), [h])
    }
}
