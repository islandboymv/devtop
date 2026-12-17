import SwiftUI
import XCTest
@testable import DevtopUI

@MainActor final class FramesTests: XCTestCase {
    /// A page that gets more sections while it is being built asks twice: both finish, and neither counts past the end.
    func testTwoBuildersOnOnePageBothFinish() {
        var count = 2
        let b = Binding(get: { count }, set: { count = $0 })
        Frames.grow(b, by: 1, to: 4)
        Frames.grow(b, by: 1, to: 9)
        let end = Date() + 5
        while !Frames.idle, Date() < end { RunLoop.main.run(until: Date() + 0.02) }
        XCTAssertTrue(Frames.idle)
        XCTAssertEqual(count, .max)
    }
}
