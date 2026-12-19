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
    @AppStorage(DockIcon.key) private var dockIcon = true
    @AppStorage("interval") private var interval = 2.0
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("compactLayout") private var compact = false
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene {
        Window("Devtop", id: "main") { RootView(model: delegate.model) }
            .defaultSize(width: 1240, height: 780)
            .windowToolbarStyle(.unified)
            .commands { UpdateCommands() }
            .commands { CommandGroup(after: .sidebar) { Toggle("Show in Menu Bar", isOn: $menuBar).disabled(!dockIcon)
                Picker("Refresh Every", selection: $interval) { Text("1 Second").tag(1.0); Text("2 Seconds").tag(2.0); Text("5 Seconds").tag(5.0) }
                Picker("Appearance", selection: $appearance) { ForEach(Appearance.options, id: \.self) { Text(Appearance.title($0)).tag($0) } }
                Toggle("Compact", isOn: $compact).keyboardShortcut("0", modifiers: [.command, .option]) } }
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
        DockIcon.apply(activate: false)
        FullScreenToolbar.keepClear()
        SheetBackdrop.install()
        Notifier.setUp()
        if UserDefaults.standard.bool(forKey: "alwaysVisible") { model.alwaysVisible = true; model.setVisible(true) } // for measuring with the display off
        status.refresh()
        hotKey.refresh()
        WidgetFeed.restartProcess()
        _ = Updates.shared
        // The skill for connected agents, put in or brought up to date (never by a copy checking itself or showing samples).
        if !Demo.on, ProcessInfo.processInfo.environment["DEVTOP_CHECK"] != "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { AgentLinks.shared.refresh() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [model] in Tour.run(model) }
        // Demo only: `-demoLogs shop-api` opens that sample project's logs, for screenshots.
        // Demo only: `-demoSnap /path/shot.png` draws the main window (or its open sheet) into a file after a few seconds, wherever the window is.
        // Demo only: `-demoWindow 1600x1000` sizes the main window; `-demoOpen settings-general` opens a window or sheet
        // the way the tour does, and `-demoSnapSmallest YES` draws the smallest window (Settings) instead of the main one.
        if Demo.on || ProcessInfo.processInfo.environment["DEVTOP_CHECK"] == "1", let size = UserDefaults.standard.string(forKey: "demoWindow")?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                if let w = NSApp.windows.filter({ $0.isVisible && $0.frame.width > 600 }).max(by: { $0.frame.width < $1.frame.width }), let v = (w.screen ?? NSScreen.main)?.visibleFrame {
                    w.setFrame(NSRect(x: v.minX + 20, y: v.maxY - size[1] - 20, width: size[0], height: size[1]), display: true)
                }
            }
        }
        // Demo only: `-demoURL devtop://project?root=…&tab=Dumps` follows a link the way the widgets and CLI do.
        if Demo.on || ProcessInfo.processInfo.environment["DEVTOP_CHECK"] == "1", let u = UserDefaults.standard.string(forKey: "demoURL").flatMap(URL.init(string:)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [model] in model.open(u) }
        }
        if Demo.on, let o = UserDefaults.standard.string(forKey: "demoOpen") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { NotificationCenter.default.post(name: Tour.open, object: o) }
        }
        // DEVTOP_CHECK=1 allows the same captures and jumps on real data, to check the app against real projects.
        let check = Demo.on || ProcessInfo.processInfo.environment["DEVTOP_CHECK"] == "1"
        if check, let path = UserDefaults.standard.string(forKey: "demoSnap") {
            DispatchQueue.main.asyncAfter(deadline: .now() + (UserDefaults.standard.double(forKey: "demoSnapDelay").nonZero ?? 6)) {
                let visible = NSApp.windows.filter({ $0.isVisible && $0.frame.height > 400 })
                let smallest = UserDefaults.standard.bool(forKey: "demoSnapSmallest")
                if let main = smallest ? visible.min(by: { $0.frame.width < $1.frame.width }) : visible.max(by: { $0.frame.width < $1.frame.width }), case let w = main.attachedSheet ?? main, let v = w.contentView?.superview ?? w.contentView,
                   let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
                print("SNAP \(path)"); fflush(stdout)
            }
        }
        // `-demoQuery "cpu>1;mem>500"` searches for each in turn, three seconds apart from the fifth, to see the filters move.
        if check, let all = UserDefaults.standard.string(forKey: "demoQuery")?.split(separator: ";") {
            for (i, q) in all.enumerated() { DispatchQueue.main.asyncAfter(deadline: .now() + 5 + 3 * Double(i)) { [model] in model.query = String(q) } }
        }
        if Demo.on, UserDefaults.standard.bool(forKey: "demoShare") {
            let port = UInt16(UserDefaults.standard.string(forKey: "demoSharePort") ?? "") ?? 4000
            model.shares.share(port)
            if UserDefaults.standard.bool(forKey: "demoShareMany") { model.shares.share(port, password: "amber-reef-tide-42", hours: 8); model.shares.share(port, unpublished: true) }
        }
        // `-demoMenu YES` opens the menu bar panel, for pictures of it.
        if check, UserDefaults.standard.bool(forKey: "demoMenu") {
            Task { [model] in
                for s in model.stacks.stacks { await GitWorkStore.shared.refresh(s.root); for g in GitWorkStore.shared.states[s.root] ?? [] where Demo.on { await CIStore.shared.load(g) } }
                try? await Task.sleep(for: .seconds(3)); status.toggle()
            }
        }
        CIStore.shared.keepUp(model)
        Walkthrough.run(model)
        if check, let p = UserDefaults.standard.string(forKey: "demoProject") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [model] in model.openProject(p.hasPrefix("/") ? p : Demo.dev + "/" + p) }
        }
        if check, UserDefaults.standard.bool(forKey: "demoSetupGuide") { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [model] in model.setupGuide = true } }
        // `-demoPeek 4000` opens the details panel of the server on a port; `-demoPeek agent` of the first agent.
        if check, let p = UserDefaults.standard.string(forKey: "demoPeek") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [model] in
                if let s = model.digests.digest.servers.first(where: { String($0.port) == p }) { model.inspect(s.proc.key, port: s.port) }
                else if p == "agent", let a = model.digests.digest.agents.first { model.inspect(a.proc.key) }
            }
        }
        if Demo.on, let p = UserDefaults.standard.string(forKey: "demoLogs") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [model] in model.showProjectLogs(Demo.dev + "/" + p) }
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hotKey.refresh(); DockIcon.apply() }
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
        #if DEBUG || BENCH
        Bench.runIfAsked(model)
        #endif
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
    /// Not in the middle of a database server upgrade: quitting then would leave the server half moved.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard OwnServers.anyUpgrading else { return .terminateNow }
        let a = NSAlert()
        a.messageText = "A database server is being upgraded"
        a.informativeText = "Quit again once the upgrade is done. Quitting now would leave the server between its old and new version."
        a.addButton(withTitle: "OK")
        a.runModal()
        return .terminateCancel
    }
    func applicationWillTerminate(_ n: Notification) { DumpStore.shared.stop(); model.shutdown(); WidgetFeed.restartProcess() }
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

