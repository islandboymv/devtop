import XCTest
import Engine
@testable import DevtopUI

/// The notes on a running coding agent's card.
@MainActor final class AgentAnalysisTests: XCTestCase {
    private let mb: UInt64 = 1_048_576
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func proc(_ pid: Int32, memory: UInt64, cpu: Double = 0, startedAgo: Double = 3600, port: UInt16? = nil) -> Proc {
        Proc(key: ProcKey(pid: pid, start: UInt64((now.timeIntervalSince1970 - startedAgo) * 1_000_000)), ppid: 1, uid: 501, name: "claude", label: "claude",
             projectRoot: "/w/app", cpu: cpu, memory: memory, listeners: port.map { [Listener(port: $0, address: "127.0.0.1")] } ?? [])
    }
    private func session(_ p: Proc, children: [Proc] = []) -> AgentSession { AgentSession(proc: p, tool: "Claude Code", children: children) }
    private func record(_ p: Proc, working: [(Double, Double)]) -> AgentRecord {
        AgentRecord(pid: p.pid, start: p.key.start, tool: "Claude Code", folder: "/w/app",
                    spans: working.map { AgentRecord.Span(from: now.addingTimeInterval(-$0.0), to: now.addingTimeInterval(-$0.1), working: true) })
    }
    private func texts(_ n: [ProjectAnalysis.Note]) -> [String] { n.map(\.text) }

    func testNewQuietSessionSaysNothingUnusual() {
        let p = proc(1, memory: 100 * mb, startedAgo: 120)
        XCTAssertEqual(texts(AgentAnalysis.notes(session: session(p), record: nil, git: nil, now: now)), ["Nothing unusual"])
    }

    func testIdleWhileHoldingMemoryComesFirst() {
        let p = proc(1, memory: 600 * mb, startedAgo: 4 * 3600)
        let n = AgentAnalysis.notes(session: session(p), record: record(p, working: [(4 * 3600, 3 * 3600)]), git: GitInfo(branch: "main", changed: 4), now: now)
        XCTAssertEqual(n.first?.text, "Idle for 3h 0m, still holding 600 MB")
        XCTAssertEqual(n.first?.tone, .warning)
        XCTAssertTrue(texts(n).contains("4 uncommitted changes on main"))
    }

    func testWorkingAgentIsNotCalledIdle() {
        let p = proc(1, memory: 600 * mb, cpu: 40, startedAgo: 4 * 3600)
        let t = texts(AgentAnalysis.notes(session: session(p), record: record(p, working: [(4 * 3600, 3 * 3600)]), git: nil, now: now))
        XCTAssertFalse(t.contains { $0.hasPrefix("Idle") }, "\(t)")
    }

    func testServersManyProcessesAndLongSessions() {
        let p = proc(1, memory: 100 * mb, startedAgo: 3 * 86400)
        let kids = [proc(2, memory: mb, port: 3000)] + (3..<60).map { proc(Int32($0), memory: mb) }
        let t = texts(AgentAnalysis.notes(session: session(p, children: kids), record: nil, git: nil, now: now))
        XCTAssertTrue(t.contains("Started a server on :3000"), "\(t)")
        XCTAssertTrue(t.contains("Running 58 processes it started"), "\(t)")
        XCTAssertTrue(t.contains("Open for 3 days"), "\(t)")
    }

    func testSpans() {
        XCTAssertEqual(AgentAnalysis.span(42), "42s")
        XCTAssertEqual(AgentAnalysis.span(754), "12m")
        XCTAssertEqual(AgentAnalysis.span(7500), "2h 5m")
        XCTAssertEqual(AgentAnalysis.span(3 * 86400 + 4 * 3600), "3d 4h")
    }
}
