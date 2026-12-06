import XCTest
import Engine
@testable import DevtopUI

/// The notes on the History screen.
@MainActor final class HistoryAnalysisTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 2_000_000_000)
    private func run(_ i: Int, _ secs: Double, _ cmd: String = "pest") -> BuildRun { BuildRun(project: "/w/portal", command: cmd, started: t0.addingTimeInterval(Double(i) * 600), seconds: secs) }

    func testSlowerBuildAgainstItsUsual() {
        let s = HistoryAnalysis.slower([run(0, 9), run(1, 10), run(2, 8), run(3, 32)])
        XCTAssertEqual(s, [.init(project: "/w/portal", command: "pest", last: 32, usual: 9)])
        XCTAssertTrue(HistoryAnalysis.slower([run(0, 2), run(1, 2), run(2, 6)]).isEmpty, "a few seconds slower isn't worth a note")
        XCTAssertTrue(HistoryAnalysis.slower([run(0, 9), run(1, 32)]).isEmpty, "two runs say nothing about usual")
        let n = HistoryAnalysis.notes(points: [], totals: [], builds: [run(0, 9), run(1, 10), run(2, 8), run(3, 32)], scope: History.system)
        XCTAssertEqual(n.first?.text, "portal · pest took 32s, usually 9s")
        XCTAssertEqual(n.first?.tone, .warning)
    }

    func testBusyCPUBusiestProjectAndPeak() {
        let pts = (0..<20).map { HistoryPoint(time: t0.addingTimeInterval(Double($0) * 60), cpu: $0 < 8 ? 95 : 20, memory: Double($0) * 1_073_741_824) }
        let totals = [History.Total(project: "/w/portal", averageCPU: 50, peakMemory: 0, minutes: 120), History.Total(project: "/w/blog", averageCPU: 10, peakMemory: 0, minutes: 60)]
        let t = HistoryAnalysis.notes(points: pts, totals: totals, builds: [], scope: History.system).map(\.text)
        XCTAssertTrue(t.contains("CPU was above 80% for 40% of this period"), "\(t)")
        XCTAssertTrue(t.contains("portal used the most CPU time: 1h 0m"), "\(t)")
        XCTAssertTrue(t.contains { $0.hasPrefix("Memory peaked at 19.00 GB") }, "\(t)")
    }

    func testQuietPeriod() {
        XCTAssertEqual(HistoryAnalysis.notes(points: [], totals: [], builds: [], scope: "/w/portal").map(\.text), ["Nothing unusual in this period"])
    }
}
