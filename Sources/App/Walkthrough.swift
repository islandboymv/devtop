import AppKit
import Engine
import SwiftUI

/// A walk through the real app with real data: every screen, then every project with each of its tabs and sheets.
/// Started with DEVTOP_CHECK=1 and DEVTOP_WALK=<folder>. Each step is written to <folder>/walk.log before it runs,
/// so after a crash the last line says what was being opened; a picture of each project tab goes beside it.
/// It only opens and closes things: nothing is started, stopped, shared or written.
@MainActor enum Walkthrough {
    static var folder: String? {
        guard ProcessInfo.processInfo.environment["DEVTOP_CHECK"] == "1" else { return nil }
        return ProcessInfo.processInfo.environment["DEVTOP_WALK"]
    }

    static func run(_ model: Model) {
        guard let dir = folder else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let logPath = dir + "/walk.log"
        FileManager.default.createFile(atPath: logPath, contents: nil)
        let log = FileHandle(forWritingAtPath: logPath)
        func step(_ s: String) { log?.write(Data((s + "\n").utf8)); try? log?.synchronize() }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func open(_ what: String) { NotificationCenter.default.post(name: Tour.open, object: what) }
        func shot(_ name: String) {
            for line in RowCheck.uneven() { step("  UNEVEN \(name): \(line)") }
            let big = NSApp.windows.filter { $0.isVisible && $0.frame.height > 400 }
            guard let w = name.hasPrefix("settings") ? big.min(by: { $0.frame.width < $1.frame.width }) : big.max(by: { $0.frame.width < $1.frame.width }),
                  case let win = w.attachedSheet ?? w, let v = win.contentView?.superview ?? win.contentView,
                  let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        Task { @MainActor in
            await wait(6)
            // DEVTOP_WALK_WIDTH=<points> checks a narrower (or wider) window; DEVTOP_WALK_HEIGHT=<points> a taller one,
            // taller than the screen if need be, so a picture holds a whole page.
            let env = ProcessInfo.processInfo.environment
            if let win = NSApp.windows.filter({ $0.isVisible && $0.frame.height > 400 }).max(by: { $0.frame.width < $1.frame.width }),
               env["DEVTOP_WALK_WIDTH"] != nil || env["DEVTOP_WALK_HEIGHT"] != nil {
                var f = win.frame
                if let w = env["DEVTOP_WALK_WIDTH"].flatMap(Double.init) { f.size.width = w }
                if let h = env["DEVTOP_WALK_HEIGHT"].flatMap(Double.init) { f.origin.y -= h - f.height; f.size.height = h }
                win.setFrame(f, display: true, animate: false); await wait(1.5)
            }
            step("start")
            for s in Section.develop + [.processes, .tree] {
                step("screen \(s.rawValue)"); model.show(s); await wait(1.5); shot("screen-\(s.rawValue)")
            }
            step("sheet mailConnect"); model.show(.mail); await wait(1); open("mailConnect"); await wait(1.2); shot("sheet-mail-connect"); open("close"); await wait(0.6)
            await extras(model, step, open, shot)
            if ProcessInfo.processInfo.environment["DEVTOP_WALK_SCREENS"] == "1" { step("WALK-DONE"); return }
            // Every project Devtop knows: running, saved and suggested.
            let live = (model.live.snapshot?.procs ?? []).compactMap(\.projectRoot)
            var roots = Array(Set(live + model.stacks.stacks.map(\.root) + model.stacks.suggestions.map(\.root))).sorted()
            // DEVTOP_WALK_ONLY=<path> walks that one project.
            if let only = ProcessInfo.processInfo.environment["DEVTOP_WALK_ONLY"] { roots = [only] }
            step("projects \(roots.count)")
            for (i, root) in roots.enumerated() {
                let name = (root as NSString).lastPathComponent
                step("project \(i + 1)/\(roots.count) \(root)")
                model.openProject(root); await wait(2)
                for t in ProjectTab.allCases {
                    step("  tab \(t.rawValue)"); open("tab-\(t.rawValue)"); await wait(0.9); shot("p-\(name)-\(t.rawValue)")
                    // The rest of a long page, a screenful at a time.
                    if let sv = pageScroller() {
                        var page = 2
                        while page <= 6, let doc = sv.documentView, sv.contentView.bounds.maxY < doc.bounds.height - 4 {
                            let y = min(doc.bounds.height - sv.contentView.bounds.height, sv.contentView.bounds.minY + sv.contentView.bounds.height - 60)
                            sv.contentView.scroll(to: NSPoint(x: 0, y: y)); sv.reflectScrolledClipView(sv.contentView); await wait(0.7)
                            shot("p-\(name)-\(t.rawValue)-\(page)"); page += 1
                        }
                        sv.contentView.scroll(to: .zero); sv.reflectScrolledClipView(sv.contentView)
                    }
                }
                open("tab-\(ProjectTab.overview.rawValue)")
                for sheet in ["editStack", "addService", "preview", "domain", "share"] {
                    step("  sheet \(sheet)"); open(sheet); await wait(sheet == "share" || sheet == "editStack" ? 2.5 : 0.9)
                    if sheet == "share" || sheet == "editStack" { shot("p-\(name)-\(sheet)") }
                    open("close"); NSApp.windows.compactMap(\.attachedSheet).forEach { $0.sheetParent?.endSheet($0) }; await wait(0.6)
                }
                step("  logs"); model.showProjectLogs(root); await wait(2.5); shot("p-\(name)-logs"); model.logs = nil; await wait(0.6)
            }
            step("WALK-DONE"); print("WALK-DONE"); fflush(stdout)
        }
    }

    /// The scroll view that holds the page: the tallest one in the main window.
    private static func pageScroller() -> NSScrollView? {
        guard let w = NSApp.windows.filter({ $0.isVisible && $0.frame.height > 400 }).max(by: { $0.frame.width < $1.frame.width }), let root = w.contentView else { return nil }
        var all: [NSScrollView] = []
        func walk(_ v: NSView) { if let s = v as? NSScrollView, s.frame.width > 500 { all.append(s) }; v.subviews.forEach(walk) }
        walk(root)
        return all.max { ($0.documentView?.bounds.height ?? 0) < ($1.documentView?.bounds.height ?? 0) }
    }

    /// Settings, and on sample data the sheets and windows that need something picked first.
    private static func extras(_ model: Model, _ step: (String) -> Void, _ open: (String) -> Void, _ shot: (String) -> Void) async {
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func sheet(_ name: String, _ settle: Double = 1.4, show: () -> Void, hide: () -> Void) async {
            step("sheet \(name)"); show(); await wait(settle); shot("sheet-" + name); hide(); await wait(0.8)
        }
        if Demo.on {
            model.section = .overview; await wait(1)
            await sheet("domains", show: { model.domainTarget = model.digests.digest.servers.first { $0.port == 4000 } }, hide: { model.domainTarget = nil })
            await sheet("diagnose", 8, show: { model.diagnoseSheet = true }, hide: { model.diagnoseSheet = false })
            await sheet("new-project", show: { model.newProject() }, hide: { open("close") })
            await sheet("palette", show: { open("palette") }, hide: { model.palette = false })
            for n in ["db-upgrade", "secrets-share", "secrets-import"] {
                await sheet(n, show: { open(n) }, hide: { open("close") })
            }
            model.section = .projects; await wait(1)
            await sheet("stack-editor", show: { open("stack") }, hide: { open("close") })
            model.section = .ports; await wait(1)
            await sheet("docker-logs", show: { open("dockerLogs") }, hide: { open("close") })
            await sheet("welcome", show: { open("welcome") }, hide: { open("close") })
        }
        open("settings"); await wait(1.5)
        for t in SettingsView.tabs.map(\.id) { step("settings \(t)"); open("settings-" + t); await wait(1.2); shot("settings-" + t) }
        NSApp.windows.first { $0.identifier?.rawValue.contains("Settings") == true || $0.title == "Data" }?.close()
        await wait(0.5)
    }
}

/// Finds controls that sit side by side but differ in height or aren't level. The shared controls put an invisible
/// `Probe` behind themselves while a walkthrough runs; this compares the probes' frames in every open window.
@MainActor enum RowCheck {
    static let on = Walkthrough.folder != nil || ProcessInfo.processInfo.environment["DEVTOP_E2E"] != nil

