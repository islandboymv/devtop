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
            guard let w = NSApp.windows.filter({ $0.isVisible && $0.frame.height > 400 }).max(by: { $0.frame.width < $1.frame.width }),
                  case let win = w.attachedSheet ?? w, let v = win.contentView?.superview ?? win.contentView,
                  let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        Task { @MainActor in
            await wait(6)
            // DEVTOP_WALK_WIDTH=<points> checks a narrower (or wider) window.
            if let w = ProcessInfo.processInfo.environment["DEVTOP_WALK_WIDTH"].flatMap(Double.init),
               let win = NSApp.windows.filter({ $0.isVisible && $0.frame.height > 400 }).max(by: { $0.frame.width < $1.frame.width }) {
                var f = win.frame; f.size.width = w; win.setFrame(f, display: true, animate: false); await wait(1.5)
            }
            step("start")
            for s in Section.develop + [.processes, .tree] {
                step("screen \(s.rawValue)"); model.show(s); await wait(1.5); shot("screen-\(s.rawValue)")
            }
            step("sheet mailConnect"); model.show(.mail); await wait(1); open("mailConnect"); await wait(1.2); shot("sheet-mail-connect"); open("close"); await wait(0.6)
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
}
