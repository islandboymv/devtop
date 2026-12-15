import Engine
import XCTest
@testable import DevtopUI

@MainActor final class ConnectAgentsTests: XCTestCase {
    /// What the setup guide says agents can do is what `devtop mcp` offers: a new tool has to be put under an ability.
    func testEveryToolIsDescribedAndNothingElseIs() {
        let described = ConnectAgents.abilities.flatMap { $0.tools.split(separator: " ").map(String.init) }
        XCTAssertEqual(Set(described).count, described.count, "a tool is listed twice")
        XCTAssertEqual(Set(described), Set(DevtopTools.all(DevtopTools.Env()).map(\.name)))
    }
}
