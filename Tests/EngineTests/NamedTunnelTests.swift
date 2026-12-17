import XCTest
@testable import Engine

final class NamedTunnelTests: XCTestCase {
    func testConfigServesLinksThatAreOn() {
        let y = CloudflareAccount.config(tunnel: "abc", links: [
            PermanentLink(hostname: "shop.example.com", port: 4000, hostHeader: "shop.test", name: "shop"),
            PermanentLink(hostname: "old.example.com", port: 4001, name: "old", on: false)])
        XCTAssertTrue(y.contains("hostname: shop.example.com\n    service: http://127.0.0.1:4000\n    originRequest:\n      httpHostHeader: shop.test"))
        XCTAssertFalse(y.contains("old.example.com"))
        XCTAssertTrue(y.hasSuffix("  - service: http_status:404\n"))
    }
    func testFindsItsTunnelInTheList() throws {
        XCTAssertEqual(try CloudflareAccount.id(inList: #"[{"id":"a","name":"other"},{"id":"b","name":"devtop"}]"# + "\n"), "b")
        XCTAssertNil(try CloudflareAccount.id(inList: "[]\n"))
        XCTAssertNil(try CloudflareAccount.id(inList: "null\n"))
        // Unreadable isn't "no tunnel": making it again fails with "tunnel with name already exists".
        XCTAssertThrowsError(try CloudflareAccount.id(inList: #"[{"id":"b","name":"devtop"}]"# + "\n2026-12-17T07:32:53Z WRN Your version 2026.12.0 is outdated."))
    }
    func testSaysOnlyWhyItFailed() {
        XCTAssertEqual(CloudflareAccount.reason("2026-12-17T07:32:37Z WRN Your version 2026.12.0 is outdated. We recommend upgrading it to 2026.12.1\nfailed to create tunnel: tunnel with name already exists\n"),
                       "failed to create tunnel: tunnel with name already exists")
        XCTAssertEqual(CloudflareAccount.reason("2026-12-17T07:32:37Z ERR no connection\n"), "no connection")
    }
    /// Against the real cloudflared and account, read only: DEVTOP_LIVE=1 swift test --filter testLiveTunnel
    func testLiveTunnel() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DEVTOP_LIVE"] == "1")
        let r = CloudflareAccount.run(["tunnel", "list", "--output", "json", "--name", CloudflareAccount.tunnelName])
        XCTAssertTrue(r.ok); print("LIVE warned:", r.text.contains("outdated"), "found:", try CloudflareAccount.existing() != nil)
    }
    func testReadsTheNameCloudflaredRouted() {
        XCTAssertEqual(CloudflareAccount.routedName("2026-12-07T10:00:00Z INF Added CNAME shop.example.com which will route to this tunnel tunnelID=abc"), "shop.example.com")
        XCTAssertEqual(CloudflareAccount.routedName("INF shop.example.com is already configured to route to your tunnel tunnelID=abc"), "shop.example.com")
    }
}

final class SharingToolTests: XCTestCase {
    func testReadsTheNewerVersion() {
        XCTAssertEqual(SharingTool.newer(in: #"{"formulae":[{"name":"cloudflared","installed_versions":["2026.11.0"],"current_version":"2026.12.0"}],"casks":[]}"#), "2026.12.0")
        XCTAssertEqual(SharingTool.newer(in: "==> Auto-updating Homebrew...\n" + #"{"formulae":[{"name":"cloudflared","current_version":"2026.12.1"}],"casks":[]}"#), "2026.12.1")
        XCTAssertNil(SharingTool.newer(in: #"{"formulae":[],"casks":[]}"#))
        XCTAssertEqual(SharingTool.newer(in: #"{"formulae":[],"casks":[{"name":"ngrok","installed_versions":["3.39.13"],"current_version":"3.39.14,joWxA3PXbcd"}]}"#), "3.39.14")
    }
}

final class LiveToolStatusTests: XCTestCase {
    /// What this Mac's own tools say, read only: DEVTOP_LIVE=1 swift test --filter testLiveStatus
    func testLiveStatus() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DEVTOP_LIVE"] == "1")
        for t in SharingTool.allCases { print("LIVE", t.rawValue, t.status()) }
    }
}

final class ConnectorHandoverTests: XCTestCase {
    /// Links added one right after another: only the newest connector may stay, since an older one answers 404 for
    /// names it doesn't know.
    func testQuickChangesLeaveOneConnector() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("connector-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = dir.appendingPathComponent("cloudflared").path, pids = dir.appendingPathComponent("pids").path
        try "#!/bin/sh\necho $$ >> '\(pids)'\nsleep 0.6\necho 'INF Registered tunnel connection'\nexec sleep 30\n".write(toFile: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake)
        let c = TunnelConnector(binary: fake), config = dir.appendingPathComponent("c.yml").path
        func alive() -> [Int32] { ((try? String(contentsOfFile: pids, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { Int32($0) }.filter { kill($0, 0) == 0 } }
        func settle(_ s: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        try c.start(configPath: config); settle(1.5)
        XCTAssertEqual(alive().count, 1)
        let first = c.pid
        try c.start(configPath: config); settle(0.2); try c.start(configPath: config); settle(0.2)
        XCTAssertTrue(alive().contains(first ?? 0), "the first keeps serving until the newest has connected")
        settle(2)
        XCTAssertEqual(alive(), [c.pid].compactMap { $0 })
        try c.start(configPath: config); settle(0.2); c.stop(); settle(0.8)
        XCTAssertEqual(alive(), [])
    }

    /// A connector that was replaced or stopped leaves a closed pipe behind. Reading it on took a whole core for 44
    /// minutes on 18 December 2026, until Devtop was restarted.
    func testAnEndedConnectorCostsNothing() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("connector-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = dir.appendingPathComponent("cloudflared").path
        try "#!/bin/sh\necho 'INF Registered tunnel connection'\nexec sleep 30\n".write(toFile: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake)
        let c = TunnelConnector(binary: fake), config = dir.appendingPathComponent("c.yml").path
        func settle(_ s: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func used() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        try c.start(configPath: config); settle(0.6); try c.start(configPath: config); settle(0.8) // replaced
        var before = used(); settle(1)
        XCTAssertLessThan(used() - before, 0.3, "after replacing one")
        c.stop(); settle(0.4)
        before = used(); settle(1)
        XCTAssertLessThan(used() - before, 0.3, "after stopping")
    }

    /// Every reader goes through `onOutput`, which ends with its program.
    func testNothingReadsAPipeByHand() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        for case let f as URL in FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)! where f.pathExtension == "swift" && f.lastPathComponent != "PipeReading.swift" {
            let text = try String(contentsOf: f, encoding: .utf8)
            XCTAssertFalse(text.contains("readabilityHandler = {"), "\(f.lastPathComponent) sets a readabilityHandler: use onOutput")
        }
    }
}
