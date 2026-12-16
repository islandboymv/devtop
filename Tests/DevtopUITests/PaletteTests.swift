import XCTest
@testable import DevtopUI

final class PaletteTests: XCTestCase {
    private func order(_ text: String, _ titles: [String]) -> [String] {
        titles.compactMap { t in PaletteRank.score(t, "", text).map { (t, $0) } }.sorted { $0.1 > $1.1 }.map(\.0)
    }
    func testTheLikeliestComesFirst() {
        XCTAssertEqual(order("bak", ["Open bakery in Finder", "bakery", "Daybak"]), ["bakery", "Open bakery in Finder", "Daybak"])
        XCTAssertEqual(order("history", ["Show history page", "History"]).first, "History")
        XCTAssertEqual(order("restart bakery", ["bakery", "Restart bakery", "Restart orchard"]), ["Restart bakery"])
    }
    func testInitialsFindAProject() {
        XCTAssertNotNil(PaletteRank.score("bakery-web", "", "bw"))
        XCTAssertNil(PaletteRank.score("bakery-web", "", "zq"))
        XCTAssertNil(PaletteRank.score("bakery-web", "", "x")) // one letter isn't initials
    }
    func testWhatWasChosenBeforeWins() {
        let now = Date()
        XCTAssertEqual(PaletteUses.bonus(nil), 0)
        XCTAssertGreaterThan(PaletteUses.bonus([3, now.timeIntervalSince1970], now: now), PaletteUses.bonus([3, now.timeIntervalSince1970 - 9 * 86400], now: now))
        XCTAssertLessThan(PaletteUses.bonus([5000, now.timeIntervalSince1970], now: now), 30) // never beats a better match
    }
}
