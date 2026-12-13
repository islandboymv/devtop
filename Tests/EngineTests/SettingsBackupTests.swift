import XCTest
@testable import Engine

final class SettingsBackupTests: XCTestCase {
    let home = "/Users/ana"

    func backup() -> SettingsBackup {
        SettingsBackup(version: "1.0.0",
                       stacks: [Stack(root: home + "/dev/shop", parts: [StackPart(name: "web", command: "npm run dev", port: 4000)])],
                       routes: [DomainRoute(domain: "shop.test", target: "http://127.0.0.1:4000", project: home + "/dev/shop", part: "web")],
                       tasks: [ScheduledTask(root: home + "/dev/shop", name: "Sitemap", command: "npm run sitemap", every: .daily(hour: 3, minute: 0))],
                       preferences: ["appearance": "dark", "projectTabs": [home + "/dev/shop": "Jobs"], "NSWindowFramemain": "0 0 10 10",
                                     "permanentTunnelID": "abc", "lastSession": 3])
    }

    func testMovesToAnotherHomeFolder() throws {
        let data = try backup().encoded(home: home)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains(home), "no home path is written")
        XCTAssertTrue(text.contains("~/dev/shop"))
        let back = try SettingsBackup.decode(data, home: "/Users/bo")
        XCTAssertEqual(back.stacks.first?.root, "/Users/bo/dev/shop")
        XCTAssertEqual(back.routes.first?.project, "/Users/bo/dev/shop")
        XCTAssertEqual(back.tasks.first?.every, .daily(hour: 3, minute: 0))
        XCTAssertEqual((back.preferenceValues["projectTabs"] as? [String: String])?["/Users/bo/dev/shop"], "Jobs")
    }

    func testLeavesOutMachineAndAccountState() {
        let p = backup().preferenceValues
        XCTAssertEqual(p["appearance"] as? String, "dark")
        XCTAssertNil(p["NSWindowFramemain"]); XCTAssertNil(p["permanentTunnelID"]); XCTAssertNil(p["lastSession"])
    }

    func testPlanAgainstWhatIsHere() {
        let b = backup()
        let here = Stack(root: home + "/dev/shop", parts: [StackPart(name: "web", command: "npm run dev -- -p 4001", port: 4001)])
        let plan = b.plan(stacks: [here], routes: [], tasks: [])
        XCTAssertEqual(plan.newStacks.count, 0); XCTAssertEqual(plan.changedStacks.count, 1)
        XCTAssertEqual(plan.newRoutes.map(\.domain), ["shop.test"]); XCTAssertEqual(plan.newTasks.count, 1)
        XCTAssertEqual(plan.missingFolders, [home + "/dev/shop"])
        XCTAssertTrue(b.plan(stacks: b.stacks, routes: b.routes, tasks: b.tasks).newTasks.isEmpty)
    }

    func testRefusesANewerFormat() throws {
        var b = backup(); b.format = 2
        XCTAssertThrowsError(try SettingsBackup.decode(try b.encoded(home: home)))
    }
}
