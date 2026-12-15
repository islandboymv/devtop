import Engine
import XCTest
@testable import DevtopUI

@MainActor final class ServerTests: XCTestCase {
    private func proc(_ pid: Int32, _ name: String, parent: Int32 = 1, address: String = "127.0.0.1", root: String? = "/dev/bakery", ports: [UInt16]) -> Proc {
        Proc(key: ProcKey(pid: pid, start: 1), ppid: parent, uid: 501, name: name, label: name, command: name, path: "/usr/bin/" + name, cwd: root ?? "",
             projectRoot: root, cpu: 1, memory: 10, listeners: ports.map { Listener(port: $0, address: address) })
    }

    func testWorkersOnOnePortAreOneServer() {
        // artisan (5) → the server (10) → its workers; the server also opens a port of its own.
        let all = Server.all([proc(5, "php", ports: []), proc(12, "php", parent: 10, ports: [8100]), proc(10, "php", parent: 5, ports: [8100, 8200]), proc(11, "php", parent: 10, address: "*", ports: [8100])])
        XCTAssertEqual(all.map(\.port), [8100, 8200])
        XCTAssertEqual(all[0].proc.pid, 10); XCTAssertEqual(all[0].workers.map(\.pid), [11, 12])
        XCTAssertEqual(all[0].memory, 30); XCTAssertEqual(all[0].cpu, 3)
        XCTAssertTrue(all[0].exposed, "one worker open to the network is enough")
        XCTAssertTrue(all[1].workers.isEmpty)
    }
    func testWorkersOfAParentThatDoesNotListen() {
        let all = Server.all([proc(20, "gunicorn", ports: []), proc(22, "gunicorn", parent: 20, ports: [8100]), proc(21, "gunicorn", parent: 20, ports: [8100])])
        XCTAssertEqual(all.count, 1); XCTAssertEqual(all[0].proc.pid, 21); XCTAssertEqual(all[0].workers.map(\.pid), [22])
    }
    func testDifferentProgramsOnOnePortStayApart() {
        // Started by launchd, or by one shell but different programs: not one server.
        XCTAssertEqual(Server.all([proc(30, "node", ports: [4000]), proc(31, "node", address: "::1", root: "/dev/orchard", ports: [4000])]).count, 2)
        XCTAssertEqual(Server.all([proc(32, "node", parent: 9, ports: [4000]), proc(33, "python", parent: 9, address: "::1", ports: [4000])]).count, 2)
    }
}
