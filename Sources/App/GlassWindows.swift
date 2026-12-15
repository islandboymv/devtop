import AppKit
import Sparkle
import SwiftUI

/// A small Devtop window: the same backdrop as the main window, glass on top, no title bar strip. Used for About and
/// updates, which macOS and Sparkle would otherwise draw in their own plain style.
@MainActor enum GlassWindow {
    private static var open: [String: NSWindow] = [:]

    /// Shows the window with this id, creating it the first time; an open one is brought to the front with new content.
    @discardableResult
    static func show<V: View>(_ id: String, title: String, width: CGFloat, closable: Bool = true, @ViewBuilder content: () -> V) -> NSWindow {
        let root = content()
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .background { BackdropFill().ignoresSafeArea() }
        if let w = open[id] {
            (w.contentViewController as? NSHostingController<AnyView>)?.rootView = AnyView(root)
            w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            return w
        }
        let host = NSHostingController(rootView: AnyView(root))
        host.sizingOptions = [.preferredContentSize]
        host.safeAreaRegions = []   // no empty title strip: the window hugs its card and the close button floats over it
        let w = NSWindow(contentViewController: host)
        w.identifier = NSUserInterfaceItemIdentifier(id)
        w.title = title
        var mask: NSWindow.StyleMask = [.titled, .fullSizeContentView]
        if closable { mask.insert(.closable) }
        w.styleMask = mask
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.backgroundColor = Theme.background
        w.isMovableByWindowBackground = true
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        w.standardWindowButton(.zoomButton)?.isHidden = true
        w.isReleasedWhenClosed = false
        w.center()
        open[id] = w
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated { open[id] = nil }
        }
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return w
    }
    static func close(_ id: String) { open[id]?.close() }
}

// MARK: About

/// About Devtop: what it is and where to find it, without the small print (the licences are one click away).
struct AboutView: View {
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    private let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
            VStack(spacing: 4) {
                Text("Devtop").font(.title.weight(.semibold))
                Text("Version \(version)\(build.isEmpty ? "" : " (\(build))")").foregroundStyle(.secondary).monospacedDigit().textSelection(.enabled)
            }
            HStack(spacing: 8) {
                Link(destination: Project.website) { Label("Website", systemImage: "safari") }.secondaryAction()
                Link(destination: Project.repo) { Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right") }.secondaryAction()
                Button { Self.openLicences() } label: { Label("Licences", systemImage: "doc.text") }.secondaryAction()
            }
            Text("© 2026 Mifzaal Abdul Bari · MIT licence").font(.caption).foregroundStyle(.secondary)
        }
        .padding(EdgeInsets(top: 10, leading: 6, bottom: 4, trailing: 6))
        .frame(maxWidth: .infinity)
        .card()
        .padding(10)
    }
    /// The licences shipped inside the app (Devtop's and every open-source part's), or the copy on GitHub.
    static func openLicences() {
        if let u = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md") { NSWorkspace.shared.open(u) }
        else { NSWorkspace.shared.open(Project.repo.appendingPathComponent("blob/main/THIRD_PARTY_NOTICES.md")) }
    }
    static func show() { GlassWindow.show("about", title: "About Devtop", width: 360) { AboutView() } }
}

// MARK: Updates

/// Where an update stands, shown in Devtop's own update window. Sparkle still does the work: checking the signed
/// feed, downloading, verifying the EdDSA signature and installing; this only decides how each step looks.
@MainActor final class UpdateFlow: ObservableObject {
    enum Step: Equatable {
        case checking
        case upToDate
        case found(version: String, critical: Bool, downloaded: Bool)
        case downloading(Double?) // fraction, when the size is known
        case extracting(Double)
        case ready
        case installing
        case failed(String)
        case permission
    }
    @Published var step: Step = .checking
    @Published var notes: String?
    // What to call when the person answers; Sparkle waits for exactly one reply.
    var cancel: (() -> Void)?
    var choose: ((SPUUserUpdateChoice) -> Void)?
    var acknowledge: (() -> Void)?
    var permission: ((SUUpdatePermissionResponse) -> Void)?
    var expected: UInt64 = 0, received: UInt64 = 0

    func show() {
        GlassWindow.show("updates", title: "Software Update", width: 440, closable: false) { UpdateView(flow: self) }
    }
    func close() { GlassWindow.close("updates") }
}

