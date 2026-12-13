import XCTest
@testable import Engine

final class ProjectFinderTests: XCTestCase {
    func testWorktreesInAHiddenFolderBelongToTheProject() throws {
        let home = NSTemporaryDirectory() + "pf-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: home) }
        let fm = FileManager.default
        let shop = home + "/dev/shop", wt = shop + "/.claude/worktrees/agent-1", sibling = home + "/dev/shop-feature", tool = home + "/.config/tool"
        for d in [shop + "/.git", wt + "/Sources", sibling + "/.git", tool + "/.git"] { try fm.createDirectory(atPath: d, withIntermediateDirectories: true) }
        try "gitdir: ../../../.git/worktrees/agent-1".write(toFile: wt + "/.git", atomically: true, encoding: .utf8)
        var f = ProjectFinder(home: home)
        XCTAssertEqual(f.root(for: wt + "/Sources"), shop)
        XCTAssertEqual(f.root(for: shop), shop)
        XCTAssertEqual(f.root(for: sibling), sibling) // a branch preview beside it is its own project
        XCTAssertEqual(f.root(for: tool), tool)       // a folder kept in ~/.config isn't inside a project
        XCTAssertEqual(ProjectFinder.hiddenPart(home + "/shop/.worktrees/x", below: home), home + "/shop")
        XCTAssertNil(ProjectFinder.hiddenPart(home + "/.config/x", below: home))
    }
}
