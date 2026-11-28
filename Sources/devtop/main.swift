import Engine
import Foundation

let usage = """
devtop                        busiest processes
devtop ports [--json]         listening TCP ports
devtop who <port>             what is listening on a port
devtop stop <port> [--yes]    stop whatever is listening on a port (SIGTERM; asks first)
devtop free [from]            next free port, skipping ports in the registry
devtop projects [--json]      usage by project
devtop agents [--json]        running coding agents
devtop docker [--json]        containers
devtop check                  port registry conflicts (exit code 1 if any)
devtop net | bench            diagnostics
"""
let args = Array(CommandLine.arguments.dropFirst()), json = args.contains("--json")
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
    let path = ProcessInfo.processInfo.environment["DEVTOP_PORTS"] ?? UserDefaults(suiteName: "io.github.islandboymv.devtop")?.string(forKey: "portsRegistry") ?? Paths.defaultRegistry ?? ""
    return (try? String(contentsOfFile: path, encoding: .utf8)).map { PortRegistry(markdown: $0) }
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
case "help", "--help", "-h": print(usage)
default: fail(usage, 2)
}
