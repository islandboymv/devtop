import XCTest
import Engine
@testable import DevtopUI

/// The notes on the Network screen.
@MainActor final class NetworkAnalysisTests: XCTestCase {
    private func rate(_ pid: Int32, _ name: String, down: Double, up: Double) -> NetRate {
        NetRate(pid: pid, name: name, down: down, up: up, totalIn: 0, totalOut: 0)
    }
    private func notes(_ r: [NetRate]) -> [String] { NetworkAnalysis.notes(r) { $0.name }.map(\.text) }

    func testQuiet() {
        XCTAssertEqual(notes([rate(1, "Mail", down: 2_000, up: 100)]), ["Quiet: nothing is moving more than 100 KB/s"])
        XCTAssertEqual(notes([rate(1, "Safari", down: 300_000, up: 10_000)]), ["Nothing unusual: no big uploads or downloads"])
    }

    func testBigUploadComesFirstThenTheBiggestDownload() {
        let n = NetworkAnalysis.notes([rate(1, "Dropbox", down: 0, up: 3 * 1_048_576), rate(2, "node", down: 2 * 1_048_576, up: 0)]) { $0.name }
        XCTAssertEqual(n.count, 2)
        XCTAssertTrue(n[0].text.hasPrefix("Dropbox is uploading"), n[0].text)
        XCTAssertEqual(n[0].tone, .warning)
        XCTAssertTrue(n[1].text.hasPrefix("node is downloading"), n[1].text)
    }
}
