import AppKit
import Engine
import SwiftUI

/// Under a crashed part: what went wrong in plain words and the button that fixes it, then starts it again.
struct CrashFix: View {
    let model: Model
    @ObservedObject var stacks: StackStore
    let stack: Stack
    let part: StackPart
    let crash: StackStore.Crash
    @State private var working = false
    @State private var problem: String?

    private var dir: String { stack.root + (part.folder.isEmpty ? "" : "/" + part.folder) }

    var body: some View {
        let k = stack.root + "|" + part.name
        VStack(alignment: .leading, spacing: 6) {
            if let f = Demo.on ? Self.demoFinding(part) : StartDiagnosis.diagnose(crash.tail, root: dir) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "lightbulb").foregroundStyle(Color(nsColor: Tone.warning.color))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.title).font(.callout.weight(.semibold))
                        Text(f.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if working { ProgressView().controlSize(.small) }
                    else if let t = f.fixTitle, let fix = f.fix { Button(t) { apply(fix) }.controlSize(.small).secondaryAction().help(help(fix)) }
                }
            }
            if let p = problem { Text(p).font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)).lineLimit(3) }
            HStack(spacing: 6) {
                Toggle("Restart automatically when it crashes", isOn: Binding(get: { stack.autoRestart == true }, set: { stacks.setAutoRestart(stack.root, $0) }))
                    .toggleStyle(.checkbox).font(.caption)
                    .help("Waits 2, 5, then 15 seconds between tries and stops after three in five minutes. Not used when the cause needs a fix first.")
                if let n = stacks.autoRestarts[k], n > 0 { Text("· restarted \(n)×").font(.caption).foregroundStyle(.secondary) }
                Spacer(minLength: 8)
                Button { askAgent() } label: { Label("Fix with Agent…", systemImage: "wrench.and.screwdriver") }
                    .controlSize(.small).secondaryAction()
                    .help("Your coding agent works out why \(part.name) stopped and fixes it. Devtop saves your work first, so you can undo it.")
            }
        }
    }

    private func askAgent() {
        let f = Demo.on ? Self.demoFinding(part) : StartDiagnosis.diagnose(crash.tail, root: dir)
        model.fixRequest = FixRequest(context: .init(project: stack.name, root: stack.root, part: part.name, folder: dir, command: part.command, port: part.port,
                                                     finding: f.map { "\($0.title). \($0.detail)" }, output: crash.tail, problem: nil))
    }

    private func help(_ f: StartDiagnosis.Fix) -> String {
        switch f {
        case .command(let c): "Runs “\(c)” in \((dir as NSString).lastPathComponent), then starts \(part.name)"
        case .anotherPort: "Moves it to a free port, then starts it"
        case .startService(let p): "Starts the database or cache on port \(p), then \(part.name)"
        case .createDatabase(let n): "Creates \(n) on the project's database server, then starts \(part.name)"
        }
    }

    static func demoFinding(_ p: StackPart) -> StartDiagnosis.Finding? {
        p.name == "worker" ? .init(title: "Redis on port 6380 isn't running", detail: "It needs it to start.", fix: .startService(6380)) : nil
    }

    private func apply(_ fix: StartDiagnosis.Fix) {
        if Demo.on { problem = "Demo mode: nothing is changed."; return }
        if fix == .anotherPort { stacks.useAnotherPort(stack, part, taken: model.takenPorts, registry: model.registry); return }
        working = true; problem = nil
        let dir = dir, root = stack.root, procs = model.live.snapshot?.procs ?? []
        Task {
            let err: String? = await Task.detached { () -> String? in
                switch fix {
                case .command(let c): return HealthCard.shell(Runtimes.shellPrefix(for: root) + c, in: dir).map { String($0.suffix(300)) }
                case .startService(let port):
                    let servers = DBControl.all(procs: procs).databases
                    guard let s = servers.first(where: { $0.port == port }) else { return "Nothing on this Mac is set up to run on port \(port). Add it in Services." }
                    return DBControl.start(s)
                case .createDatabase(let name):
                    let servers = DBControl.all(procs: procs).databases.filter(\.running)
                    guard let u = ProjectDB.read(root).first(where: { $0.database == name }), let s = servers.first(where: { DatabaseAnalysis.uses(u, $0) })
                    else { return "Its database server isn't running." }
                    return DBTools.create(s, name)
                case .anotherPort: return nil
                }
            }.value
            working = false
            if let err { problem = err; return }
            if case .startService = fix { try? await Task.sleep(for: .seconds(2)) }
            stacks.start(stack, parts: [part], procs: model.live.snapshot?.procs ?? [])
            model.tick(full: true)
        }
    }
}
