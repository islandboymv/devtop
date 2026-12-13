import XCTest
import Engine
@testable import DevtopUI

final class MorningTests: XCTestCase {
    func testOnlyNewsMakesALine() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let ours = CertificateInfo(domain: "shop.test", issuer: "Devtop Local CA", notAfter: now.addingTimeInterval(5 * 86400), path: nil)
        let theirs = CertificateInfo(domain: "api.example.test", issuer: "mkcert", notAfter: now.addingTimeInterval(5 * 86400), path: nil)
        let expired = CertificateInfo(domain: "old.test", issuer: "Devtop Local CA", notAfter: now.addingTimeInterval(-86400 * 2), path: nil)
        let items = Morning.items(behind: [("/dev/drm", "main", 4), ("/dev/web", "main", 0)], certificates: [ours, theirs, expired],
                                  ours: { $0.issuer == "Devtop Local CA" }, failedJobs: [("/dev/drm", 3), ("/dev/api", 0)],
                                  diskFree: 200_000_000_000, diskFreeBefore: 212_000_000_000, updates: [("ngrok", "3.39.14", "3.40.0")], now: now)
        XCTAssertEqual(items.map(\.id), ["jobs:/dev/drm", "cert:api.example.test", "cert:old.test", "disk", "behind:/dev/drm", "update:ngrok:3.40.0"])
        XCTAssertEqual(items.first?.text, "drm has 3 failed jobs")
        XCTAssertEqual(items[4].text, "drm: main is 4 commits behind its remote")
        XCTAssertEqual(items[2].text, "The certificate for old.test has expired")
        // A small change in free space isn't news.
        XCTAssertTrue(Morning.items(behind: [], certificates: [], ours: { _ in true }, failedJobs: [], diskFree: 200_000_000_000,
                                    diskFreeBefore: 203_000_000_000, updates: []).isEmpty)
    }
}
