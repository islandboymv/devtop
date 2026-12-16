#if DEBUG || BENCH
import AppKit
import Engine
import SwiftUI

/// Times every screen, project tab, Settings page and the palette in the real window, then what each costs while it stays open.
/// Started by scripts/bench.sh with DEVTOP_BENCH=<file>. It only opens things: nothing is started, stopped or written.
///   first    from asking for a screen until its first frame is committed
///   longest  the longest the main thread was busy without a break in the second after, so the longest freeze
///   work     all the main thread's work in that second
/// "open" is the first visit, "again" the middle one of five more.
@MainActor final class Bench {
    private let model: Model, out: FileHandle?
    private var woke = 0.0, busy = 0.0, longest = 0.0, idleAt = 0.0, waiting = false
    private typealias Row = (name: String, first: Double, longest: Double, work: Double)
    private var rows: [Row] = [], unfinished: [String] = []

    static func runIfAsked(_ model: Model) {
        guard let path = ProcessInfo.processInfo.environment["DEVTOP_BENCH"] else { return }
        FileManager.default.createFile(atPath: path, contents: nil)
        let b = Bench(model, FileHandle(forWritingAtPath: path))
        Task { await b.run() }
    }
    private init(_ m: Model, _ o: FileHandle?) { model = m; out = o }