final class UpdateDriver: NSObject, SPUUserDriver {
    let flow: UpdateFlow
    @MainActor init(flow: UpdateFlow) { self.flow = flow }
    private func ui(_ f: @escaping @MainActor (UpdateFlow) -> Void) {
        let flow = self.flow
        if Thread.isMainThread { MainActor.assumeIsolated { f(flow) } } else { DispatchQueue.main.async { MainActor.assumeIsolated { f(flow) } } }
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        ui { f in f.permission = reply; f.step = .permission; f.show() }
    }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        ui { f in f.cancel = cancellation; f.notes = nil; f.step = .checking; f.show() }
    }
    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        let version = appcastItem.displayVersionString, critical = appcastItem.isCriticalUpdate
        let downloaded = state.stage != .notDownloaded
        let notes = appcastItem.itemDescription.flatMap { UpdateDriver.plain($0, html: appcastItem.itemDescriptionFormat != "plain-text") }
        ui { f in f.choose = reply; f.notes = notes; f.step = .found(version: version, critical: critical, downloaded: downloaded); f.show() }
    }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        let text = String(data: downloadData.data, encoding: .utf8).flatMap { UpdateDriver.plain($0, html: downloadData.mimeType?.contains("html") ?? true) }
        ui { f in if f.notes == nil { f.notes = text } }
    }
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}
    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        ui { f in f.acknowledge = acknowledgement; f.step = .upToDate; f.show() }
    }
    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        let message = error.localizedDescription
        ui { f in f.acknowledge = acknowledgement; f.step = .failed(message); f.show() }
    }
    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        ui { f in f.cancel = cancellation; f.expected = 0; f.received = 0; f.step = .downloading(nil) }
    }
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        ui { f in f.expected = expectedContentLength; f.received = 0; f.step = .downloading(expectedContentLength > 0 ? 0 : nil) }
    }
    func showDownloadDidReceiveData(ofLength length: UInt64) {
        ui { f in
            f.received += length
            f.step = .downloading(f.expected > 0 ? min(1, Double(f.received) / Double(f.expected)) : nil)
        }
    }
    func showDownloadDidStartExtractingUpdate() { ui { f in f.step = .extracting(0) } }
    func showExtractionReceivedProgress(_ progress: Double) { ui { f in f.step = .extracting(progress) } }
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        ui { f in f.choose = reply; f.step = .ready; f.show() }
    }
    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        ui { f in f.step = .installing }
    }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement() // the new version greets the person itself (the note on Overview)
    }
    func showUpdateInFocus() { ui { f in f.show() } }
    func dismissUpdateInstallation() { ui { f in f.cancel = nil; f.choose = nil; f.close() } }

    /// Release notes as plain text: they come as HTML from the feed.
    static func plain(_ s: String, html: Bool) -> String? {
        guard html else { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let d = s.data(using: .utf8),
              let a = try? NSAttributedString(data: d, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
        else { return nil }
        let t = a.string.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

/// The update window: one card whose content follows the step, with the buttons for that step.
struct UpdateView: View {
    @ObservedObject var flow: UpdateFlow
    private let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                // A one-line answer keeps its button on the same row instead of a row of its own.
                if inline { Spacer(minLength: 8); buttons }
            }
            detail
            if !inline { HStack(spacing: 8) { buttons }.frame(maxWidth: .infinity, alignment: .trailing) }
        }
        .card()
        .padding(10)
        .animation(Motion.content, value: flow.step)
    }

    private var inline: Bool { if case .upToDate = flow.step { true } else { false } }
    private var title: String {
        switch flow.step {
        case .checking: "Checking for updates…"
        case .upToDate: "Devtop is up to date"
        case .found(let v, let critical, _): critical ? "Important update: Devtop \(v)" : "Devtop \(v) is available"
        case .downloading: "Downloading the update…"
        case .extracting: "Preparing the update…"
        case .ready: "Ready to install"
        case .installing: "Installing…"
        case .failed: "The update didn't work"
        case .permission: "Keep Devtop up to date?"
        }
    }
    private var subtitle: String {
        switch flow.step {
        case .checking: "Looking at the latest release on GitHub."
        case .upToDate: "\(current) is the newest version."
        case .found(_, _, let downloaded): downloaded ? "It is downloaded and ready. You have \(current)." : "You have \(current)."
        case .downloading, .extracting: "Every update is checked against Devtop's signature before it is installed."
        case .ready: "Devtop will quit, install the update and open again."
        case .installing: "Devtop opens again when it is done."
        case .failed(let m): m
        case .permission: "Devtop can check GitHub for new versions once a day. Updates are signed and only installed when you say so."
        }
    }
    @ViewBuilder private var detail: some View {
        switch flow.step {
        case .checking, .installing: ProgressView().progressViewStyle(.linear)
        case .downloading(let p):
            if let p { ProgressView(value: p).progressViewStyle(.linear) } else { ProgressView().progressViewStyle(.linear) }
        case .extracting(let p): ProgressView(value: p).progressViewStyle(.linear)
        case .found(let v, _, _):
            VStack(alignment: .leading, spacing: 6) {
                if let notes = flow.notes {
                    ScrollView { Text(notes).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }
                        .frame(maxHeight: 200).well()
                }
                Link("What's new in \(v)", destination: Project.release(v)).font(.callout)
            }
        default: EmptyView()
        }
    }
    @ViewBuilder private var buttons: some View {
        switch flow.step {
        case .checking, .downloading, .extracting:
            Button("Cancel") { flow.cancel?(); flow.cancel = nil; flow.close() }.keyboardShortcut(.cancelAction).secondaryAction()
        case .upToDate, .failed:
            Button("OK") { flow.acknowledge?(); flow.acknowledge = nil; flow.close() }.keyboardShortcut(.defaultAction).primaryAction()
        case .found(_, let critical, let downloaded):
            if !critical { Button("Skip This Version") { answer(.skip) }.secondaryAction() }
            Button("Later") { answer(.dismiss) }.keyboardShortcut(.cancelAction).secondaryAction()
            Button(downloaded ? "Install and Relaunch" : "Install Update") { answer(.install) }.keyboardShortcut(.defaultAction).primaryAction()
        case .ready:
            Button("Later") { answer(.dismiss) }.keyboardShortcut(.cancelAction).secondaryAction()
            Button("Install and Relaunch") { answer(.install) }.keyboardShortcut(.defaultAction).primaryAction()
        case .installing: EmptyView()
        case .permission:
            Button("Don't Check") { reply(false) }.keyboardShortcut(.cancelAction).secondaryAction()
            Button("Check Automatically") { reply(true) }.keyboardShortcut(.defaultAction).primaryAction()
        }
    }
    private func answer(_ c: SPUUserUpdateChoice) {
        let r = flow.choose; flow.choose = nil; r?(c)
        if c != .install { flow.close() }
    }
    private func reply(_ automatic: Bool) {
        let r = flow.permission; flow.permission = nil
        r?(SUUpdatePermissionResponse(automaticUpdateChecks: automatic, sendSystemProfile: false))
        flow.close()
    }
}
