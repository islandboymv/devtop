import Foundation
import XCTest
@testable import DevtopUI

/// Screens use the shared components in DesignSystem.swift, so the look is changed in one place.
final class DesignRulesTests: XCTestCase {
    private static let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/App")
    /// The shared components themselves, the page that shows them all, and What's New's drawn illustrations.
    private static let exempt: Set<String> = ["DesignSystem.swift", "Gallery.swift", "WhatsNewScenes.swift"]

    /// What a screen may not write, what to use instead, and the files that draw something the shared set can't.
    private static let rules: [(pattern: String, instead: String, except: Set<String>)] = [
        (#"\.controlSize\("#, "let the row or card header decide, or put smallControls() on the whole row; Spinner() for a spinner", []),
        (#"ProgressView\(\)(?!\.progressViewStyle)"#, "Spinner()", []),
        (#"\.buttonStyle\(\.(link|bordered|borderedProminent|borderless)\)"#, "linkAction(), secondaryAction(), primaryAction() or IconButton", ["StackGroups.swift"]), // the ⋯ inside a group's chip
        (#"DevtopButtonStyle|ControlBox\("#, "secondaryAction() and the like, or controlBox()", []),
        (#"\.textFieldStyle\("#, "inputField(), plainField() or titleField()", []),
        (#"\.strokeBorder\("#, "card(), choiceBox(), outlinedBox() or tonedEdge()",
         ["MailInbox.swift", "Onboarding.swift", "OverviewFlow.swift", "ProjectShelves.swift"]), // the phone, the tour, the map, where a dragged card lands
    ]

    func testScreensUseTheSharedComponents() throws {
        let files = try FileManager.default.contentsOfDirectory(at: Self.app, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && !Self.exempt.contains($0.lastPathComponent) }
        XCTAssertGreaterThan(files.count, 40)
        for f in files {
            for (i, line) in try String(contentsOf: f, encoding: .utf8).components(separatedBy: "\n").enumerated() where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                for r in Self.rules where !r.except.contains(f.lastPathComponent) && line.range(of: r.pattern, options: .regularExpression) != nil {
                    XCTFail("\(f.lastPathComponent):\(i + 1) styles a control itself. Use \(r.instead).")
                }
            }
        }
    }

    func testUnevenNeighboursAreFound() {
        func box(_ n: String, _ x: CGFloat, _ y: CGFloat, _ h: CGFloat) -> RowCheck.Box { .init(name: n, frame: CGRect(x: x, y: y, width: 30, height: h)) }
        XCTAssertEqual(RowCheck.compare([box("button", 0, 0, 24), box("more", 36, 0, 24)]), [])
        XCTAssertEqual(RowCheck.compare([box("button", 0, 3, 24), box("more", 36, 0, 30)]).count, 1, "a different height")
        XCTAssertEqual(RowCheck.compare([box("button", 0, 0, 24), box("more", 36, 2, 24)]).count, 1, "not level")
        XCTAssertEqual(RowCheck.compare([box("button", 0, 0, 24), box("more", 0, 30, 30)]), [], "one above the other")
        XCTAssertEqual(RowCheck.compare([box("tag a", 0, 0, 20), box("button", 36, 0, 24)]), [], "a tag beside a button")
    }
}
