import XCTest
import AppKit
@testable import DevtopUI

@MainActor final class IconCacheTests: XCTestCase {
    /// The same icon in the same colour is one picture, however often the colour itself is made again.
    func testAColourMadeAgainFindsTheSameIcon() {
        let a = Icons.symbolTile("globe", side: 18, color: Theme.dyn(0x112233, 0x445566))
        XCTAssertTrue(a === Icons.symbolTile("globe", side: 18, color: Theme.dyn(0x112233, 0x445566)))
        XCTAssertFalse(a === Icons.symbolTile("globe", side: 18, color: Theme.dyn(0x112233, 0x778899)), "another colour in dark mode is another icon")
        XCTAssertTrue(Tone.good.color === Tone.good.color)
    }
}
