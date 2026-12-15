import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import DevtopUI

/// The phone preview of a caught email fits the screen, as phone mail apps do, instead of cutting the email off.
@MainActor final class MailPhoneTests: XCTestCase {
    private func show(_ html: String, phone: Bool) async throws -> WKWebView {
        let host = NSHostingView(rootView: MailHTML(html: html, phone: phone).frame(width: 390, height: 600))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ v: NSView) -> WKWebView? { (v as? WKWebView) ?? v.subviews.lazy.compactMap(find).first }
        let web = try XCTUnwrap(find(host))
        for _ in 0..<60 { try await Task.sleep(for: .milliseconds(50)); if !web.isLoading, phone ? web.pageZoom < 1 : true { break } }
        try await Task.sleep(for: .milliseconds(300))
        kept.append(window)
        return web
    }
    private var kept: [NSWindow] = []

    func testAWideEmailShrinksToThePhone() async throws {
        let wide = "<body style='margin:0'><table width=600><tr><td>Your order</td></tr></table></body>"
        let phone = try await show(wide, phone: true)
        XCTAssertEqual(phone.pageZoom, 390.0 / 600, accuracy: 0.02)
        let desktop = try await show(wide, phone: false)
        XCTAssertEqual(desktop.pageZoom, 1)
    }

    func testAnEmailThatFitsKeepsItsSize() async throws {
        let web = try await show("<body style='margin:0'><p>Hello</p></body>", phone: true)
        XCTAssertEqual(web.pageZoom, 1)
    }
}
