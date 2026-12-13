import XCTest
@testable import Engine

final class LogErrorsTests: XCTestCase {
    func testFindsErrorsAcrossFrameworks() {
        let log = """
        ▲ Next.js 15.0.3 - Local: http://localhost:4000
         ✓ Compiled /api/products in 120ms (0 errors)
        TypeError: Cannot read properties of undefined (reading 'map')
        [2026-12-07 10:01:02] local.ERROR: SQLSTATE[HY000] [2002] Connection refused
        Traceback (most recent call last):
        INFO:     127.0.0.1:52110 - "GET /items HTTP/1.1" 500 Internal Server Error
        INFO:     127.0.0.1:52110 - "GET /ok HTTP/1.1" 200 OK
        panic: runtime error: index out of range
        \u{1B}[31mUnhandledPromiseRejection\u{1B}[0m: boom
        error_reporting is set
        """
        XCTAssertEqual(LogErrors.scan(log).count, 6)
    }

    func testWatcherReadsOnlyWhatIsNew() throws {
        let path = NSTemporaryDirectory() + "logerr-\(UUID().uuidString).log"
        defer { try? FileManager.default.removeItem(atPath: path) }
        try "ERROR old\n".write(toFile: path, atomically: true, encoding: .utf8)
        let w = LogErrors.Watcher()
        XCTAssertEqual(w.new(in: path), []) // the first look only notes the end
        let h = FileHandle(forWritingAtPath: path)!; h.seekToEndOfFile(); h.write(Data("fine\nTypeError: x is not a function\n".utf8)); h.closeFile()
        XCTAssertEqual(w.new(in: path), ["TypeError: x is not a function"])
        XCTAssertEqual(w.new(in: path), [])
    }
}
