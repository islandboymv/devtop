import XCTest
@testable import Engine

/// Booted simulators and their memory (issue #5).
final class SimulatorsTests: XCTestCase {
    let udid = "9ACAD593-F60C-44E8-81A2-F61EEFF61247"
    func proc(_ pid: Int32, _ ppid: Int32, _ name: String, _ command: String = "", mb: UInt64 = 10) -> Proc {
        Proc(key: .init(pid: pid, start: 1), ppid: ppid, uid: 501, name: name, label: name, command: command, memory: mb << 20)
    }

    func testReadsWhatSimctlSays() throws {
        let json = """
        {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-2":[{"udid":"\(udid)","state":"Booted","name":"iPhone 18 Pro"},
        {"udid":"11111111-2222-3333-4444-555555555555","state":"Shutdown","name":"iPhone SE"}],
        "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4":[],
        "com.apple.CoreSimulator.SimRuntime.watchOS-12-0":[{"udid":"AAAAAAAA-2222-3333-4444-555555555555","state":"Booted","name":"Apple Watch Ultra"}]}}
        """
        let list = try XCTUnwrap(Simulators.parse(Data(json.utf8)))
        XCTAssertEqual(list.map(\.name), ["Apple Watch Ultra", "iPhone 18 Pro"], "booted ones only, by name")
        XCTAssertEqual(list.map(\.runtime), ["watchOS 12.0", "iOS 27.2"])
        XCTAssertNil(Simulators.parse(Data("not json".utf8)))
        XCTAssertEqual(Simulators.runtime("com.apple.CoreSimulator.SimRuntime.xrOS-2-0"), "visionOS 2.0")
        XCTAssertEqual(Simulators.runtime("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4"), "iOS 27.2")
    }

    func testMemoryIsEverythingTheSimulatorRuns() {
        let root = "/Users/x/Library/Developer/CoreSimulator/Devices/\(udid)/data/var/run/launchd_bootstrap.plist"
        let procs = [proc(100, 1, "launchd_sim", "launchd_sim " + root, mb: 30), proc(101, 100, "SpringBoard", mb: 200),
                     proc(102, 101, "MobileSafari", mb: 300), proc(103, 100, "backboardd", mb: 50),
                     proc(200, 1, "Simulator"), proc(300, 1, "launchd_sim", "launchd_sim /somewhere/else")]
        XCTAssertEqual(Simulators.roots(procs), [udid: 100], "only a launchd_sim that names a device folder")
        let u = Simulators.usage(of: 100, in: procs)
        XCTAssertEqual(u.memory, 580 << 20)
        XCTAssertEqual(u.processes, 4)
    }

    func testShutDownTakesOnlyASimulatorId() {
        XCTAssertEqual(Simulators.shutDown("all"), "That isn't a simulator id.")
        XCTAssertEqual(Simulators.shutDown("../../x; rm -rf ~ 2222-3333-4444-555555555"), "That isn't a simulator id.")
    }
}
