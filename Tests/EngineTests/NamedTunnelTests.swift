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
