import Engine
import Foundation

let usage = """
devtop                        busiest processes
devtop ports [--json]         listening TCP ports
devtop who <port>             what is listening on a port
devtop status                 your projects: what is running, ports and links
devtop start [project] [part] start a project's stack (default: the project you're in)
devtop stop [project] [part]  stop it again
devtop open [project]         open it in the browser (its local domain when it has one)
devtop logs [project] [-f]    its output, every part together; -f keeps following
devtop test [project] [--failed]  run its tests; --failed re-runs only the last failures
devtop stop <port> [--yes]    stop whatever is listening on a port (SIGTERM; asks first)
devtop free [from]            next free port, skipping ports in the registry
devtop projects [--json]      usage by project
devtop agents [--json]        running coding agents
devtop docker [--json]        containers
devtop registry [import <PORTS.md>]  every port given out; import keeps a PORTS.md's ports in Devtop from now on
devtop check                  port registry conflicts (exit code 1 if any)
devtop domains …              local domains with HTTPS (devtop domains help)
devtop env fill|share|import  fill .env values from 1Password or a team secrets file (devtop env help)
devtop net | bench            diagnostics
devtop skill [install|remove] the skill that tells coding agents to work through Devtop (show, or put it in ~/.claude/skills and ~/.codex/skills)
devtop mcp                    serve Devtop's tools to coding agents and assistant apps (MCP over stdio)
"""
let args = Array(CommandLine.arguments.dropFirst()), json = args.contains("--json")
// DEVTOP_SUPPORT points the project commands at another Devtop folder (tests).
if let d = ProcessInfo.processInfo.environment["DEVTOP_SUPPORT"] {
    StackFile.path = d + "/stacks.json"; StackRunner.logs = d + "/logs"
    TestFile.path = d + "/test-commands.json"; TestFile.resultsPath = d + "/test-results.json"
}
let s = Sampler()
func twice() -> Snapshot { _ = s.sample(); usleep(700_000); return s.sample() }
func out(_ rows: [[String: Any]]) {
    let d = try! JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
    print(String(decoding: d, as: UTF8.self))
}
func fail(_ m: String, _ code: Int32 = 1) -> Never { FileHandle.standardError.write(Data((m + "\n").utf8)); exit(code) }
func port() -> UInt16 { guard args.count > 1, let p = UInt16(args[1]), p > 0 else { fail("Give a port number, for example: devtop \(args[0]) 3000", 2) }; return p }
func mb(_ b: UInt64) -> String { "\(b / 1_048_576) MB" }
func registry() -> PortRegistry? {
    PortRegistry.current()
}
switch args.first {
case "ports":
    let r = registry()
    let rows = s.sample().procs.flatMap { p in p.listeners.map { (p, $0) } }.sorted { $0.1.port < $1.1.port }
    if json { out(rows.map { p, l in ["port": Int(l.port), "address": l.address, "pid": Int(p.pid), "name": p.label, "project": p.project ?? "", "registered": r?.owner(l.port) ?? ""] }) }
    else { for (p, l) in rows { print("\(l.port)\t\(l.address)\t\(p.pid)\t\(p.label)\t\(p.project ?? "-")") } }
case "who":
    let n = port(), f = s.sample().procs.filter { $0.listeners.contains { $0.port == n } }
    if f.isEmpty { fail("Nothing of yours is listening on \(n).") }
    for p in f { print("\(p.label) (PID \(p.pid))\n  project  \(p.project ?? "-")\n  folder   \(p.cwd)\n  command  \(p.command)") }
case "status": projectStatus()
case "start", "up": projectCommand("start")
case "stop" where args.count < 2 || UInt16(args[1]) == nil: projectCommand("stop")
case "down": projectCommand("stop")
case "open": openProject()
case "logs": projectLogs()
case "test", "tests": testCommand()
case "stop":
    let n = port(), f = s.sample().procs.filter { $0.listeners.contains { $0.port == n } }
    if f.isEmpty { fail("Nothing of yours is listening on \(n).") }
    if f.contains(where: DevServer.isContainerHost) { fail("Port \(n) belongs to Docker. Stop its container instead, so the others keep running.") }
    for p in f { print("\(p.label) (PID \(p.pid)) \(p.project ?? "")") }
    if !args.contains("--yes") { print("Stop? [y/N] ", terminator: ""); guard readLine()?.lowercased() == "y" else { exit(1) } }
    for p in f { let r = Stop.signal(p.key, force: false); if r != .sent && r != .gone { fail("Could not stop PID \(p.pid).") } }
    for _ in 0..<50 { if !f.contains(where: { Stop.alive($0.key) }) { print("Stopped."); exit(0) }; usleep(100_000) }
    fail("Still running after 5 seconds.")
case "free":
    let used = Set(s.sample().procs.flatMap { $0.listeners.map(\.port) }), r = registry(), from = args.count > 1 ? UInt16(args[1]) ?? 4000 : 4000
    guard let p = (from...UInt16.max).first(where: { !used.contains($0) && r?.owner($0) == nil }) else { fail("No free port.") }
    print(p)
case "projects":
    let g = Dictionary(grouping: twice().procs.filter { $0.projectRoot != nil }, by: { $0.projectRoot! })
    let rows = g.map { (root: $0.key, n: $0.value.count, cpu: $0.value.reduce(0) { $0 + ($1.cpu ?? 0) }, mem: $0.value.reduce(UInt64(0)) { $0 + ($1.memory ?? 0) }) }.sorted { $0.mem > $1.mem }
    if json { out(rows.map { ["root": $0.root, "processes": $0.n, "cpu": ($0.cpu * 10).rounded() / 10, "memory": Int($0.mem)] }) }
    else { for r in rows { print("\((r.root as NSString).lastPathComponent)\t\(r.n) processes\t\(String(format: "%.1f", r.cpu))%\t\(mb(r.mem))") } }
case "agents":
    let a = AgentSession.all(twice().procs)
    if json { out(a.map { ["tool": $0.tool, "pid": Int($0.proc.pid), "project": $0.proc.project ?? "", "cpu": ($0.cpu * 10).rounded() / 10, "memory": Int($0.memory), "children": $0.children.count, "working": $0.working] }) }
    else { for x in a { print("\(x.tool)\t\(x.proc.pid)\t\(x.proc.project ?? "-")\t\(String(format: "%.1f", x.cpu))%\t\(mb(x.memory))\t\(x.working ? "working" : "idle")") } }
case "docker":
    do {
        let d = DockerClient(paths: ProcessInfo.processInfo.environment["DEVTOP_DOCKER"].map { [$0] })
        _ = try d.containers(); usleep(700_000)
        let c = try d.containers()
        if json { out(c.map { ["name": $0.name, "image": $0.image, "state": $0.state, "ports": $0.ports.map(Int.init), "cpu": $0.cpu ?? 0, "memory": Int($0.memory ?? 0)] }) }
        else { for x in c { print("\(x.name)\t\(x.state)\t\(x.image)\t\(x.ports.map(String.init).joined(separator: ","))\t\(x.memory.map(mb) ?? "-")") } }
    } catch { fail("Docker is not running.") }
case "registry":
    if args.count > 2, args[1] == "import" {
        let file = (args[2] as NSString).expandingTildeInPath
        guard let t = try? String(contentsOfFile: file, encoding: .utf8) else { fail("Can't read \(args[2]).") }
        let book = PortBook(importing: PortRegistry(markdown: t), stacks: StackFile.load())
        guard !book.reserved.isEmpty || !book.ranges.isEmpty else { fail("No port tables in \(args[2]).") }
        let (now, conflicts) = PortBookFile.merge(book)
        for conflict in conflicts { print(conflict.message) }
        if ProcessInfo.processInfo.environment["DEVTOP_SUPPORT"] == nil { UserDefaults(suiteName: "io.github.islandboymv.devtop")?.set(PortBookFile.own, forKey: "portsRegistry") }
        print("Devtop keeps the port list now: \(now.reserved.count) reserved ports, \(now.reserved.filter(\.isLocked).count) of them locked, and \(now.ranges.count) ranges. \(args[2]) isn't read any more.")
    } else {
        let r = PortRegistry.current()
        if json { out(r.all.sorted { $0.port < $1.port }.map { ["port": Int($0.port), "owner": $0.owner, "projects": $0.projects, "service": $0.service, "locked": r.locked.contains($0.port)] }) }
        else { for e in r.all.sorted(by: { $0.port < $1.port }) { print("\(e.port)\t\(e.owner)\t\(e.service)\(r.locked.contains(e.port) ? "\tlocked" : "")") } }
    }
case "check":
    guard let r = registry() else { fail("No port registry found.", 2) }
    let i = Insights.find(s.sample().procs, registry: r).filter { $0.kind == .conflict }
    for x in i { print(x.text) }
    if i.isEmpty { print("No conflicts.") } else { exit(1) }
case "net":
    _ = s.systemOnly(); sleep(10)
    let n = s.systemOnly(); print(n.received, n.sent)
case "bench":
    var t: [Double] = []
    let first = s.sample()
    for _ in 0..<30 { usleep(200_000); t.append(s.sample().sampleMillis) }
    t.sort()
    print(String(format: "%d processes (%d restricted); cold %.1f ms; median %.1f ms; worst (with port scan) %.1f ms", first.procs.count, first.restricted, first.sampleMillis, t[t.count / 2], t.last!))
case nil:
    let x = twice()
    print(String(format: "CPU %.1f%%  memory %.1f/%.0f GB", x.system.cpu, Double(x.system.memoryUsed) / 1_073_741_824, Double(x.system.memoryTotal) / 1_073_741_824))
    for p in x.procs.sorted(by: { ($0.cpu ?? -1) > ($1.cpu ?? -1) }).prefix(20) { print("\(p.pid)\t\(String(format: "%.1f", p.cpu ?? 0))%\t\(mb(p.memory ?? 0))\t\(p.label)\t\(p.project ?? "-")") }
case "domains", "domain": domainsCommand(Array(args.dropFirst()))
case "env": envCommand(Array(args.dropFirst()))
case "mcp":
    // Devtop.app/Contents/Helpers/devtop: the version is in Contents/Info.plist.
    let plist = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
    let version = (NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String) ?? "dev"
    // For trying the server against made-up projects: their own data and log folders.
    if let d = ProcessInfo.processInfo.environment["DEVTOP_DATA_DIR"] { Paths.support = d; StackFile.path = d + "/stacks.json" }
    if let d = ProcessInfo.processInfo.environment["DEVTOP_LOG_DIR"] { Paths.logs = d; StackRunner.logs = d }
    // Started by an older devtop mcp that replaced itself with this one after an update: carry on its connection.
    let handoff = MCPHandoff.take()
    let env: DevtopTools.Env = {
        var e = DevtopTools.Env()
        if let r = handoff?.extras["problems"].flatMap(ProblemWatch.Resume.init(text:)) { e.problems = ProblemWatch(resume: r) }
        return e
    }()
    // A skill Devtop installed is brought up to date when Devtop has been.
    DispatchQueue.global(qos: .utility).async { DevtopSkill.refresh() }
    // Watching starts now, not at the first wait_for_problem, so a crash during start_project is seen.
    DispatchQueue.global(qos: .utility).async { env.problems.start() }
    let routes = FileManager.default.contents(atPath: LocalDomainsConfig.routesFile).flatMap { try? JSONDecoder.devtop.decode([DomainRoute].self, from: $0) } ?? []
    let instructions = DevtopTools.instructions(cwd: FileManager.default.currentDirectoryPath, stacks: StackFile.load(), routes: routes)
    var server = MCPServer(version: version, instructions: instructions, tools: DevtopTools.all(env), resources: DevtopTools.resources(env))
    let stale = MCPStaleCheck(executable: CommandLine.arguments[0].hasPrefix("/") ? CommandLine.arguments[0] : Bundle.main.executablePath ?? CommandLine.arguments[0])
    server.footer = { stale.note() }
    // When Devtop is updated, the next message runs the new program in this process, on the same connection.
    var reload = MCPReload(check: stale, arguments: CommandLine.arguments)
    let problems = env.problems
    reload.extras = { ["problems": problems.resume.text] }
    reload.probe = { MCPReload.runs($0, ["help"]) }
    server.reload = reload
    if let handoff { server.resume(handoff) }
    server.run()
case "skill":
    // For agents Devtop doesn't connect itself: print the skill, or put it in a skills folder.
    switch args.dropFirst().first {
    case "install":
        for app in args.count > 2 ? Array(args[2...]) : ["claude-code", "codex"] {
            let r = DevtopSkill.install(app)
            print("\(app): " + (r == .keptOwn ? "kept the devtop skill you wrote at \(DevtopSkill.path(app, home: NSHomeDirectory()) ?? "")" : r == .absent ? "not an app with skills (claude-code, codex)" : "\(r) at \(DevtopSkill.path(app, home: NSHomeDirectory()) ?? "")"))
        }
    case "remove":
        for app in args.count > 2 ? Array(args[2...]) : ["claude-code", "codex"] { print("\(app): \(DevtopSkill.remove(app))") }
    case nil, "show", "print": print(DevtopSkill.text, terminator: "")
    default: fail("devtop skill [show | install [claude-code|codex] | remove [claude-code|codex]]", 2)
    }
case "help", "--help", "-h": print(usage)
default: fail(usage, 2)
}
