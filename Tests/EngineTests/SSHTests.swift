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
