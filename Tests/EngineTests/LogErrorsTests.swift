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

    /// A queue worker that's up but failing jobs only says so in its own short lines.
    func testFailedQueueJobsAreProblemsWithTheJobName() {
        let log = """
          2026-12-20 10:00:00 App\\Jobs\\SendInvoice ............................ RUNNING
          2026-12-20 10:00:01 App\\Jobs\\SendInvoice ...................... 12.34ms FAIL
          2026-12-20 10:00:02 App\\Jobs\\ResizePhoto ...................... 80.10ms DONE
        [2026-12-20 10:00:03][42] Processing: App\\Jobs\\SendInvoice
        [2026-12-20 10:00:03][42] Failed:     App\\Jobs\\SendInvoice
        FAIL  src/cart.test.ts
        """
        let found = LogErrors.scan(log)
        XCTAssertEqual(found.count, 2, "\(found)")
        XCTAssertEqual(found.map { LogErrors.failedJob($0) }, ["App\\Jobs\\SendInvoice", "App\\Jobs\\SendInvoice"])
        XCTAssertNil(LogErrors.failedJob("TypeError: boom"))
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

final class MissingThingsTests: XCTestCase {
    /// A part whose command can't run: its only line is the error, and both the error filter and the start diagnosis see it.
    func testMissingFilesAndCommandsAreErrorsWithAReason() {
        let py = "/usr/bin/python3: can't open file '/w/shop/missing.py': [Errno 2] No such file or directory"
        XCTAssertTrue(LogErrors.isError(py))
        XCTAssertEqual(StartDiagnosis.diagnose([py], root: "/w/shop")?.title, "A file it runs is missing")
        XCTAssertEqual(StartDiagnosis.diagnose([py], root: "/w/shop")?.detail, "missing.py doesn't exist. Check the part's command and folder.")
        let zsh = "zsh:1: command not found: pnpm"
        XCTAssertTrue(LogErrors.isError(zsh))
        XCTAssertEqual(StartDiagnosis.diagnose(["zsh: command not found: pnpm"], root: "/w")?.title, "pnpm isn't installed")
        XCTAssertEqual(StartDiagnosis.diagnose(["bash: line 1: bunx: command not found"], root: "/w")?.title, "bunx isn't installed")
        XCTAssertFalse(LogErrors.isError("web listening on 4023"))
    }
}