    private func say(_ s: String) { out?.write(Data((s + "\n").utf8)) }
    private func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    private static var now: Double { ProcessInfo.processInfo.systemUptime * 1000 }
    /// User and system time of the whole app so far, in milliseconds.
    private static var cpu: Double {
        var r = rusage(); getrusage(RUSAGE_SELF, &r)
        return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) * 1000 + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1000
    }
    static func footprint() -> Double {
        var r = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
        return Double(r.ri_phys_footprint) / 1_048_576
    }

    /// The main run loop's own account of when it works and when it waits.
    private func watch() {
        woke = Self.now
        for (activity, order) in [(CFRunLoopActivity.afterWaiting, Int.min), (.beforeWaiting, Int.max)] {
            let o = CFRunLoopObserverCreateWithHandler(nil, activity.rawValue, true, order) { _, a in
                MainActor.assumeIsolated {
                    if a == .afterWaiting { self.woke = Self.now } else {
                        let t = Self.now, d = t - self.woke
                        self.busy += d; self.longest = max(self.longest, d); self.woke = t
                        if self.waiting { self.waiting = false; self.idleAt = t }
                    }
                }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
        }
    }

    private func time(_ name: String, settle: Double = 1, _ act: () -> Void) async {
        await wait(0.15)
        let t = Self.now
        busy = 0; longest = 0; woke = t; waiting = true
        act()
        await wait(settle)
        if !Frames.idle { unfinished.append(name) }
        rows.append((name, idleAt - t, longest, busy))
        say(String(format: "%@\t%.0f\t%.0f\t%.0f", name, idleAt - t, longest, busy))
    }

    private func run() async {
        watch()
        model.alwaysVisible = true; model.setVisible(true)
        await wait(6)
        let window = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
        window?.setFrame(NSRect(x: 40, y: 40, width: 1400, height: 900), display: true)
        await wait(2)
        func open(_ s: String) { NotificationCenter.default.post(name: Tour.open, object: s) }
        let screens = Section.sidebar.filter(\.shown) + [.tree]
        // DEVTOP_BENCH_SOAK=12: that many passes over every screen, to see whether memory levels off.
        if let n = ProcessInfo.processInfo.environment["DEVTOP_BENCH_SOAK"].flatMap(Int.init) {
            // DEVTOP_BENCH_ONLY=Git: just that screen and Overview in turn, to find which one keeps something.
            let only = ProcessInfo.processInfo.environment["DEVTOP_BENCH_ONLY"].flatMap(Section.init(rawValue:)), all = only.map { [$0, .overview] } ?? Section.allCases
            for i in 1...n {
                for k in 0..<90 { model.section = all[k % all.count]; if ProcessInfo.processInfo.environment["DEVTOP_BENCH_SEARCH"] != nil { model.query = k % 3 == 0 ? "node" : "" }; await wait(0.2) }
                model.query = ""
                await wait(3); say(String(format: "pass %d\t%.0f MB", i, Self.footprint()))
            }
            say("soaked"); await wait(ProcessInfo.processInfo.environment["DEVTOP_BENCH_HOLD"].flatMap(Double.init) ?? 0); exit(0)
        }
        // DEVTOP_BENCH_OPEN=Domains (or project, general or logs; a sheet's figure includes macOS sliding it open, about 300 ms): only opens that one, over and over, to see in `sample` where the time goes.
        if let one = ProcessInfo.processInfo.environment["DEVTOP_BENCH_OPEN"] {
            let want = ProcessInfo.processInfo.environment["DEVTOP_BENCH_PROJECT"], root = (model.stacks.stacks.first { $0.name == want } ?? model.stacks.stacks.first)?.root
            for _ in 0..<25 {
                model.logs = nil; model.show(.history); if one == "general" { open("settings-data") }; await wait(0.5)
                await time("open " + one, settle: 0.5) {
                    if one == "logs", let root { model.showProjectLogs(root) } else if one == "project", let root { model.openProject(root) } else if one == "general" { open("settings-general") } else if let s = Section(rawValue: one) { model.show(s) }
                }
            }
            say("done"); exit(0)
        }
        say("# first\tlongest\twork (ms)")
        model.section = .history; await wait(1)
        for s in screens { await time("open " + s.rawValue) { model.show(s) } }
        // Five more visits to each, in turn: a single one varies by tens of milliseconds with how awake the Mac's cores are.
        let firstVisits = rows.count
        for _ in 0..<5 { for s in screens { await time("visit " + s.rawValue, settle: 0.6) { model.show(s) } } }
        let visits = Dictionary(grouping: rows[firstVisits...], by: \.name); rows.removeSubrange(firstVisits...)
        for s in screens {
            func mid(_ v: (Row) -> Double) -> Double { let a = visits["visit " + s.rawValue]!.map(v).sorted(); return a[a.count / 2] }
            rows.append(("again " + s.rawValue, mid(\.first), mid(\.longest), mid(\.work)))
            say(String(format: "%@\t%.0f\t%.0f\t%.0f", rows.last!.name, rows.last!.first, rows.last!.longest, rows.last!.work))
        }
        // The biggest saved project, or the one named in DEVTOP_BENCH_PROJECT.
        let want = ProcessInfo.processInfo.environment["DEVTOP_BENCH_PROJECT"]
        if let st = model.stacks.stacks.first(where: { $0.name == want }) ?? model.stacks.stacks.max(by: { $0.parts.count < $1.parts.count }) {
            model.show(.overview); await wait(1)
            await time("project") { model.openProject(st.root) }
            for t in ProjectTab.allCases { await time("project " + t.rawValue) { open("tab-" + t.rawValue) } }
            open("tab-" + ProjectTab.overview.rawValue)
            await time("project logs") { model.showProjectLogs(st.root) }
            model.logs = nil; await wait(0.6)
        }
        model.show(.overview); await wait(1)
        await time("palette") { open("palette") }
        for q in ["s", "sh", "re", "rest", "3000"] { await time("palette “\(q)”", settle: 0.4) { open("palette:" + q) } }
        open("close"); NSApp.keyWindow?.makeFirstResponder(nil); await wait(0.5)
        let t = Self.now; for _ in 0..<50 { _ = Palette.items(model, "sho") }
        say(String(format: "palette items, each\t%.1f", (Self.now - t) / 50))
        for p in SettingsView.tabs { await time("settings " + p.id) { open("settings-" + p.id) } }
        NSApp.windows.filter { $0 !== window && $0.styleMask.contains(.titled) && $0.isVisible }.forEach { $0.close() }

        let slow = rows.filter { $0.first > 100 || $0.longest > 100 }
        say("# \(rows.count) opened, \(slow.count) over 100 ms: " + slow.map(\.name).joined(separator: ", "))
        say(unfinished.isEmpty ? "# every page was complete when measured" : "# STILL BUILDING when measured: " + unfinished.joined(separator: ", "))
        // What each screen costs while it stays open, as a share of one core.
        say("# staying open: % of one core")
        let secs = Double(ProcessInfo.processInfo.environment["DEVTOP_BENCH_SECONDS"] ?? "") ?? 10
        for s in screens {
            model.show(s); await wait(3)
            let c = Self.cpu; await wait(secs)
            say(String(format: "stay %@\t%.2f%%", s.rawValue, (Self.cpu - c) / secs / 10))
        }
        say(String(format: "memory\t%.0f MB", Self.footprint()))
        model.show(.overview); await wait(1)
        model.alwaysVisible = false; window?.orderOut(nil); model.setVisible(false); await wait(3)
        let c = Self.cpu; await wait(secs * 6)
        say(String(format: "stay hidden\t%.2f%%", (Self.cpu - c) / (secs * 6) / 10))
        say("done")
        exit(0)
    }
}
#endif
