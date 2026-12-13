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
    func testReadsTheNameCloudflaredRouted() {
        XCTAssertEqual(CloudflareAccount.routedName("2026-12-07T10:00:00Z INF Added CNAME shop.example.com which will route to this tunnel tunnelID=abc"), "shop.example.com")
        XCTAssertEqual(CloudflareAccount.routedName("INF shop.example.com is already configured to route to your tunnel tunnelID=abc"), "shop.example.com")
    }
}

final class SharingToolTests: XCTestCase {
    func testReadsTheNewerVersion() {
        XCTAssertEqual(SharingTool.newer(in: #"{"formulae":[{"name":"cloudflared","installed_versions":["2026.11.0"],"current_version":"2026.12.0"}],"casks":[]}"#), "2026.12.0")
        XCTAssertNil(SharingTool.newer(in: #"{"formulae":[],"casks":[]}"#))
        XCTAssertEqual(SharingTool.newer(in: #"{"formulae":[],"casks":[{"name":"ngrok","installed_versions":["3.39.13"],"current_version":"3.39.14,joWxA3PXbcd"}]}"#), "3.39.14")
    }
}
