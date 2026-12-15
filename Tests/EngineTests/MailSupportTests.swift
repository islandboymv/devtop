import XCTest
@testable import Engine

/// The Check tab and check_mail: which HTML and CSS an email uses, on which lines, and which mail apps leave it out.
final class MailSupportTests: XCTestCase {
    func testTheBuiltInDataIsWhole() {
        XCTAssertGreaterThan(MailSupport.features.count, 300)
        XCTAssertGreaterThan(MailSupport.clients.count, 35)
        for f in MailSupport.features.values { XCTAssertEqual(f.support.count, MailSupport.clients.count, f.slug) }
        XCTAssertEqual(Set(MailSupport.clients.map(\.platform)), Set(MailSupport.Platform.allCases))
    }

    func testFindsFeaturesAndTheirLines() {
        let html = """
        <!DOCTYPE html>
        <html lang="en"><head><style>
        /* display: grid in a comment */
        @media (prefers-color-scheme: dark) { .card { color: #fff } }
        @media (max-width: 600px) { #main > p:hover, td + td { width: 100% !important } }
        @font-face { font-family: Orchard; src: url(orchard.woff2) }
        @keyframes in { from { opacity: 0 } 50% { opacity: .5 } }
        </style></head><body>
        <!--[if mso]><video></video><![endif]-->
        <table width="600" cellpadding="0"><tr><td align="center" style="padding-top:8px; font-family:&quot;Inter; display:grid&quot;, system-ui; border-radius:6px">
        <a href="mailto:hi@orchard.test">Mail</a> <a href='#top'>Top</a>
        <img src="https://orchard.test/a.webp?v=1" alt="a > b" style="display:flex;background:linear-gradient(red, rgba(0,0,0,.5)) calc(1rem + 2px)">
        <img src="cid:logo"><img src="data:image/png;base64,AAAA"><img src="https://orchard.test">
        </td></tr></table></body></html>
        """
        let f = MailSupport.scan(html)
        func at(_ slug: String, _ lines: [Int]?, _ line: UInt = #line) { XCTAssertEqual(f[slug], lines, slug, line: line) }
        at("html-lang", [2]); at("html-style", [2]); at("css-at-media", [4, 5]); at("css-at-media-prefers-color-scheme", [4])
        at("css-selector-id", [5]); at("css-selector-child", [5]); at("css-selector-adjacent-sibling", [5]); at("css-pseudo-class-hover", [5]); at("css-important", [5])
        at("css-at-font-face", [6]); at("css-at-keyframes", [7]); at("css-opacity", [7])
        at("html-table", [10]); at("html-width", [10]); at("html-cellpadding", [10]); at("html-align", [10])
        at("css-padding", [10]); at("css-sytem-ui", [10]); at("css-border-radius", [10])
        at("html-mailto-links", [11]); at("html-anchor-links", [11])
        at("image-webp", [12]); at("css-display-flex", [12]); at("css-linear-gradient", [12]); at("css-rgba", [12]); at("css-unit-calc", [12]); at("css-unit-rem", [12])
        at("image-base64", [13]); at("image-png", [13])
        // In a comment, inside quotes, for Outlook only, or not there at all.
        for s in ["css-display-grid", "html-video", "css-nesting", "css-rgb", "image-gif"] { at(s, nil) }
    }

    func testReportNamesTheAppsAndHonoursPlatforms() throws {
        let html = "<p style=\"display:flex\">Hi</p>"
        let r = MailSupport.check(html)
        let flex = try XCTUnwrap(r.problems.first { $0.id == "css-display-flex" })
        XCTAssertTrue(flex.missingIn.contains("Outlook (Windows, Windows Mail"), flex.missingIn)
        XCTAssertFalse((flex.missingIn + flex.partialIn).contains("Apple Mail"))
        XCTAssertEqual(r.supported + r.partly + r.unsupported, 100, accuracy: 0.001)
        XCTAssertLessThan(r.supported, 100)
        let mac = MailSupport.check(html, platforms: [.windows])
        XCTAssertLessThan(mac.tests, r.tests)
        XCTAssertEqual(MailSupport.check("").tests, 0)
        XCTAssertEqual(MailSupport.check("").supported, 0)
    }

    /// Broken markup must end, not loop or crash.
    func testOddMarkupIsSurvived() {
        for s in ["<", "<p", "<p style=\"", "<p style='color:red", "<style>@media {", "<style>a{b:'", "<style>}}}{{{", "<p =x>", "<!-- open", "<p a=\"&quot", "<a/ /b / =>", "<style>a{b:c\\"] {
            _ = MailSupport.scan(s)
        }
        XCTAssertNotNil(MailSupport.scan("<img src=\"data:image/png;base64," + String(repeating: "A", count: 1_000_000) + "\">")["image-base64"])
    }

    func testCheckMailTool() throws {
        let dir = NSTemporaryDirectory() + "devtop-check-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try "From: a@orchard.test\r\nTo: ana@example.com\r\nSubject: Picked\r\nContent-Type: text/html\r\n\r\n<p>x</p>\r\n<p style=\"display:grid\">Hi</p>".write(toFile: dir + "/1765700000000-a.eml", atomically: true, encoding: .utf8)
        var e = DevtopTools.Env(); e.mail = dir
        let s = try DevtopTools.checkMail(["subject": "picked"], e)
        XCTAssertTrue(s.contains("display:grid (line 2)"), s)
        XCTAssertTrue(s.contains("No plain-text version"), s)
        XCTAssertThrowsError(try DevtopTools.checkMail(["platforms": ["Amiga"]], e))
        XCTAssertTrue(try DevtopTools.checkMail(["subject": "nothing"], e).hasPrefix("No mail"))
    }
}
