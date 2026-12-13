import XCTest
@testable import Engine

/// What Devtop shows when `brew install` fails: Homebrew's own reason, not just "it failed".
final class BrewFailureTests: XCTestCase {
    func testErrorLinesWin() {
        let err = "==> Fetching cloudflared\nError: cloudflared: Failed to download resource \"cloudflared\"\nDownload failed: Could not resolve host: ghcr.io\n"
        XCTAssertEqual(Brew.failure(err, "==> Downloading https://ghcr.io/…\n"),
                       "Error: cloudflared: Failed to download resource \"cloudflared\"")
    }
    func testWithoutAnErrorLineTheEndIsShown() {
        XCTAssertEqual(Brew.failure("", "one\ntwo\n\nthree\nfour\n"), "two\nthree\nfour")
    }
    func testNothingPrinted() {
        XCTAssertEqual(Brew.failure("", ""), "")
    }
    func testToolsHaveADownloadPage() {
        for t in SharingTool.allCases { XCTAssertEqual(t.download.scheme, "https") }
    }
}
