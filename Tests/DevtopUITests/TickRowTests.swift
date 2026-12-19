import AppKit
import SwiftUI
import XCTest
@testable import DevtopUI

/// A row with a box to tick: a click anywhere on it flips the box once, and so does a click on the box.
@MainActor final class TickRowTests: XCTestCase {
    private final class Count: ObservableObject { @Published var on = false; var flips = 0; func flip() { on.toggle(); flips += 1 } }
    private struct Row: View {
        @ObservedObject var c: Count
        var body: some View {
            HoverRow(selected: c.on, last: true, action: { c.flip() }) {
                Toggle("bakery", isOn: Binding(get: { c.on }, set: { _ in c.flip() })).toggleStyle(.checkbox).labelsHidden()
                Text("bakery")
                Spacer(minLength: 8)
            }.frame(width: 400, height: 50)
        }
    }

    func testOneClickFlipsOnce() throws {
        // Clicks made up in code reach SwiftUI only in a window that is in front but not key, which CI runners don't give.
        try XCTSkipIf(ProcessInfo.processInfo.environment["CI"] != nil, "needs a logged-in window server")
        let count = Count(), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 50), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: Row(c: count))
        w.orderFrontRegardless(); defer { w.close() }
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }
        func click(_ x: CGFloat) {
            func event(_ t: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: 25), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            NSApp.postEvent(event(.leftMouseUp), atStart: false) // a checkbox tracks the mouse until it comes up
            w.sendEvent(event(.leftMouseDown))
            while let e = NSApp.nextEvent(matching: .leftMouseUp, until: Date().addingTimeInterval(0.1), inMode: .default, dequeue: true) { w.sendEvent(e) }
            settle()
        }
        _ = NSApplication.shared
        settle()
        for (i, x) in [60.0, 250, 390, 22].enumerated() { // the name, the empty middle, the far edge, the box
            click(x)
            XCTAssertEqual(count.flips, i + 1, "a click at \(x)")
        }
    }
}
