import XCTest
import Engine
@testable import DevtopUI

/// The notes on a running project's card: problems first, then the project against its own normal, then details.
@MainActor final class ProjectAnalysisTests: XCTestCase {
    private let mb: UInt64 = 1_048_576
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func proc(_ pid: Int32, _ label: String, memory: UInt64, cpu: Double = 0, average: Double? = nil, write: Double? = nil, startedDaysAgo: Double = 0, port: UInt16? = nil) -> Proc {
        let start = UInt64((now.timeIntervalSince1970 - startedDaysAgo * 86400) * 1_000_000)
        return Proc(key: ProcKey(pid: pid, start: start), ppid: 1, uid: 501, name: "node", label: label, projectRoot: "/w/app",
                    cpu: cpu, memory: memory, listeners: port.map { [Listener(port: $0, address: "127.0.0.1")] } ?? [], cpuAverage: average, diskWrite: write)
    }
    private func points(_ memory: [Double], every minutes: Double, endingAt end: Date) -> [HistoryPoint] {
        memory.enumerated().map { i, m in HistoryPoint(time: end.addingTimeInterval(-Double(memory.count - 1 - i) * minutes * 60), cpu: 0, memory: m) }
    }
    private func texts(_ n: [ProjectAnalysis.Note]) -> [String] { n.map(\.text) }

    func testQuietProjectSaysSo() {
        let n = ProjectAnalysis.notes(procs: [proc(1, "Vite dev", memory: 200 * mb)], day: [], week: [], insights: [], git: nil, now: now)
        XCTAssertEqual(texts(n), ["Nothing unusual"])
    }

    func testMemoryAgainstItsOwnNormal() {
        let week = points(Array(repeating: Double(1024 * mb), count: 100), every: 60, endingAt: now)
        let high = ProjectAnalysis.notes(procs: [proc(1, "next-server", memory: 3 * 1024 * mb)], day: [], week: week, insights: [], git: nil, now: now)
        XCTAssertTrue(texts(high).contains { $0.hasPrefix("Using 3.0× its usual memory") }, "\(texts(high))")
        XCTAssertEqual(high.first?.tone, .warning)
        let usual = ProjectAnalysis.notes(procs: [proc(1, "next-server", memory: 1100 * mb)], day: [], week: week, insights: [], git: nil, now: now)
        XCTAssertTrue(texts(usual).contains { $0.hasPrefix("Memory is about usual") })
        // Too little history says nothing about normal.
        let young = ProjectAnalysis.notes(procs: [proc(1, "next-server", memory: 3 * 1024 * mb)], day: [], week: Array(week.prefix(10)), insights: [], git: nil, now: now)
        XCTAssertEqual(texts(young), ["Nothing unusual"])
    }

    func testMemoryClimbingInTheLastHour() {
        let day = points([500, 520, 900, 1300].map { Double($0) * Double(mb) }, every: 30, endingAt: now)
        let n = ProjectAnalysis.notes(procs: [proc(1, "vite", memory: 1300 * mb)], day: day, week: [], insights: [], git: nil, now: now)
        XCTAssertTrue(texts(n).contains { $0.hasPrefix("Memory up") && $0.hasSuffix("in the last hour") }, "\(texts(n))")
    }

    func testBusyProcessDiskGitAndAge() {
        let procs = [proc(1, "tsc --watch", memory: 300 * mb, cpu: 80, average: 70, startedDaysAgo: 5),
                     proc(2, "vite", memory: 100 * mb, write: Double(20 * mb), startedDaysAgo: 4, port: 5173),
                     proc(3, "zsh", memory: 5 * mb, startedDaysAgo: 30)] // an old shell says nothing about restarting
        let git = GitInfo(branch: "main", changed: 2, untracked: 1, ahead: 3)
        let t = texts(ProjectAnalysis.notes(procs: procs, day: [], week: [], insights: [], git: git, now: now))
        XCTAssertTrue(t.contains("tsc --watch is busy at 80.0% CPU for the last minute") || t.contains { $0.hasPrefix("tsc --watch is busy") }, "\(t)")
        XCTAssertTrue(t.contains { $0.hasPrefix("vite is writing") })
        XCTAssertTrue(t.contains("3 uncommitted changes on main"))
        XCTAssertTrue(t.contains("3 commits not pushed"))
        XCTAssertTrue(t.contains("Its server has run for 4 days; restarting it often frees memory"), "\(t)")
    }

    func testDetectedProblemsComeFirstAndOnlyForThisProject() {
        let mine = proc(1, "vite", memory: 100 * mb), other = proc(9, "rails", memory: 100 * mb)
        let insights = [Insight(kind: .conflict, title: "Port 3000 is taken twice", text: "Stop one of them.", key: mine.key),
                        Insight(kind: .orphan, title: "Someone else's", text: "Not this project.", key: other.key)]
        let git = GitInfo(branch: "main", changed: 1)
        let n = ProjectAnalysis.notes(procs: [mine], day: [], week: [], insights: insights, git: git, now: now)
        XCTAssertEqual(n.first?.text, "Port 3000 is taken twice. Stop one of them.")
        XCTAssertEqual(n.first?.tone, .critical)
        XCTAssertFalse(texts(n).contains { $0.contains("Someone else's") })
    }
}
