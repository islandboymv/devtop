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

final class PartCallsTests: XCTestCase {
    func testAFrontEndCallsItsAPIButABackEndDoesntCallItsFrontEnd() {
        let front = ProjectPart.calls("API_URL=http://127.0.0.1:8200\nNEXT_PUBLIC_API_URL=\"https://api.bakery.test/v1\"\nAPP_URL=http://localhost:4100\n# OLD_API=http://x:1\n")
        XCTAssertEqual(front, [.init(key: "API_URL", host: "127.0.0.1", port: 8200), .init(key: "NEXT_PUBLIC_API_URL", host: "api.bakery.test", port: 443)])
        XCTAssertTrue(front[0].local)
        let back = ProjectPart.calls("APP_URL=http://localhost:8200\nFRONTEND_URL=http://localhost:4100\nSANCTUM_STATEFUL_DOMAINS=localhost:4100\nCORS_ALLOWED_ORIGINS=http://localhost:4100\nPAYMENTS_API_URL=https://pay.example.com\n")
        XCTAssertEqual(back.map(\.key), ["PAYMENTS_API_URL"])
    }

    func testASavedFolderIsAProject() throws {
        let home = NSTemporaryDirectory() + "devtop-finder-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: home) }
        for d in ["dev/tools/kiln", "dev/bakery/api/.git", "dev/bakery/api/src", "dev/orchard/.git"] { try FileManager.default.createDirectory(atPath: home + "/" + d, withIntermediateDirectories: true) }
        var f = ProjectFinder(home: home, saved: { [home + "/dev/tools/kiln", home + "/dev/bakery"] })
        XCTAssertEqual(f.root(for: home + "/dev/tools/kiln"), home + "/dev/tools/kiln", "no git or manifest needed")
        XCTAssertEqual(f.root(for: home + "/dev/bakery/api/src"), home + "/dev/bakery", "a repository inside is a part of it")
        XCTAssertEqual(f.root(for: home + "/dev/orchard"), home + "/dev/orchard")
        XCTAssertNil(f.root(for: home + "/dev/tools/kiln-old"))
    }
    func testGitPassingThroughIsNotAProjectRunning() {
        func p(_ pid: Int32, _ name: String, parent: Int32 = 1) -> Proc { Proc(key: ProcKey(pid: pid, start: 1), ppid: parent, uid: 501, name: name, label: name, projectRoot: "/x") }
        XCTAssertEqual(Stop.passing([p(1, "Devtop"), p(2, "git", parent: 1), p(3, "ssh", parent: 2), p(4, "node"), p(5, "gh"), p(6, "git-remote-https", parent: 2), p(7, "node", parent: 4)]), [2, 3, 5, 6])
    }

    func testDevtopsOwnChecksAreRecognised() {
        XCTAssertTrue(Stop.isCheck("/bin/zsh " + Shell.checkArgs("php -v").joined(separator: " ")))
        XCTAssertTrue(Stop.isCheck("zsh -c cd ~/Projéts; : devtop-check; php -v"))
        for c in ["", "x", "vim devtop-check.sh", ": devtop-check", "node server.js --name devtop-checks;"] { XCTAssertFalse(Stop.isCheck(c), c) }
    }
}
