import XCTest
@testable import Engine

final class OpenFilesTests: XCTestCase {
    private func openFiles() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd")) ?? []).count }

    /// A finished command's pipes close at once, not when the timer that would have stopped it comes due.
    func testFinishedCommandsLeaveNoFilesOpen() {
        let root = FileManager.default.temporaryDirectory.path
        _ = GitCLI.run(root, ["--version"])
        let before = openFiles()
        for _ in 0..<40 { autoreleasepool { XCTAssertTrue(GitCLI.run(root, ["--version"]).ok) } }
        XCTAssertLessThan(openFiles() - before, 12, "each command left its pipes open")
    }
}
