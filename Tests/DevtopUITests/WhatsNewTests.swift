import AppKit
import XCTest
@testable import DevtopUI

final class WhatsNewTests: XCTestCase {
    /// The version scripts/bundle.sh puts in the app's Info.plist.
    private var bundleVersion: String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return ((try? String(contentsOf: root.appendingPathComponent("VERSION"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A release can't ship without its What's New entry.
    func testTheVersionBeingBuiltHasAnEntry() throws {
        let v = bundleVersion
        XCTAssertFalse(v.isEmpty, "VERSION is missing or empty")
        if WhatsNew.fixesOnly.contains(v) {
            XCTAssertNil(WhatsNew.entry(v), "\(v) is in fixesOnly and in entries: pick one")
            return
        }
        let entry = try XCTUnwrap(WhatsNew.entry(v), "VERSION is \(v), but WhatsNew.entries in Sources/App/WhatsNew.swift has no entry for it. Add its highlights, or add it to fixesOnly if it only fixes things, before releasing.")
        XCTAssertTrue((1...10).contains(entry.highlights.count), "\(v) should have one to ten highlights")
    }

    func testEntriesAreWellFormed() {
        XCTAssertEqual(Set(WhatsNew.entries.map(\.version)).count, WhatsNew.entries.count, "a version appears twice")
        // Newest first.
        for (a, b) in zip(WhatsNew.entries, WhatsNew.entries.dropFirst()) {
            XCTAssertTrue(WhatsNew.precedes(b.version, a.version), "\(b.version) is listed before \(a.version)")
        }
        for e in WhatsNew.entries {
            XCTAssertNotNil(WhatsNewSheet.date(e.date), "\(e.version) has a date that isn't yyyy-mm-dd")
            XCTAssertEqual(Set(e.highlights.map(\.title)).count, e.highlights.count, "\(e.version) has two highlights with one title")
            for h in e.highlights {
                XCTAssertNotNil(NSImage(systemSymbolName: h.symbol, accessibilityDescription: nil), "\(h.title): no SF Symbol named \(h.symbol)")
                XCTAssertFalse(h.title.isEmpty || h.text.isEmpty)
                XCTAssertFalse(h.text.contains("!") || h.title.contains("!"), "\(h.title): plain copy, no exclamation marks")
            }
        }
    }

    /// The scenes are functions of time: at the end nothing is still on its way.
    func testSceneClockEndsWhereItShould() {
        let start = SceneClock(t: 0), end = SceneClock(t: WhatsNewScene.length)
        XCTAssertEqual(start.ease(0.5), 0); XCTAssertEqual(start.pop(0.5), 0); XCTAssertEqual(start.typed("bakery", 0.4), "")
        XCTAssertEqual(end.ease(3.9), 1); XCTAssertEqual(end.pop(3.9), 1, accuracy: 0.0001)
        XCTAssertEqual(end.typed("bakery", 0.4), "bakery"); XCTAssertEqual(SceneClock(t: 0.5).typed("bakery", 0.4), "ba▍")
        let scenes = WhatsNew.entries.flatMap(\.highlights).compactMap(\.scene)
        XCTAssertEqual(Set(scenes).count, scenes.count, "two highlights play the same scene")
        XCTAssertEqual(Set(scenes), Set(WhatsNewScene.allCases).subtracting([.run]), "a scene nobody plays")
    }

    func testVersionsCompareNumberByNumber() {
        XCTAssertTrue(WhatsNew.precedes("0.5.9", "0.5.10"))
        XCTAssertTrue(WhatsNew.precedes("0.5.9", "1.0.0"))
        XCTAssertTrue(WhatsNew.precedes("1.0", "1.0.1"))
        XCTAssertFalse(WhatsNew.precedes("1.0.0", "1.0"))
        XCTAssertFalse(WhatsNew.precedes("1.0.0", "0.9.9"))
    }

    func testWhatShowsAtLaunch() throws {
        let newest = try XCTUnwrap(WhatsNew.entries.first).version
        // A first install never sees it.
        XCTAssertTrue(WhatsNew.atLaunch(current: newest, last: nil, welcomed: false).isEmpty)
        // Nor does a launch of the same version again.
        XCTAssertTrue(WhatsNew.atLaunch(current: newest, last: newest, welcomed: true).isEmpty)
        // Someone welcomed before the version was kept sees this release.
        XCTAssertEqual(WhatsNew.atLaunch(current: newest, last: nil, welcomed: true).map(\.version), [newest])
        // Skipped versions all show, newest first, and nothing newer than the running copy.
        let shown = WhatsNew.atLaunch(current: "1.0.0", last: "0.5.6", welcomed: true).map(\.version)
        XCTAssertEqual(shown, ["1.0.0", "0.5.8", "0.5.7"])
        XCTAssertEqual(WhatsNew.since("0.5.7", upTo: "0.5.8").map(\.version), ["0.5.8"])
        // A release that only fixes things opens nothing, and one skipped past it shows the releases around it.
        XCTAssertTrue(WhatsNew.atLaunch(current: "1.0.1", last: "1.0.0", welcomed: true).isEmpty)
        XCTAssertEqual(WhatsNew.atLaunch(current: "1.0.1", last: "0.5.8", welcomed: true).map(\.version), ["1.0.0"])
        // Going back to an older copy shows nothing.
        XCTAssertTrue(WhatsNew.atLaunch(current: "0.5.8", last: "1.0.0", welcomed: true).isEmpty)
    }
}
