import XCTest
@testable import Engine

final class ScheduledTaskTests: XCTestCase {
    var cal = Calendar(identifier: .gregorian)
    override func setUp() { cal.timeZone = TimeZone(identifier: "UTC")! }
    func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
    func task(_ e: ScheduledTask.Every, catchUp: Bool = true, created: String = "2026-12-14T08:00:00Z") -> ScheduledTask {
        ScheduledTask(root: "/w/shop", name: "t", command: "true", every: e, catchUp: catchUp, created: date(created))
    }

    func testNextTimes() {
        XCTAssertEqual(task(.minutes(15)).next(after: date("2026-12-14T08:07:00Z"), calendar: cal), date("2026-12-14T08:15:00Z"))
        XCTAssertEqual(task(.hourly(minute: 30)).next(after: date("2026-12-14T08:40:00Z"), calendar: cal), date("2026-12-14T09:30:00Z"))
        XCTAssertEqual(task(.daily(hour: 2, minute: 0)).next(after: date("2026-12-14T08:00:00Z"), calendar: cal), date("2026-12-15T02:00:00Z"))
        // 2026-12-18 is a Friday: the next weekday run after Friday morning is Monday.
        XCTAssertEqual(task(.weekdays(hour: 9, minute: 0)).next(after: date("2026-12-18T10:00:00Z"), calendar: cal), date("2026-12-21T09:00:00Z"))
        XCTAssertEqual(task(.weekly(weekday: 1, hour: 20, minute: 0)).next(after: date("2026-12-14T08:00:00Z"), calendar: cal), date("2026-12-20T20:00:00Z"))
    }

    func testMissedRunsCatchUpOrSkip() {
        let t = task(.daily(hour: 2, minute: 0), created: "2026-12-13T12:00:00Z")
        // Asleep at 02:00; awake at 08:00.
        XCTAssertEqual(t.decide(last: nil, now: date("2026-12-14T08:00:00Z"), calendar: cal), .run)
        var quiet = t; quiet.catchUp = false
        XCTAssertEqual(quiet.decide(last: nil, now: date("2026-12-14T08:00:00Z"), calendar: cal), .skip)
        XCTAssertEqual(quiet.decide(last: nil, now: date("2026-12-14T02:01:00Z"), calendar: cal), .run)   // on time
        XCTAssertEqual(t.decide(last: date("2026-12-14T02:00:05Z"), now: date("2026-12-14T08:00:00Z"), calendar: cal), .wait)
    }

    func testPhrases() {
        XCTAssertEqual(task(.minutes(15)).phrase, "Every 15 minutes")
        XCTAssertEqual(task(.daily(hour: 2, minute: 5)).phrase, "Daily at 02:05")
        XCTAssertEqual(task(.hourly(minute: 0)).phrase, "Every hour")
    }

    func testRunKeepsOutputAndStatus() {
        let dir = NSTemporaryDirectory() + "task-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let was = StackRunner.logs
        StackRunner.logs = dir + "/logs"
        defer { StackRunner.logs = was }
        let ok = TaskFile.run(ScheduledTask(root: dir, name: "Say hi", command: "echo hi; pwd", every: .minutes(5)))
        XCTAssertEqual(ok.status, 0)
        XCTAssertTrue(ok.tail.contains("hi"))
        let bad = TaskFile.run(ScheduledTask(root: dir, name: "Fail", command: "echo nope >&2; exit 3", every: .minutes(5)))
        XCTAssertEqual(bad.status, 3)
        XCTAssertEqual(bad.tail.last, "nope")
    }
}
