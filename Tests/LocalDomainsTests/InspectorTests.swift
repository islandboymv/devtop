import Engine
import XCTest
@testable import LocalDomains

final class InspectorTests: XCTestCase {
    private func entry(_ i: Int) -> AccessEntry {
        AccessEntry(time: Date(), domain: "shop.test", route: nil, method: "POST", path: "/api/\(i)", status: 200, millis: 3, error: nil, secure: true, id: "r\(i)")
    }

    func testDetailsAreKeptForTheNewestRequestsOnly() {
        let log = AccessLog(capacity: 50, detailed: 3)
        for i in 0..<5 { log.add(entry(i), exchange: Exchange(entry: entry(i), upstream: nil, requestHeaders: [], responseHeaders: [], requestBody: nil, responseBody: nil)) }
        XCTAssertNil(log.exchange("r1"))
        XCTAssertNotNil(log.exchange("r2"))
        XCTAssertNotNil(log.exchange("r4"))
        XCTAssertEqual(log.recent(limit: 50, domain: nil).count, 5)
    }

    func testCurlRepeatsTheRequest() {
        let x = Exchange(entry: entry(1), upstream: "http://127.0.0.1:4000",
                         requestHeaders: [["host", "shop.test"], ["content-type", "application/json"], ["x-note", "it's"]], responseHeaders: [],
                         requestBody: .init(text: #"{"a":1}"#, bytes: 7, contentType: "application/json"), responseBody: nil)
        XCTAssertEqual(x.curl, #"curl -i -X POST -H 'content-type: application/json' -H 'x-note: it'\''s' --data-raw '{"a":1}' 'https://shop.test/api/1'"#)
    }

    func testOnlyTextBodiesAreKept() {
        XCTAssertTrue(Exchange.textual("application/json; charset=utf-8"))
        XCTAssertTrue(Exchange.textual("text/html"))
        XCTAssertFalse(Exchange.textual("image/png"))
        XCTAssertFalse(Exchange.textual(nil))
    }
}
