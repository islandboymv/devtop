import AppKit
import Engine
import SwiftUI

/// Starts the app. Called from the DevtopApp program (Sources/Main), which is only this one call, so the rest of the
/// app can be a library that Xcode previews.
public enum DevtopLauncher {
    @MainActor public static func run() { AMPApp.main() }
}

struct AMPApp: App {
    @AppStorage("menuBar") private var menuBar = true
    @AppStorage("interval") private var interval = 2.0
    @AppStorage("appearance") private var appearance = "system"
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene {
        Window("Devtop", id: "main") { RootView(model: delegate.model) }
            .defaultSize(width: 1240, height: 780)
            .windowToolbarStyle(.unified)
            .commands { UpdateCommands() }
            .commands { CommandGroup(after: .sidebar) { Toggle("Show in Menu Bar", isOn: $menuBar)
                Picker("Refresh Every", selection: $interval) { Text("1 Second").tag(1.0); Text("2 Seconds").tag(2.0); Text("5 Seconds").tag(5.0) }
                Picker("Appearance", selection: $appearance) { ForEach(Appearance.options, id: \.self) { Text(Appearance.title($0)).tag($0) } } } }
            .onChange(of: interval) { delegate.model.schedule() }
            .onChange(of: appearance) { Appearance.apply() }
            .onChange(of: menuBar) { delegate.status.refresh() }
        Settings { SettingsView(model: delegate.model) }
    }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    let model: Model = { Migration.run(); Demo.setUp(); return Model() }()
    private(set) lazy var status = StatusItem(model)
    private(set) lazy var hotKey = HotKey(model)
    /// The running delegate, for the demo tour (SwiftUI wraps NSApp.delegate).
    static weak var current: Delegate?
    func applicationDidFinishLaunching(_ n: Notification) {
        Self.current = self
        NSApp.setActivationPolicy(.regular)
        FullScreenToolbar.keepClear()
        if UserDefaults.standard.bool(forKey: "alwaysVisible") { model.alwaysVisible = true } // for measuring with the display off
        status.refresh()
        hotKey.refresh()
        _ = Updates.shared
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [model] in Tour.run(model) }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hotKey.refresh() }
        }
        Appearance.apply()
        WidgetFeed.watchSpaces()
        // No occlusion change is sent when the app starts already hidden, for example at login or while locked.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [model] in
            model.setVisible(NSApp.windows.contains { $0.identifier?.rawValue.hasPrefix("main") == true && $0.occlusionState.contains(.visible) })
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [model] _ in
            MainActor.assumeIsolated { model.setVisible(NSApp.windows.contains { $0.identifier?.rawValue.hasPrefix("main") == true && $0.occlusionState.contains(.visible) }) }
        }
        #if DEBUG
        if ProcessInfo.processInfo.environment["DEVTOP_DEBUG"] != nil {
            Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [model] _ in MainActor.assumeIsolated {
                print(model.debugState, NSApp.windows.map { "\($0.className) id=\($0.identifier?.rawValue ?? "nil") vis=\($0.isVisible) occ=\($0.occlusionState.contains(.visible)) lvl=\($0.level.rawValue)" }); fflush(stdout)
            } }
        }
        if let a = ProcessInfo.processInfo.environment["DEVTOP_APPEARANCE"] { NSApp.appearance = NSAppearance(named: a == "light" ? .aqua : .darkAqua) }
        if ProcessInfo.processInfo.environment["DEVTOP_E2E"] != nil { E2E(model, status).start() }
        if let dir = ProcessInfo.processInfo.environment["DEVTOP_SNAPSHOT"] { snapshots(dir) }
        #endif
    }
    func applicationWillTerminate(_ n: Notification) { model.shutdown() }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool { if !v { model.openMain() }; return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { !model.menuBar.enabled }

    #if DEBUG
    /// Draws each section of this app's own window to a PNG, then quits. For checking the UI without screen recording.
    private func snapshots(_ dir: String) {
        for m in Module.allCases { model.modules.set(m, true) }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            for s in Section.allCases {
                model.section = s
                model.query = s == .tree ? "node" : ""
                try? await Task.sleep(for: .seconds(1.5))
                if s != .overview { model.select(model.live.snapshot?.procs.first { !$0.listeners.isEmpty && $0.projectRoot != nil }?.key) }
                try? await Task.sleep(for: .seconds(1.5))
                guard let v = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true })?.contentView?.superview,
                      let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(s.rawValue).png"))
            }
            model.section = .overview
            status.toggle()
            try? await Task.sleep(for: .seconds(3))
            if let v = NSApp.windows.first(where: { $0.className.contains("Popover") })?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/Menu.png"))
            }
            NSApp.terminate(nil)
        }
    }
    #endif
}

/// One AppKit status item. Its panel exists only while it is open.
@MainActor final class StatusItem: NSObject, NSPopoverDelegate {
    private let model: Model
    private var item: NSStatusItem?
    private var popover: NSPopover?
    private var sub: NSObjectProtocol?
    init(_ m: Model) {
        model = m
        super.init()
        m.menuBar.onChange = { [weak self] in self?.item?.button?.title = " " + $0 }
        sub = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }
    func refresh() {
        if model.menuBar.enabled, item == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            i.button?.image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "Devtop")
            i.button?.imagePosition = .imageLeading
            i.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            i.button?.target = self; i.button?.action = #selector(toggle)
            item = i
        } else if !model.menuBar.enabled, let i = item {
            popover?.close()
            NSStatusBar.system.removeStatusItem(i); item = nil
        }
    }
    #if DEBUG
    var debugShown: Bool { item?.button?.window?.occlusionState.contains(.visible) ?? false }
    var debugFrame: String { let w = item?.button?.window; return "frame=\(w?.frame ?? .zero) visible=\(w?.isVisible ?? false) occluded=\(!(w?.occlusionState.contains(.visible) ?? false))" }
    #endif
    @objc func toggle() {
        if let p = popover { p.close(); return }
        guard let b = item?.button else { return }
        let p = NSPopover()
        p.behavior = .transient; p.delegate = self; p.animates = false
        p.contentViewController = NSHostingController(rootView: MenuPanel(model: model, live: model.live, store: model.digests, openMain: { [weak self] in
            self?.popover?.close(); self?.openWindow()
        }))
        popover = p
        model.setMenuOpen(true)
        p.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        if let w = p.contentViewController?.view.window {
            Self.showOnCurrentSpace(w)
            w.makeKey()
        }
    }
    func popoverWillShow(_ n: Notification) {
        if let w = (n.object as? NSPopover)?.contentViewController?.view.window { Self.showOnCurrentSpace(w) }
    }
    /// The panel opens where you are looking: over another app's full-screen space too, and not on whichever Space
    /// Devtop's own window happens to be (which also left it unseen when that window was full screen elsewhere).
    static func showOnCurrentSpace(_ w: NSWindow) {
        w.collectionBehavior.insert([.fullScreenAuxiliary, .moveToActiveSpace])
        w.collectionBehavior.remove(.canJoinAllSpaces)
        w.orderFrontRegardless()
    }
    func popoverDidClose(_ n: Notification) { popover = nil; model.setMenuOpen(false) }
    private func openWindow() {
        NSApp.unhide(nil); NSApp.activate(ignoringOtherApps: true); model.openMain()
        NSApp.windows.first { $0.identifier?.rawValue == "main" }?.makeKeyAndOrderFront(nil)
    }
}
