import XCTest
@testable import Engine

final class MailTests: XCTestCase {
    func testSMTPConversation() {
        var s = SMTPSession()
        XCTAssertTrue(s.handle("EHLO app")!.contains("AUTH"))
        XCTAssertEqual(s.handle("AUTH LOGIN"), "334 VXNlcm5hbWU6\r\n")
        XCTAssertEqual(s.handle("dXNlcg=="), "334 UGFzc3dvcmQ6\r\n")
        XCTAssertEqual(s.handle("cGFzcw=="), "235 2.7.0 Accepted\r\n")
        _ = s.handle("MAIL FROM:<shop@example.com>")
        _ = s.handle("RCPT TO:<ana@example.com>")
        XCTAssertTrue(s.handle("DATA")!.hasPrefix("354"))
        XCTAssertNil(s.handle("Subject: Hi"))
        XCTAssertNil(s.handle(""))
        XCTAssertNil(s.handle("..dot line"))
        XCTAssertTrue(s.handle(".")!.hasPrefix("250"))
        let m = s.takeFinished()
        XCTAssertEqual(m.count, 1)
        XCTAssertEqual(m[0].to, ["ana@example.com"])
        XCTAssertTrue(m[0].raw.contains("\r\n.dot line\r\n"))
    }

    func testParsesMultipartMail() {
        let raw = """
        From: Shop <shop@example.com>
        To: ana@example.com
        Subject: =?UTF-8?B?WW91ciBvcmRlciDinJM=?=
        MIME-Version: 1.0
        Content-Type: multipart/mixed; boundary="mix"

        --mix
        Content-Type: multipart/alternative; boundary="alt"

        --alt
        Content-Type: text/plain; charset=utf-8
        Content-Transfer-Encoding: quoted-printable

        Thanks =E2=80=94 order 42
        --alt
        Content-Type: text/html; charset=utf-8

        <p>Thanks</p>
        --alt--
        --mix
        Content-Type: application/pdf; name="invoice.pdf"
        Content-Disposition: attachment; filename="invoice.pdf"
        Content-Transfer-Encoding: base64

        JVBERi0=
        --mix--
        """
        let m = MailParser.parse(raw)
        XCTAssertEqual(m.subject, "Your order ✓")
        XCTAssertEqual(m.from, "Shop <shop@example.com>")
        XCTAssertEqual(m.to, ["ana@example.com"])
        XCTAssertEqual(m.text?.trimmingCharacters(in: .whitespacesAndNewlines), "Thanks — order 42")
        XCTAssertEqual(m.html?.trimmingCharacters(in: .whitespacesAndNewlines), "<p>Thanks</p>")
        XCTAssertEqual(m.attachments, ["invoice.pdf"])
    }

    /// A logo sent inside the message (Laravel's `$message->embed()`) is kept so the viewer can show it in place.
    func testKeepsInlineImagesByContentID() {
        let raw = """
        From: Bakery <hello@bakery.test>
        To: ana@example.com
        Subject: Welcome
        Content-Type: multipart/related; boundary="rel"

        --rel
        Content-Type: text/html; charset=utf-8

        <img src="cid:logo@bakery" alt="Bakery">
        --rel
        Content-Type: image/png; name="logo.png"
        Content-Transfer-Encoding: base64
        Content-ID: <logo@bakery>
        Content-Disposition: inline; filename="logo.png"

        iVBORw0K
        GgoAAAA=
        --rel--
        """
        let m = MailParser.parse(raw)
        XCTAssertEqual(m.inline["logo@bakery"], "data:image/png;base64,iVBORw0KGgoAAAA=")
        XCTAssertEqual(m.attachments, [], "an inline logo isn't an attachment")
    }
}

final class MailCheckTests: XCTestCase {
    func testFindsProblems() {
        let raw = "From: Shop <shop@example.com>\r\nTo: a@example.com\r\nSubject: Hi\r\nX-Devtop-Project: /dev/shop\r\nContent-Type: text/html\r\n\r\n<a href=\"http://localhost:4000/orders/1\">Order</a> <a href=\"#\">x</a> <img src=\"https://cdn.example.com/a.png\">"
        let m = MailParser.parse(raw)
        XCTAssertEqual(m.project, "/dev/shop")
        let c = MailChecks.check(m)
        XCTAssertTrue(c.contains { $0.hasPrefix("No plain-text") })
        XCTAssertTrue(c.contains { $0.contains("this Mac") && $0.contains("APP_URL") })
        XCTAssertTrue(c.contains { $0.contains("href=\"#\"") })
        XCTAssertTrue(c.contains { $0.contains("alt text") })
        XCTAssertFalse(c.contains { $0.contains("http:// instead") })
    }
}
