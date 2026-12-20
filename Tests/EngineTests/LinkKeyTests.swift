import XCTest
@testable import Engine

/// Links that start, stop or open a project carry this Mac's key; any other link with those verbs is asked about.
final class LinkKeyTests: XCTestCase {
    private var support = ""
    override func setUp() { support = Paths.support; Paths.support = NSTemporaryDirectory() + "linkkey-\(UUID().uuidString)" }
    override func tearDown() { try? FileManager.default.removeItem(atPath: Paths.support); Paths.support = support }

    private func url(_ s: String) -> URL { URL(string: s)! }

    func testTheKeyIsMadeOnceAndOnlyTheOwnerCanReadIt() throws {
        let k = try XCTUnwrap(LinkKey.current())
        XCTAssertEqual(k.count, 64)
        XCTAssertEqual(LinkKey.current(), k)
        let mode = try FileManager.default.attributesOfItem(atPath: LinkKey.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testActingLinksWithoutTheKeyNeedAYes() throws {
        let k = try XCTUnwrap(LinkKey.current())
        XCTAssertTrue(LinkKey.needsConsent(url("devtop://start?root=/w/shop")))
        XCTAssertTrue(LinkKey.needsConsent(url("devtop://stop?root=/w/shop&key=")))
        XCTAssertTrue(LinkKey.needsConsent(url("devtop://visit?root=/w/shop&key=" + String(repeating: "0", count: 64))))
        XCTAssertTrue(LinkKey.needsConsent(url("devtop://stop?root=/w/shop&key=\(k)x")))
        XCTAssertFalse(LinkKey.needsConsent(url("devtop://start?root=/w/shop&key=\(k)")))
        // Links that only show a screen never ask.
        XCTAssertFalse(LinkKey.needsConsent(url("devtop://project?root=/w/shop")))
        XCTAssertFalse(LinkKey.needsConsent(url("devtop://servers")))
    }

    func testSigningAddsTheKeyOnlyToActingVerbs() throws {
        var c = URLComponents(); c.scheme = "devtop"; c.host = "stop"
        c.queryItems = [URLQueryItem(name: "root", value: "/w/shop"), URLQueryItem(name: "key", value: "forged")]
        let signed = try XCTUnwrap(LinkKey.signed(c))
        XCTAssertFalse(LinkKey.needsConsent(signed))
        XCTAssertEqual(URLComponents(url: signed, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "key" }.count, 1)
        c.host = "project"; c.queryItems = [URLQueryItem(name: "root", value: "/w/shop")]
        XCTAssertEqual(LinkKey.signed(c)?.absoluteString, "devtop://project?root=/w/shop")
    }

    func testAMangledKeyFileIsNotTrusted() throws {
        try FileManager.default.createDirectory(atPath: Paths.support, withIntermediateDirectories: true)
        try "not a key".write(toFile: LinkKey.path, atomically: true, encoding: .utf8)
        XCTAssertNil(LinkKey.current())
        XCTAssertTrue(LinkKey.needsConsent(url("devtop://start?root=/w/shop&key=not%20a%20key")))
    }
}
