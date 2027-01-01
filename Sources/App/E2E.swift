#if DEBUG
import AppKit
import Engine
import ScreenCaptureKit
import SwiftUI

/// Drives the real window and checks the result. Only ever stops processes it started itself.
@MainActor final class E2E {
    private let model: Model, status: StatusItem
    private let dir = ProcessInfo.processInfo.environment["DEVTOP_E2E"]!
    private var passed = 0, failed = 0, children: [Process] = [], orphans: [Int32] = []
    private var alerts: [String] = [], answer = true

    init(_ m: Model, _ s: StatusItem) { model = m; status = s }
    func start() {
        model.alwaysVisible = true; model.setVisible(true)
        for m in Module.allCases { model.modules.set(m, true) } // test every module
        model.ask = { [self] a in alerts.append(a.messageText); return answer }
        model.tell = { [self] a in alerts.append(a.messageText) }
        Task { await run() }
    }
    private func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
        if ok { passed += 1 } else { failed += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(ok ? "" : "  → " + detail())"); fflush(stdout)
    }
    private func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    private func until(_ t: Double = 8, _ f: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(t)
        while Date() < end { if f() { return true }; await wait(0.1) }
        return f()
    }
    private func spawn(_ exe: String, _ args: [String], cwd: String) -> Process {
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args; p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        try? p.run(); children.append(p); return p
    }
    private func proc(_ pid: Int32) -> Proc? { model.live.snapshot?.procs.first { $0.pid == pid } }
    private var window: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true } }
    private var rows: [[String]] { model.table?.visibleRows ?? [] }
    /// Every port the Ports page lists for the current search, in page order.
    private var portPage: PortsPage { PortsPage.build(model.live.snapshot?.procs ?? [], query: model.query) }
    private var portRows: [Server] { let p = portPage; return p.dev + p.services + p.apps.flatMap(\.servers) }

    /// Captures a window as it appears on screen, through the window server: Liquid Glass is drawn by the compositor,
    /// so a view's own drawing (cacheDisplay) leaves glass screens blank. Falls back to that drawing when capture is refused.
    private func shot(_ name: String, _ w: NSWindow? = nil) async -> Int {
        guard let w = w ?? window else { return 0 }
        var image: CGImage?
        if let c = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
           let sw = c.windows.first(where: { $0.windowID == CGWindowID(w.windowNumber) }) {
            let cfg = SCStreamConfiguration()
            cfg.width = Int(sw.frame.width * w.backingScaleFactor); cfg.height = Int(sw.frame.height * w.backingScaleFactor)
            cfg.showsCursor = false
            image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: sw), configuration: cfg)
        }
        if image == nil, let c = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) {
            // A sheet isn't offered as a window of its own: capture this app's windows on the display and crop to the sheet.
            let mine = c.windows.filter { $0.owningApplication?.processID == getpid() }
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            let r = CGRect(x: w.frame.minX, y: top - w.frame.maxY, width: w.frame.width, height: w.frame.height)
            if let d = c.displays.first(where: { $0.frame.intersects(r) }), !mine.isEmpty {
                let cfg = SCStreamConfiguration(), k = w.backingScaleFactor
                cfg.width = Int(d.frame.width * k); cfg.height = Int(d.frame.height * k); cfg.showsCursor = false
                let full = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, including: mine), configuration: cfg)
                image = full?.cropping(to: CGRect(x: (r.minX - d.frame.minX) * k, y: (r.minY - d.frame.minY) * k, width: r.width * k, height: r.height * k))
            }
        }
        if image == nil, let v = w.contentView?.superview, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep); image = rep.cgImage
        }
        guard let image else { return 0 }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        // Distinct colours in the content area, from just below the toolbar: a blank screen has only a few.
        var seen = Set<UInt32>()
        for x in stride(from: rep.pixelsWide / 7, to: rep.pixelsWide - 4, by: 3) { for y in stride(from: rep.pixelsHigh / 14, to: rep.pixelsHigh - 4, by: 3) {
            if let c = rep.colorAt(x: x, y: y) { seen.insert(UInt32(c.redComponent * 255) << 16 | UInt32(c.greenComponent * 255) << 8 | UInt32(c.blueComponent * 255)) }
        } }
        return seen.count
    }
    private static func footprint() -> Double {
        var r = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
        return Double(r.ri_phys_footprint) / 1_048_576
    }

    private func devTools(base: String, proj: String, py: String) async {
        // Stacks: start, logs, port guard, stop. Port 8196 is unregistered and only used here.
        let root = base + "/e2e-stack"
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        let part = StackPart(name: "web", command: "\(py) -u -m http.server 8196 --bind 127.0.0.1", port: 8196)
        let stack = Stack(root: root, parts: [part])
        model.stacks.save(stack)
        check(StackFile.load().contains { $0.root == root }, "stacks: saved to the test file")
        model.section = .projects; await wait(1.5)
        model.stacks.start(stack, procs: model.live.snapshot?.procs ?? [])
        _ = await until(10) { self.model.stacks.runner.started(root, "web") != nil }
        let started = model.stacks.runner.started(root, "web")
        check(started != nil, "stacks: part starts")
        check(await until(15) { self.model.live.snapshot?.procs.contains { $0.listeners.contains { $0.port == 8196 } } == true }, "stacks: server listens on its port")
        let log = started.map { (try? String(contentsOfFile: $0.log, encoding: .utf8)) ?? "" } ?? ""
        check(await until(8) { ((try? String(contentsOfFile: started?.log ?? "", encoding: .utf8)) ?? "").contains("Serving HTTP") }, "stacks: output goes to its log", log)
        let clash = Stack(root: proj, parts: [StackPart(name: "other", command: "true", port: 8196)])
        model.stacks.start(clash, procs: model.live.snapshot?.procs ?? [])
        check(model.stacks.runner.started(proj, "other") == nil, "stacks: a busy port is refused")
        if let p = model.live.snapshot?.procs.first(where: { $0.listeners.contains { $0.port == 8196 } }) {
            model.showLogs("e2e", proc: p, root: root)
            check(await until(5) { self.model.logs?.sources.contains { $0.name.hasPrefix("Output of web") } == true }, "logs: stack output is offered for its process", "\(model.logs?.sources.map(\.name) ?? [])")
            await wait(1.5); let sheet = NSApp.windows.first { $0.sheetParent != nil && $0.isVisible }; check(sheet.map { $0.frame.width > 400 && $0.contentView != nil } == true, "logs: viewer opens")
            model.logs = nil; await wait(0.5)
            let hits = Palette.items(model, "who 8196")
            check(hits.first?.title.contains(":8196 is") == true, "palette: who 8196 finds the server", "\(hits.map(\.title))")
            check(Palette.items(model, "8199").first?.title == ":8199 is free", "palette: a free port says so")
        }

        // Response checks on a watched server
        model.checks.toggle(8196)
        check(await until(12) { self.model.checks.last["port:8196"]?.hasPrefix("200") == true }, "checks: watched server answers", model.checks.last["port:8196"] ?? "")
        check(model.history?.checks("port:8196", since: Date().addingTimeInterval(-120)).isEmpty == false, "checks: saved to history")
        model.checks.toggle(8196)
        check(!model.checks.isWatched(8196), "checks: unwatch")

        // Restart, as the "has grown to" note's button does: a new process on the same port.
        let before = model.live.snapshot?.procs.first { $0.listeners.contains { $0.port == 8196 } }?.key
        check(before.flatMap { self.model.stacks.part(of: $0, procs: self.model.live.snapshot?.procs ?? [])?.part.name } == "web", "stacks: a process is matched to its part")
        model.stacks.restartRunning(stack, part, model: model)
        check(await until(25) { self.model.live.snapshot?.procs.contains { p in p.key != before && p.listeners.contains { $0.port == 8196 } } == true }, "stacks: restart gives the part a new process")

        model.stacks.stop(stack, model: model)
        check(await until(10) { self.model.stacks.runner.started(root, "web") == nil }, "stacks: stop ends the part")
        check(await until(10) { self.model.live.snapshot?.procs.contains { $0.listeners.contains { $0.port == 8196 } } == false }, "stacks: port is free again")
        check(alerts.isEmpty || !alerts.last!.contains("e2e-stack"), "stacks: stopping its own part needs no question", "\(alerts)")
        model.stacks.remove(stack)

        // Leftovers: a server orphaned from an agent-style scratch folder (port 8197, unregistered).
        let scratch = NSTemporaryDirectory() + "codex-e2e-\(getpid())/scratchpad"
        try? FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true)
        let sh = spawn("/bin/sh", ["-c", "\(py) -m http.server 8197 --bind 127.0.0.1 >/dev/null 2>&1 & echo $!"], cwd: scratch)
        sh.waitUntilExit()
        model.section = .agents
        check(await until(20) {
            if let l = self.model.extras.leftovers.first(where: { $0.proc.listeners.contains { $0.port == 8197 } }) { if !self.orphans.contains(l.proc.pid) { self.orphans.append(l.proc.pid) }; return true }
            return false
        }, "leftovers: orphaned scratch-folder server is found")
        check(await until(14) { self.model.digests.digest.insights.contains { $0.kind == .leftover } }, "leftovers: shown in Worth a look")
        // Even if detection failed, stop the orphan this test started (only ours: our port and our scratch folder).
        for p in model.live.snapshot?.procs ?? [] where p.listeners.contains(where: { $0.port == 8197 }) && p.cwd.contains("codex-e2e-\(getpid())") && !orphans.contains(p.pid) { orphans.append(p.pid) }
        for pid in orphans { kill(pid, SIGTERM) }
        try? FileManager.default.removeItem(atPath: (scratch as NSString).deletingLastPathComponent)

        // Build timing: a process whose command line reads "npm run build" inside a project.
        let builds = model.extras.builds
        let bin = base + "/bin"
        try? FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: bin + "/npm", contents: Data("#!/bin/sh\nsleep 4\n".utf8), attributes: [.posixPermissions: 0o755])
        _ = spawn(bin + "/npm", ["run", "build"], cwd: proj)
        check(await until(20) { self.model.extras.builds > builds }, "builds: a finished build is recorded")
        check(model.history?.builds(since: Date().addingTimeInterval(-120)).contains { $0.command == "npm run build" && $0.seconds >= 3 } == true, "builds: saved with its duration",
              "\(model.history?.builds(since: Date().addingTimeInterval(-120)).map { "\($0.command) \($0.seconds)" } ?? [])")

        // Diagnose
        let findings = await model.diagnose(seconds: 2) { _ in }
        check(!findings.isEmpty, "diagnose: explains what it saw", "\(findings.map(\.title))")
        model.diagnoseSheet = true; await wait(1); check(model.diagnoseSheet, "diagnose: sheet opens"); model.diagnoseSheet = false; await wait(13)

        // Read-only integrations: nothing of the person's is started, stopped or deleted.
        if DBngin.installed {
            let list = await Task.detached { DBngin.servers() }.value
            check(list != nil, "databases: DBngin lists its servers", "")
        }
        if Brew.installed {
            let list = await Task.detached { Brew.services() }.value
            check(list != nil, "homebrew: brew services lists its services", "")
            model.section = .brew; await wait(3)
            check(model.section == .databases && Section.develop.contains(.databases), "homebrew: opens Services")
        }
        // Local model servers, against a stand-in for Ollama's API (scripts/fake-ollama.py on 8198).
        let models = await Ollama.loaded(port: 8198)
        check(models?.map(\.name) == ["e2e-model:1b"] && models?.first?.unloads == nil, "models: loaded models are read", "\(String(describing: models))")
        let unloadErr = await Ollama.unload("e2e-model:1b", port: 8198)
        let afterUnload = await Ollama.loaded(port: 8198)
        check(unloadErr == nil && afterUnload == [], "models: unload frees the model", "\(String(describing: unloadErr)) \(String(describing: afterUnload))")
        check(await Ollama.loaded(port: 8199) == nil, "models: nothing listening means no answer, not an error")
        let old = base + "/old-proj"
        try? FileManager.default.createDirectory(atPath: old + "/node_modules", withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: old + "/node_modules/big.bin", contents: Data(count: 25 << 20))
        FileManager.default.createFile(atPath: old + "/package.json", contents: Data("{}".utf8))
        let past = Date().addingTimeInterval(-120 * 86400)
        for f in ["", "/package.json", "/node_modules"] { try? FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: old + f) }
        let found = await Task.detached { Cleanup.suggest(projects: base) }.value
        check(found.contains { $0.title == "old-proj › node_modules" }, "cleanup: stale node_modules is suggested", "\(found.map(\.title))")
        check(!found.contains { $0.title.hasPrefix("e2e-proj") }, "cleanup: active projects are left alone")

        // Modules: a switched-off module leaves the sidebar, clears its data and stops its background work.
        model.section = .ports; await wait(2)
        model.modules.set(.docker, false); await wait(1)
        check(model.section == .ports, "modules: Docker off keeps Servers open", "\(model.section)")
        await wait(5)
        check(model.docker.containers.isEmpty && model.docker.available == nil, "modules: Docker off stops polling")
        check(Palette.items(model, "docker").allSatisfy { $0.id != "sDocker" }, "modules: palette hides it")
        model.modules.set(.docker, true); await wait(1)
        check(Module.docker.isOn, "modules: Docker back on")
        model.modules.set(.agents, false); model.section = .overview; await wait(5)
        check(model.digests.digest.agents.isEmpty && model.extras.leftovers.isEmpty, "modules: agents off stops tracking")
        model.modules.set(.agents, true)
        model.modules.set(.registry, false); await wait(1)
        check(model.registry == nil, "modules: registry off unloads it")
        model.modules.set(.registry, true); await wait(1)
        model.section = .databases; await wait(1)
        model.modules.set(.brew, false); await wait(1)
        check(Section.databases.shown && model.section == .databases, "modules: Homebrew off keeps Services for the databases", "\(model.section)")
        check(Palette.items(model, "homebrew").allSatisfy { $0.id != "sHomebrew" }, "modules: palette hides Homebrew")
        model.modules.set(.databases, false); await wait(1)
        check(!Section.databases.shown && model.section != .databases, "modules: Databases and Homebrew both off hide Services", "\(model.section)")
        model.modules.set(.databases, true); model.modules.set(.brew, true); await wait(1)
        check(Section.develop.contains(.databases), "modules: Services back on")
        model.modules.set(.models, false); await wait(1)
        check(!Module.models.isOn, "modules: local models off")
        model.modules.set(.models, true)
        model.modules.set(.simulators, false); await wait(1)
        check(!Module.simulators.isOn, "modules: simulators off")
        model.modules.set(.simulators, true)
        // A simulator booted on this Mac is listed with its memory; with none, simctl isn't asked at all.
        let procs = model.live.snapshot?.procs ?? []
        if Simulators.roots(procs).isEmpty { print("INFO  simulators: none booted, simctl not asked") }
        else if let sims = await Task.detached(operation: { Simulators.booted(procs: procs) }).value {
            check(!sims.isEmpty && sims.allSatisfy { ($0.memory ?? 0) > 0 }, "simulators: booted ones listed with their memory", "\(sims.map { "\($0.name) \($0.memory ?? 0)" })")
        }
    }

    private func run() async {
        let began = Date(); _ = began
        let base = dir + "/work", proj = base + "/e2e-proj"
        try? FileManager.default.createDirectory(atPath: proj, withIntermediateDirectories: true)
        let g = spawn("/usr/bin/git", ["init", "-q", "-b", "e2e-branch", proj], cwd: base); g.waitUntilExit()
        let py = "/usr/bin/python3"
        check(await until { self.model.live.snapshot != nil && self.window != nil }, "launch: window and first sample")
        check(await until { (self.model.live.stats.cpu) > 0 }, "launch: CPU figures arrive")

        // --- servers, ports, search
        let web = spawn(py, ["-m", "http.server", "8192", "--bind", "127.0.0.1"], cwd: proj)
        model.section = .ports
        guard await until(15, { self.portRows.contains { $0.port == 8192 } }) else { check(false, "ports: a new server appears"); for c in children where c.isRunning { kill(c.processIdentifier, SIGKILL) }; print("RESULT aborted"); exit(1) }
        check(true, "ports: a new server appears")
        check(await until(40) { self.portPage.dev.first { $0.port == 8192 }?.proc.project == "e2e-proj" }, "ports: listed under your servers with its project", "\(portRows.first { $0.port == 8192 }.map { "\($0.proc.project ?? "-")" } ?? "")")
        let sorted = portPage.dev.map(\.port)
        check(sorted == sorted.sorted(), "ports: sorted by port")
        check(portPage.apps.allSatisfy { Set($0.servers.map(\.proc.key)).count == 1 }, "ports: other apps grouped by app")
        for (q, n) in [("port:8192", 1), ("project:e2e-proj", 1), ("port:1", 0), ("8192 zzz", 0), ("is:server port:8192", 1)] {
            model.query = q; await wait(0.4)
            check(portRows.count == n, "search '\(q)' gives \(n)", "\(portRows.count)")
        }
        model.query = ""
        check(await Integrations.check(URL(string: "http://localhost:8192")!).hasPrefix("200"), "health check: a live server answers 200")
        check(await Integrations.check(URL(string: "http://localhost:8199")!) == "No HTTP response", "health check: a closed port says so")

        // --- overview
        model.section = .overview
        check(await until(10) { self.model.digests.digest.servers.contains { $0.port == 8192 } }, "overview: server card present")
        check(await until(30) { self.model.git.info.values.contains { $0.branch == "e2e-branch" } }, "overview: git branch found")
        // e2e.sh writes a PORTS.md of its own that gives 8195 to a made-up project, so this doesn't depend on this Mac's list.
        check(model.registry?.owner(8195) == "orchard", "registry: PORTS.md is read", model.registry?.owner(8195) ?? "no owner")
        let bad = spawn(py, ["-m", "http.server", "8195", "--bind", "127.0.0.1"], cwd: proj)
        check(await until(14) { self.model.digests.digest.insights.contains { $0.kind == .conflict && $0.port == 8195 } }, "registry: conflict flagged", "running: \(bad.isRunning)")
        check(model.digests.digest.insights.first?.kind == .conflict, "registry: conflict listed first", "\(model.digests.digest.insights.map(\.title))")
        bad.terminate(); bad.waitUntilExit()
        check(await until(14) { !self.model.digests.digest.insights.contains { $0.port == 8195 } }, "registry: conflict clears when the server stops")
        check(await until(14) { self.model.events.events.contains { $0.port == 8192 || $0.port == 8195 } }, "activity: starts and stops are recorded")

        // --- projects
        model.section = .projects
        var projectRoot: String { model.digests.digest.projects.first { $0.name.hasPrefix("e2e-proj") }?.root ?? "" }
        check(await until(10) { !projectRoot.isEmpty }, "projects: project listed")
        check(await until(30) { self.model.git.info[projectRoot]?.branch.hasPrefix("e2e-branch") == true }, "projects: branch shown")
        check(model.digests.digest.servers.contains { $0.proc.projectRoot == projectRoot && $0.port == 8192 }, "projects: its server is on its card")
        check(!model.section.isTable, "projects: cards, no inspector")
        check(Integrations.report("t", model.procs(in: projectRoot), git: nil).contains("8192"), "projects: Markdown report includes ports")

        // --- processes
        model.section = .processes; model.query = ""; await wait(1.5)
        check(rows.count > 200, "processes: full list", "\(rows.count)")
        if let o = model.table?.view {
            o.sortDescriptors = [NSSortDescriptor(key: "memory", ascending: false)]; await wait(0.6)
            let m = (0..<min(40, o.numberOfRows)).compactMap { (o.item(atRow: $0) as? Node)?.memory }
            check(m == m.sorted(by: >), "processes: sorts by memory")
            o.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]; await wait(0.6)
            let n = (0..<min(40, o.numberOfRows)).compactMap { (o.item(atRow: $0) as? Node)?.proc?.label }
            check(n == n.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, "processes: sorts by name")
        }
        model.inspect(proc(web.processIdentifier)!.key)
        model.section = .tree
        let filtered = model.query; model.section = .overview
        check(filtered.hasPrefix("pid:") && model.query.isEmpty, "inspector: its filter goes when leaving the screen", model.query)
        model.query = "typed"; model.section = .processes
        check(model.query == "typed", "search: one typed by hand stays"); model.query = ""
        model.inspect(proc(web.processIdentifier)!.key)
        check(await until { self.model.details.proc?.pid == web.processIdentifier && self.model.details.detail != nil }, "inspector: shows the process")
        check(model.details.proc?.command.contains("http.server") == true, "inspector: full command")
        check(model.details.detail?.sockets.contains { $0.contains("8192") } == true, "inspector: sockets")
        check(model.details.ancestors.contains { $0.pid == getpid() }, "inspector: shows what started it")
        check(model.details.detail?.threads ?? 0 > 0, "inspector: threads")

        // --- the details panel: a clicked server opens beside the screen it is on
        model.section = .ports; let key = proc(web.processIdentifier)!.key
        model.inspect(key, port: 8192); await wait(1)
        check(model.section == .ports && model.query.isEmpty && model.details.proc?.key == key, "panel: opens beside Servers, nothing filtered")
        let window = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
        if let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window?.windowNumber ?? 0, context: nil,
                                      characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) { _ = window?.performKeyEquivalent(with: esc) }
        await wait(0.5)
        check(model.peek == nil && model.selection == nil, "panel: Esc closes it")
        model.inspect(key, port: 8192); model.inspect(key, port: 8192)
        check(model.peek == nil, "panel: a second click closes it")
        model.inspect(key, port: 8192); model.section = .overview
        check(model.peek == nil, "panel: another screen closes it")
        model.inspect(key); check(model.peek?.port == 8192, "panel: a process that serves a port opens as its server")
        model.showInProcesses(key)
        check(model.section == .processes && model.peek == nil && model.selection == key, "panel: Show in Processes finds it in the list", "\(model.query)")

        // --- tree
        model.section = .tree; model.query = "pid:\(web.processIdentifier)"; await wait(1)
        check(rows.count >= 3 && rows.last?.contains { $0.contains("http.server") } == true, "tree: filtered path from launchd down", "\(rows.map { $0[0] })")
        model.query = ""

        // --- pause
        let t0 = model.live.cpu
        model.paused = true; await wait(0.5); let a = model.live.cpu; await wait(5)
        check(model.live.cpu == a, "pause: updates stop"); model.paused = false
        check(await until(5) { self.model.live.cpu != a }, "pause: updates resume"); _ = t0

        // --- stopping
        answer = false; alerts = []
        model.stop([proc(web.processIdentifier)!], what: "web", force: false); await wait(1)
        check(web.isRunning && alerts.count == 1, "stop: Cancel leaves it running")
        answer = true; alerts = []
        model.section = .ports
        _ = await until { self.portRows.contains { $0.port == 8192 } }
        model.section = .ports; model.inspect(proc(web.processIdentifier)!.key, port: 8192)
        model.stop([proc(web.processIdentifier)!], what: "web", force: false)
        check(await until(4) { !web.isRunning }, "stop: confirmed stop ends it")
        check(await until(8) { self.model.details.proc == nil } && model.peek != nil, "panel: says so when its server stops")
        let again = spawn(py, ["-m", "http.server", "8192", "--bind", "127.0.0.1"], cwd: proj)
        check(await until(15) { self.model.details.proc?.pid == again.processIdentifier }, "panel: follows its server to the new process")
        again.terminate(); model.closePeek(); await wait(1)
        check(await until(10) { !self.portRows.contains { $0.port == 8192 } }, "stop: its card disappears")
        await wait(5.5); check(alerts.count == 1, "stop: no force prompt after a clean exit", "\(alerts)")

        let stubborn = spawn(py, ["-c", "import signal,time\nsignal.signal(signal.SIGTERM,signal.SIG_IGN)\ntime.sleep(90)"], cwd: proj)
        check(await until(6) { self.proc(stubborn.processIdentifier) != nil }, "stubborn: seen"); await wait(0.5)
        alerts = []; model.stop([proc(stubborn.processIdentifier)!], what: "stubborn", force: false); await wait(2)
        check(stubborn.isRunning, "stubborn: survives a normal stop")
        check(await until(8) { !stubborn.isRunning }, "stubborn: force stop offered, then ends it")
        check(alerts.count == 2 && alerts.last?.hasPrefix("Force stop") == true, "stubborn: asked separately before forcing", "\(alerts)")

        let parent = spawn("/bin/sh", ["-c", "\(py) -m http.server 8193 --bind 127.0.0.1 & wait"], cwd: proj)
        check(await until(8) { self.model.live.snapshot?.procs.contains { $0.ppid == parent.processIdentifier } == true }, "tree stop: child seen")
        let child = model.live.snapshot!.procs.first { $0.ppid == parent.processIdentifier }!
        model.stopTree(proc(parent.processIdentifier)!)
        check(await until(6) { !parent.isRunning && !Stop.alive(child.key) }, "tree stop: parent and child both end")

        let shell = spawn("/bin/zsh", ["-fc", "zmodload zsh/zselect; zselect -t 6000"], cwd: proj), srv = spawn(py, ["-m", "http.server", "8194", "--bind", "127.0.0.1"], cwd: proj)
        check(await until(8) { self.proc(shell.processIdentifier)?.projectRoot?.hasSuffix("e2e-proj") == true && self.proc(srv.processIdentifier)?.projectRoot != nil }, "project stop: both seen")
        let root = proc(srv.processIdentifier)?.projectRoot ?? "none" // no project is found when the checkout is in a temporary folder
        check(root.hasSuffix("e2e-proj"), "project stop: correct project", root)
        if root.hasSuffix("e2e-proj") {
            let before = Set(model.live.snapshot!.procs.filter { $0.projectRoot != nil && $0.projectRoot != root && $0.name == "zsh" }.map(\.key))
            model.stopProject(ProjectUsage(root: root, procs: model.procs(in: root)))
            check(await until(6) { !srv.isRunning }, "project stop: server ends")
            check(shell.isRunning, "project stop: shell is left alone")
            check(before.allSatisfy { Stop.alive($0) }, "project stop: other projects untouched")
        }
        shell.terminate()
        alerts = []; model.stop([proc(getpid())!], what: "self", force: true)
        check(alerts == ["Nothing to stop"], "stop: refuses to stop itself", "\(alerts)")
        if let l = proc(1) { alerts = []; model.stop([l], what: "launchd", force: true); check(alerts == ["Nothing to stop"], "stop: refuses launchd") }

        for name in ["com.docker.backend", "OrbStack Helper", "limactl"] {
            alerts = []
            model.stop([Proc(key: .init(pid: 999_999, start: 1), ppid: 1, uid: getuid(), name: name, label: name)], what: name, force: true)
            check(alerts == ["Docker was left running"], "stop: refuses \(name)", "\(alerts)")
        }

        // --- palette
        check(Palette.items(model, "docker").contains { $0.title == "Docker" }, "palette: finds screens")
        check(Palette.items(model, UUID().uuidString).isEmpty, "palette: no false matches")
        Palette.items(model, "history").first?.run(); await wait(0.5)
        check(model.section == .history, "palette: runs an action")
        model.palette = true; await wait(0.6); _ = await shot("palette"); model.palette = false
        // --- a project from ⌘K: typed, started with Return, ready only once it answers, then its actions with Tab
        do {
            let r = base + "/e2e-launch"; try? FileManager.default.createDirectory(atPath: r, withIntermediateDirectories: true)
            let st = Stack(root: r, parts: [StackPart(name: "web", command: "sleep 2; exec \(py) -u -m http.server 8197 --bind 127.0.0.1", port: 8197)])
            model.stacks.save(st); await wait(0.5)
            let hit = Palette.items(model, "e2e-l").first
            check(hit?.root == r && hit?.verb == "Start and open", "palette: a stopped project comes first, to start", "\(hit?.title ?? "") \(hit?.verb ?? "")")
            LaunchStore.shared.start(st, model: model)
            await wait(1); check(LaunchStore.shared.stage(r) == .starting, "launch: not ready before it answers", "\(String(describing: LaunchStore.shared.stage(r)))")
            check(await until(20) { if case .ready? = LaunchStore.shared.stage(r) { true } else { false } }, "launch: ready once it answers", "\(String(describing: LaunchStore.shared.stage(r)))")
            check(await until(10) { Palette.items(self.model, "e2e-l").first?.verb == "Open" }, "palette: a running project opens")
            check(Palette.items(model, "", scope: r).contains { $0.title == "Restart" }, "palette: a project's actions", "\(Palette.items(model, "", scope: r).map(\.title))")
            // A port that something else holds is a failure, not "ready".
            let other = Stack(root: proj, parts: [StackPart(name: "web", command: "true", port: 8197)])
            LaunchStore.shared.start(other, model: model)
            check(await until(10) { if case .failed? = LaunchStore.shared.stage(proj) { true } else { false } }, "launch: a taken port is said, not taken for ready", "\(String(describing: LaunchStore.shared.stage(proj)))")
            model.stacks.stop(st, model: model); await wait(1.5); model.stacks.remove(st)
            LaunchStore.shared.launches.forEach(LaunchStore.shared.dismiss)
            // The keys, as typed.
            model.palette = true; await wait(0.8)
            func key(_ chars: String, _ code: UInt16) { for t in [NSEvent.EventType.keyDown, .keyUp] {
                if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }), let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) { NSApp.sendEvent(e) } } }
            for (c, k) in [("h", 4), ("i", 34), ("s", 1), ("t", 17), ("o", 31)] { key(c, UInt16(k)); await wait(0.05) }
            await wait(0.3); key("\r", 36); await wait(0.6)
            check(model.section == .history && !model.palette, "palette: typing and Return go to the first match", "\(model.section)")
            model.palette = false
        }

        // --- history
        let now = Date()
        for m in 0..<120 { model.history?.add([root: (Double(20 + m % 30), Double(300 + m) * 1_048_576), History.system: (30 + 10 * sin(Double(m) / 9), 12e9 + Double(m) * 1e7)], at: now.addingTimeInterval(Double(m - 120) * 60)) }
        model.history?.flush()
        check((model.history?.points(History.system, since: now.addingTimeInterval(-86400)).count ?? 0) > 15, "history: stored and read back")

        // --- merged screens: the old names open the screen they are part of now
        for (old, new) in [(Section.docker, Section.ports), (.services, .ports), (.sites, .ports), (.stacks, .projects), (.brew, .databases)] {
            model.section = old
            check(model.section == new && !old.shown, "screens: \(old.rawValue) opens \(new.rawValue)")
        }
        check(Section.saved("Ports") == .ports && Section.saved("Docker") == .ports && Section.saved("Databases") == .databases && Section.saved("Homebrew") == .databases, "screens: a saved old screen name opens its new screen")

        // --- docker (containers are listed on Servers)
        model.section = .ports
        check(await until(15) { self.model.docker.available != nil }, "docker: state known")
        if ProcessInfo.processInfo.environment["DEVTOP_DOCKER"] != nil {
            check(await until { self.model.docker.containers.count == 3 }, "docker: lists containers")
            check(await until(12) { self.model.docker.containers.first { $0.name == "shop-web" }?.cpu != nil }, "docker: CPU after two samples")
            let w = model.docker.containers.first { $0.name == "shop-web" }!
            check(await model.docker.logs(w).contains("hello from the container"), "docker: logs")
            model.docker.perform(.stop, w)
            check(await until { self.model.docker.containers.first { $0.name == "shop-web" }?.running == false }, "docker: stop")
            model.docker.perform(.start, w)
            check(await until { self.model.docker.containers.first { $0.name == "shop-web" }?.running == true }, "docker: start")
            let dockerPort = Server(proc: Proc(key: .init(pid: 999_998, start: 1), ppid: 1, uid: getuid(), name: "com.docker.backend", label: "Docker"), port: 8080, addresses: ["*"])
            check(model.docker.container(dockerPort)?.name == "shop-web", "docker: port maps to its container")
            // Domains: a Caddy label on the container lands on the port its container port is published on.
            model.domains.refresh([], containers: model.docker.containers, force: true)
            check(await until { self.model.domains.on(8080).map(\.name) == ["shop.e2e.local"] }, "domains: Caddy label maps to the published port", "\(model.domains.all.map(\.id))")
            check(model.domains.on(8080).first?.container == "shop-web" && model.domains.on(8080).first?.url == "http://shop.e2e.local:8080", "domains: route names its container and URL (no proxy running, so with the port)")
            // Both ways, whatever this Mac is running: through Devtop's own proxy, and without it.
            let ready = model.domains.devtopReady
            func plan() -> DomainStore.Plan { model.domains.plan("x.local", server: dockerPort, container: w, containers: model.docker.containers) }
            model.domains.devtopReady = { true }
            if case .devtop = plan() { check(true, "domains: Devtop's proxy is used when it runs") } else { check(false, "domains: Devtop's proxy is used when it runs", "\(plan())") }
            model.domains.devtopReady = { false }
            switch plan() {
            case .hosts where !model.domains.caddyAPI, .caddy where model.domains.caddyAPI: check(true, "domains: without it, Caddy if it runs, else a hosts-only plan")
            default: check(false, "domains: without it, Caddy if it runs, else a hosts-only plan", "\(plan())")
            }
            model.domains.devtopReady = ready
            model.domainTarget = dockerPort; await wait(1)
            check(model.domainTarget?.port == 8080, "domains: sheet opens for a port")
            model.domainTarget = nil; await wait(0.5)
            alerts = []; model.stopServer(dockerPort)
            check(await until { self.model.docker.containers.first { $0.name == "shop-web" }?.running == false } && alerts == ["Stop shop-web?"], "docker: stopping a port stops only that container", "\(alerts)")
            model.docker.perform(.start, w); _ = await until { self.model.docker.containers.first { $0.name == "shop-web" }?.running == true }
            model.docker.perform(.stop, model.docker.containers.first { $0.name == "shop-db" }!)
            check(await until { self.model.docker.error?.contains("database is busy") == true }, "docker: engine errors are shown")
        }

        // --- agents, storage
        model.section = .agents; await wait(3)
        check(model.digests.digest.agents.allSatisfy { !$0.tool.isEmpty }, "agents: screen loads")
        model.section = .storage; model.storage.scan(nil); await wait(0.3)
        model.storage.cancel(); check(!model.storage.scanning, "storage: cancel works")
        model.storage.scan(nil); let t = Date()
        check(await until(180) { !self.model.storage.scanning }, "storage: scan completes", "")
        print("INFO  storage scan took \(Int(-t.timeIntervalSinceNow)) s and found \(model.storage.items.count) caches")

        // --- widgets: the same facts as the menu bar panel
        if let now = model.live.snapshot {
            let w = WidgetFeed.make(now, digest: model.digests.digest, model: model, now: Date())
            check(w.savedCount == model.stacks.stacks.count && w.savedUp == MenuFacts.projects(model).filter { $0.up > 0 }.count, "widgets: projects agree with the app", "\(w.savedUp ?? -1) of \(w.savedCount ?? -1)")
            check((w.saved ?? []).allSatisfy { p in model.stacks.stacks.contains { $0.root == p.root } }, "widgets: every row can be started and stopped")
            check(model.git.info.isEmpty == (w.unsaved == nil), "widgets: uncommitted work says nothing until it was read")
        }
        // --- Dock icon: off makes Devtop a menu bar app, but never while the menu bar icon is off too
        do {
            let d = UserDefaults.standard
            d.set(false, forKey: DockIcon.key); await wait(0.5)
            check(NSApp.activationPolicy() == .accessory, "dock: hidden when asked, with the menu bar icon on")
            d.set(false, forKey: "menuBar"); await wait(0.5)
            check(NSApp.activationPolicy() == .regular, "dock: comes back when the menu bar icon is off too")
            d.removeObject(forKey: "menuBar"); d.removeObject(forKey: DockIcon.key); await wait(0.5)
            check(NSApp.activationPolicy() == .regular, "dock: icon is back")
        }
        // --- menu bar (skipped when macOS has hidden the item, e.g. a full menu bar beside the notch)
        if !status.debugShown { print("SKIP  menu bar: macOS is hiding this copy's item (menu bar full) · \(status.debugFrame)") }
        else {
            status.toggle(); await wait(2)
            check(NSApp.windows.contains { $0.className.contains("Popover") && $0.isVisible }, "menu bar: panel opens", status.debugFrame)
            if let w = NSApp.windows.first(where: { $0.className.contains("Popover") && $0.isVisible }) { check(w.frame.height < 680, "menu bar: panel is a glance, not a second window", "\(Int(w.frame.height)) points tall") }
            status.toggle(); await wait(0.6)
            check(!NSApp.windows.contains { $0.className.contains("Popover") && $0.isVisible }, "menu bar: panel closes")
        }

        // --- developer tools
        await devTools(base: base, proj: proj, py: py)

        // --- every screen at several widths, dark and light
        var covered = 0
        let srv2 = spawn(py, ["-m", "http.server", "8195", "--bind", "0.0.0.0"], cwd: proj)
        await wait(5)
        for look in ["dark", "light"] {
            NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua)
            for (w, h) in look == "dark" ? [(900, 640), (1440, 860), (1920, 1040), (2560, 1300)] : [(1440, 860)] {
                window?.setFrame(NSRect(x: 0, y: 0, width: w, height: h), display: true)
                for s in Section.allCases {
                    model.query = ""; model.section = s; let asked = Date(); await wait(1.6)
                    // On a busy Mac the screen before can still be up: comparing then mixes the two.
                    let only = await until(15) { Frames.screens == [self.model.section] }
                    check(only, "screen \(s.rawValue) \(look) \(w): takes the place of the one before", "\(Frames.screens.map(\.rawValue))")
                    if -asked.timeIntervalSinceNow > 2 { print(String(format: "INFO  screen \(s.rawValue) \(look) \(w): on its own after %.1f s", -asked.timeIntervalSinceNow)) }
                    let file = "\(look)-\(w)-\(s.rawValue.replacingOccurrences(of: " ", with: ""))"
                    var n = await shot(file)
                    if n <= 12 { await wait(1.5); n = await shot(file) } // glass may still be appearing
                    // Rows can arrive late (Services reads sizes and packages after it opens) and be going in at this very
                    // moment: that ends by itself. A page that stopped partway is still unfinished two seconds later.
                    var late = 0.0
                    while !Frames.idle, late < 2 { await wait(0.1); late += 0.1 }
                    if late > 0 { print(String(format: "INFO  screen \(s.rawValue) \(look) \(w): built %.1f s later", late)) }
                    check(Frames.idle, "screen \(s.rawValue) \(look) \(w): everything on it is built", "window \(window?.occlusionState.contains(.visible) == true ? "in view" : "covered"), \(Frames.state)")
                    if window?.occlusionState.contains(.visible) != true { covered += 1 }
                    check(n > 12, "screen \(s.rawValue) \(look) \(w)", "\(n) colours")
                    let uneven = RowCheck.uneven()
                    check(uneven.isEmpty, "screen \(s.rawValue) \(look) \(w): buttons, fields and tags side by side match", uneven.prefix(3).joined(separator: "; "))
                    check((window?.frame.width ?? 0) >= CGFloat(min(w, 1400)), "  width kept", "\(window?.frame.width ?? 0)")
                }
            }
        }
        print("INFO  screens: the window was covered for \(covered) of them")
        srv2.terminate()

        // --- soak
// Five passes over every screen, the early ones against the late ones: two readings alone differ by more than
        // this from how the system happens to hand memory back.
        var passes: [Double] = []
        for _ in 0..<5 {
            for i in 0..<90 { model.section = Section.allCases[i % Section.allCases.count]; model.query = i % 3 == 0 ? "node" : ""; await wait(0.25) }
            model.query = ""; await wait(3); passes.append(Self.footprint())
            print(String(format: "INFO  soak pass %d: %.0f MB", passes.count, passes.last!)); fflush(stdout)
        }
        print("INFO  memory " + passes.map { String(format: "%.0f", $0) }.joined(separator: " → ") + " MB over \(passes.count * 90) screen changes")
        let grew = min(passes[3], passes[4]) - min(passes[0], passes[1])
        check(grew < 15, "soak: memory stays level over 450 screen changes", String(format: "%.1f MB", grew))

        for c in children where c.isRunning { kill(c.processIdentifier, SIGKILL) }
        for pid in orphans { kill(pid, SIGKILL) }
        print("RESULT  \(passed) passed, \(failed) failed"); fflush(stdout)
        NSApp.terminate(nil)
    }
}
#endif
