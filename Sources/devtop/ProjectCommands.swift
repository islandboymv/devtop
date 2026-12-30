import Engine
import Foundation

// Project commands. Starting and stopping go through the Devtop app (opened in the background if needed), so it owns
// the processes: crash alerts, health checks and logs work the same as for anything started from the window.

/// The saved project named on the command line, else the one the current folder is in.
func chosenStack(_ name: String?) -> Stack {
    let stacks = StackFile.load()
    if stacks.isEmpty { fail("No projects are saved yet. Add one on Devtop's Projects screen.") }
    if let name {
        if let s = stacks.first(where: { $0.name.lowercased() == name.lowercased() }) { return s }
        let close = stacks.filter { $0.name.lowercased().contains(name.lowercased()) }
        if close.count == 1 { return close[0] }
        fail("No project called \(name). Saved: \(stacks.map(\.name).sorted().joined(separator: ", "))")
    }
    let cwd = FileManager.default.currentDirectoryPath
    if let s = stacks.filter({ cwd == $0.root || cwd.hasPrefix($0.root + "/") }).max(by: { $0.root.count < $1.root.count }) { return s }
    fail("This folder isn't a saved project. Name one: devtop \(args[0]) <project>\nSaved: \(stacks.map(\.name).sorted().joined(separator: ", "))")
}
/// Words after the command that aren't flags.
var words: [String] { args.dropFirst().filter { !$0.hasPrefix("-") } }

func projectCommand(_ verb: String) {
    let stack = chosenStack(words.first)
    let part = words.count > 1 ? words[1] : nil
    if let part, !stack.parts.contains(where: { $0.name == part }) { fail("\(stack.name) has no part called \(part). Parts: \(stack.parts.map(\.name).joined(separator: ", "))") }
    var c = URLComponents(); c.scheme = "devtop"; c.host = verb
    c.queryItems = [URLQueryItem(name: "root", value: stack.root)] + (part.map { [URLQueryItem(name: "part", value: $0)] } ?? [])
    guard let url = LinkKey.signed(c) else { fail("Couldn't build the request.") }
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-g", url.absoluteString]
    do { try p.run(); p.waitUntilExit() } catch { fail("Couldn't reach Devtop: \(error.localizedDescription)") }
    guard p.terminationStatus == 0 else { fail("Couldn't reach Devtop. Is it installed in Applications?") }
    // Wait for the ports to open (or close), so the next command in a script can rely on it.
    let ports = stack.parts.filter { part == nil || $0.name == part }.compactMap(\.port)
    let want = verb == "start"
    print("\(want ? "Starting" : "Stopping") \(stack.name)\(part.map { " · \($0)" } ?? "")…")
    guard !ports.isEmpty else { return }
    for _ in 0..<60 {
        let open = Set(Sampler().sample().procs.flatMap { $0.listeners.map(\.port) })
        if ports.allSatisfy({ open.contains($0) == want }) {
            print(want ? "Running on " + ports.map { ":\($0)" }.joined(separator: " ") : "Stopped."); return
        }
        usleep(500_000)
    }
    guard want else { print("Still running after 30 seconds."); return }
    // Say which parts didn't open their port and why, as far as their output tells.
    let open = Set(Sampler().sample().procs.flatMap { $0.listeners.map(\.port) })
    let late = stack.parts.filter { (part == nil || $0.name == part) && $0.port.map { !open.contains($0) } ?? false }
    print("Not running after 30 seconds: " + late.map { "\($0.name) :\($0.port ?? 0)" }.joined(separator: ", "))
    for p in late {
        let tail = StackRunner.tail(StackRunner.logPath(stack.root, p.name), lines: 6)
        if let f = StartDiagnosis.diagnose(tail, root: stack.root) { print("  \(p.name): " + LogText.clean("\(f.title). \(f.detail)")) }
        else if let last = tail.last { print("  \(p.name): \(LogText.clean(last))") }
    }
    print("See: devtop logs \(stack.name)")
}

func projectStatus() {
    let open = Set(s.sample().procs.flatMap { $0.listeners.map(\.port) })
    let stacks = StackFile.load().sorted { $0.name.lowercased() < $1.name.lowercased() }
    if stacks.isEmpty { print("No projects are saved yet."); return }
    if json {
        out(stacks.map { st in ["project": st.name, "root": st.root, "parts": st.parts.map { p in
            ["name": p.name, "port": p.port.map { Int($0) } ?? 0, "running": p.port.map(open.contains) ?? false] as [String: Any] }] })
        return
    }
    let width = stacks.map(\.name.count).max() ?? 8
    for st in stacks {
        let parts = st.parts.map { p -> String in
            guard let port = p.port else { return "\(p.name)" }
            return "\(p.name) :\(port) \(open.contains(port) ? "●" : "○")"
        }
        let up = st.parts.filter { $0.port.map(open.contains) ?? false }.count
        print(st.name.padding(toLength: width + 2, withPad: " ", startingAt: 0) + (up > 0 ? "running  " : "stopped  ") + parts.joined(separator: "   "))
    }
}

func openProject() {
    let stack = chosenStack(words.first)
    guard let port = stack.parts.first(where: { $0.port != nil })?.port else { fail("\(stack.name) has no part with a port to open.") }
    // Its Devtop domain over HTTPS when one is set up for this port, else localhost.
    let routes = FileManager.default.contents(atPath: LocalDomainsConfig.routesFile).flatMap { try? JSONDecoder.devtop.decode([DomainRoute].self, from: $0) } ?? []
    let route = routes.first { $0.enabled && $0.localPort == port }
    let url = route.map { "\($0.secure ? "https" : "http")://\($0.sampleHost)" } ?? "http://localhost:\(port)"
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = [url]
    try? p.run(); p.waitUntilExit()
    print(url)
}

func projectLogs() {
    let stack = chosenStack(words.first)
    let files = stack.parts.map { (name: $0.name, path: StackRunner.logPath(stack.root, $0.name)) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    if files.isEmpty { fail("No output yet. Start it from Devtop or with: devtop start \(stack.name)") }
    let width = files.map(\.name.count).max() ?? 4
    let tails = files.map { (name: $0.name, tail: LogTail(path: $0.path)) }
    let colour = isatty(1) != 0
    let palette = ["\u{1B}[34m", "\u{1B}[32m", "\u{1B}[33m", "\u{1B}[35m", "\u{1B}[36m"]
    repeat {
        for (i, t) in tails.enumerated() {
            let text = t.tail.read(initial: 8 * 1024).text
            for line in LogText.clean(text).split(separator: "\n", omittingEmptySubsequences: false) where !line.isEmpty {
                let tag = t.name.padding(toLength: width, withPad: " ", startingAt: 0)
                print(colour ? "\(palette[i % palette.count])\(tag)\u{1B}[0m │ \(line)" : "\(tag) │ \(line)")
            }
        }
        fflush(stdout)
        if args.contains("-f") { usleep(500_000) }
    } while args.contains("-f")
}