/// Whether Devtop has a Dock icon. Without one it lives in the menu bar, so it keeps a Dock icon whenever the menu bar
/// icon is off too: there is always a way back to it.
@MainActor enum DockIcon {
    static let key = "dockIcon"
    static var shown: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static var policy: NSApplication.ActivationPolicy { shown || !MenuBar.isOn ? .regular : .accessory }
    static func apply(activate: Bool = true) {
        guard NSApp.activationPolicy() != policy else { return }
        let front = NSApp.keyWindow
        NSApp.setActivationPolicy(policy)
        // Changing it sends Devtop behind other apps; keep the window you were using in front.
        if activate { DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true); front?.makeKeyAndOrderFront(nil) } }
    }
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
        if let p = popover { DispatchQueue.main.async { p.appearance = NSApp.effectiveAppearance } } // changed from its own menu
        if model.menuBar.enabled, item == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            i.button?.image = BrandMark.menuBar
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
        p.contentViewController = NSHostingController(rootView: MenuPanel(model: model) { [weak self] in
            self?.popover?.close(); self?.openWindow()
        })
        // Light or dark as Devtop is. Left alone it takes the menu bar's, which follows the wallpaper.
        p.appearance = NSApp.effectiveAppearance
        popover = p
        model.setMenuOpen(true)
        p.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        if let w = p.contentViewController?.view.window {
            PopoverFill.add(to: p.contentViewController?.view)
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

private extension Double { var nonZero: Double? { self == 0 ? nil : self } }
