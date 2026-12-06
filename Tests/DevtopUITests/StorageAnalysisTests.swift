import XCTest
import Engine
@testable import DevtopUI

/// The notes on the Storage screen.
@MainActor final class StorageAnalysisTests: XCTestCase {
    private let gb: UInt64 = 1_073_741_824
    private func texts(_ n: [ProjectAnalysis.Note]) -> [String] { n.map(\.text) }

    func testPlentyOfSpace() {
        XCTAssertEqual(texts(StorageAnalysis.notes(items: [], cleanup: [], diskTotal: 500 * gb, diskFree: 300 * gb)), ["Plenty of space, and nothing large to clean"])
    }

    func testLowDiskComesFirst() {
        let n = StorageAnalysis.notes(items: [], cleanup: [CleanupItem(title: "old", detail: "", bytes: gb, action: .trash("/w/old/node_modules"))], diskTotal: 500 * gb, diskFree: 25 * gb)
        XCTAssertEqual(n.first?.tone, .critical)
        XCTAssertTrue(n.first!.text.hasPrefix("Only "), n.first!.text)
        XCTAssertTrue(texts(n).contains { $0.hasSuffix("can be freed safely: 1 item below") }, "\(texts(n))")
    }

    func testBiggestCacheAndNodeModules() {
        let items = [StorageItem(name: "Xcode DerivedData", path: "/u/Library/Developer/Xcode/DerivedData", bytes: 12 * gb, kind: "Cache", hint: ""),
                     StorageItem(name: "npm cache", path: "/u/.npm", bytes: 6 * gb, kind: "Cache", hint: "npm cache clean --force")]
            + (1...3).map { StorageItem(name: "p\($0) › node_modules", path: "/w/p\($0)/node_modules", bytes: gb, kind: "Project", hint: "") }
        let t = texts(StorageAnalysis.notes(items: items, cleanup: nil, diskTotal: 500 * gb, diskFree: 300 * gb))
        XCTAssertTrue(t.contains { $0.hasPrefix("Xcode DerivedData: ") && $0.hasSuffix("It is rebuilt when needed") }, "\(t)")
        XCTAssertTrue(t.contains { $0.hasPrefix("node_modules folders take") && $0.hasSuffix("across 3 projects") }, "\(t)")
    }

    func testCleanupPathsAreNotListedTwice() {
        let c = [CleanupItem(title: "a", detail: "", bytes: nil, action: .trash("/w/a/node_modules")), CleanupItem(title: "img", detail: "", bytes: nil, action: .image("abc"))]
        XCTAssertEqual(StorageAnalysis.cleanupPaths(c), ["/w/a/node_modules"])
    }
}
