import XCTest
@testable import Engine

final class WidgetSnapshotTests: XCTestCase {
    /// After an update the widget may read the file the earlier Devtop wrote: no projects list, mail or builds yet.
    func testAFileFromAnEarlierVersionStillReads() throws {
        let old = #"{"date":1797500000,"style":{"appearance":"dark","backdrop":"solid","glow":0,"frost":0},"cpu":12,"memoryUsed":1,"memoryTotal":2,"pressure":1,"down":0,"up":0,"diskUsed":1,"diskTotal":2,"servers":[{"project":"shop","framework":"Next.js","port":4000,"exposed":false,"cpu":1,"memory":1}],"projects":[{"name":"shop","cpu":1,"memory":1,"changed":0,"ahead":0,"ports":[4000]}],"alerts":[],"agents":[],"services":[]}"#
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        let s = try dec.decode(WidgetSnapshot.self, from: Data(old.utf8))
        XCTAssertEqual(s.servers.first?.port, 4000)
        XCTAssertNil(s.saved); XCTAssertNil(s.mail); XCTAssertNil(s.builds)
        XCTAssertNil(s.unsaved, "not read yet isn't the same as nothing to commit")
    }
    func testMailSaysWhoNotTheRawAddress() {
        func from(_ f: String) -> String { WidgetSnapshot.Mail(from: f, subject: "", date: .now, unread: false).from }
        XCTAssertEqual(from("Shop <orders@example.com>"), "Shop")
        XCTAssertEqual(from("\"Shop, Inc\" <orders@example.com>"), "Shop, Inc")
        XCTAssertEqual(from("<orders@example.com>"), "orders@example.com")
        XCTAssertEqual(from("orders@example.com"), "orders@example.com")
    }
}