    final class Probe: NSView {
        var name = ""
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    struct Box: Equatable { let name: String, frame: CGRect }

    /// Neighbours (within `gap` points of each other on one line) that don't match, described one per line.
    nonisolated static func compare(_ boxes: [Box], gap: CGFloat = 36) -> [String] {
        func kind(_ b: Box) -> Bool { b.name.hasPrefix("tag ") }
        let list = boxes.sorted { $0.frame.minX < $1.frame.minX }
        var out: [String] = []
        for (i, a) in list.enumerated() {
            for b in list[(i + 1)...] where kind(a) == kind(b) {
                let space = b.frame.minX - a.frame.maxX
                guard space > -1, space <= gap else { continue }
                let shared = min(a.frame.maxY, b.frame.maxY) - max(a.frame.minY, b.frame.minY)
                guard shared > min(a.frame.height, b.frame.height) / 2 else { continue }
                guard abs(a.frame.height - b.frame.height) > 0.6 || abs(a.frame.midY - b.frame.midY) > 0.6 else { continue }
                func f(_ v: CGFloat) -> String { String(format: "%.1f", v) }
                out.append("[\(a.name)] \(f(a.frame.height)) high beside [\(b.name)] \(f(b.frame.height)), centres \(f(abs(a.frame.midY - b.frame.midY))) apart, at \(Int(a.frame.minX)),\(Int(a.frame.midY))")
            }
        }
        return out
    }

    static func uneven() -> [String] {
        NSApp.windows.filter(\.isVisible).flatMap { w -> [String] in
            guard let root = w.contentView?.superview ?? w.contentView else { return [] }
            var boxes: [Box] = []
            func walk(_ v: NSView) {
                if v.isHidden || v.alphaValue == 0 { return }
                if let p = v as? Probe, p.bounds.width > 1 {
                    var f = p.convert(p.bounds, to: root); if !root.isFlipped { f.origin.y = root.bounds.height - f.maxY }
                    boxes.append(Box(name: p.name, frame: f))
                }
                v.subviews.forEach(walk)
            }
            walk(root)
            return compare(boxes)
        }
    }
}

private struct ProbeView: NSViewRepresentable {
    let name: String
    func makeNSView(context: Context) -> RowCheck.Probe { let v = RowCheck.Probe(); v.name = name; return v }
    func updateNSView(_ v: RowCheck.Probe, context: Context) { v.name = name }
}

extension View {
    /// Lets a walkthrough measure this control; adds nothing otherwise.
    @ViewBuilder func measured(_ name: @autoclosure () -> String) -> some View {
        if RowCheck.on { background(ProbeView(name: name()).accessibilityHidden(true)) } else { self }
    }
}
