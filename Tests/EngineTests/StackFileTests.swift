import XCTest
@testable import Engine

final class StackFileTests: XCTestCase {
    var dir = ""
    var old = ""
    override func setUp() {
        dir = NSTemporaryDirectory() + "stackfile-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        old = StackFile.path; StackFile.path = dir + "/stacks.json"
    }
    override func tearDown() { StackFile.path = old; try? FileManager.default.removeItem(atPath: dir) }

    func testAPartWithoutAFolderRunsInTheRoot() throws {
        try #"[{"root": "/w/bakery", "parts": [{"name": "web", "command": "npm run dev", "port": 4100}]}]"#.write(toFile: StackFile.path, atomically: true, encoding: .utf8)
        let s = StackFile.load()
        XCTAssertEqual(s.map(\.root), ["/w/bakery"])
        XCTAssertEqual(s.first?.parts.first?.folder, "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: StackFile.path + ".unreadable"))
    }

    func testOneBadProjectDoesntHideTheOthers() throws {
        let text = #"[{"root": "/w/bakery", "parts": [{"name": "web", "command": "npm run dev"}]}, {"root": 7}, {"root": "/w/florist", "parts": []}]"#
        try text.write(toFile: StackFile.path, atomically: true, encoding: .utf8)
        XCTAssertEqual(StackFile.load().map(\.root), ["/w/bakery", "/w/florist"])
        XCTAssertEqual(try String(contentsOfFile: StackFile.path + ".unreadable", encoding: .utf8), text)
    }

    func testAFileThatIsntAListIsKept() throws {
        try "{oops".write(toFile: StackFile.path, atomically: true, encoding: .utf8)
        XCTAssertEqual(StackFile.load(), [])
        XCTAssertEqual(try String(contentsOfFile: StackFile.path + ".unreadable", encoding: .utf8), "{oops")
    }
}
