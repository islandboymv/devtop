import AppKit
import Engine
import SwiftUI

/// Bringing one of a server's ports to this Mac, saved as a part of a project so it starts and stops with it.
struct ForwardSheet: View {
    let host: SSHHost
    /// The port wanted, when it was picked from what the server runs.
    var want: UInt16? = nil
    var inProject: String? = nil
    let model: Model
    @ObservedObject var stacks: StackStore
    @Environment(\.dismiss) private var dismiss
    enum Kind: String, CaseIterable { case postgres = "PostgreSQL", mysql = "MySQL or MariaDB", redis = "Redis", other = "Another port" }
    @State private var kind = Kind.postgres
    @State private var remoteHost = "localhost"
    @State private var remotePort = "5432"
    @State private var localPort = ""
    @State private var project = ""
    @State private var startNow = true
    @State private var opening = false
    @State private var problem: String?

    var body: some View {
        let f = forward
        SheetFrame(title: "Forward a Port from \(host.alias)", symbol: "arrow.left.arrow.right",
                   subtitle: "Your tools reach it as a port on this Mac, through ssh.") {
            Form {
                LabeledContent("Service") {
                    MenuPicker(options: Kind.allCases, selection: Binding(get: { kind }, set: { kind = $0; preset() })) { $0.rawValue }.fixedSize()
                }
                TextField("On the server", text: $remoteHost, prompt: Text("localhost"))
                    .help("localhost is the server itself; a name or address reaches a database behind it, such as an RDS endpoint")
                TextField("Its port", text: $remotePort)
                TextField("Port on this Mac", text: $localPort)
                    .help("Free now, and not in your port registry or used by another project")
                LabeledContent("Starts with") {
                    MenuPicker(options: [""] + stacks.stacks.map(\.root), selection: $project) { $0.isEmpty ? "No project: open until you stop it" : ($0 as NSString).lastPathComponent }.fixedSize()
                }
                if !project.isEmpty { Toggle("Start it now", isOn: $startNow) }
                if let f {
                    LabeledContent("Then use") { Text(verbatim: "127.0.0.1:\(f.local)").font(.body.monospaced()).textSelection(.enabled) }
                }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden).frame(height: 360)
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Color(nsColor: Tone.critical.color)).fixedSize(horizontal: false, vertical: true) }
        } footer: {
            Button("Copy Command") { if let f { Format.copy(SSHConfig.tunnelCommand(host: host.alias, f)) } }.secondaryAction().disabled(f == nil)
                .help("To run it yourself in a terminal instead")
            Spacer()
            Button("Cancel") { dismiss() }.secondaryAction().keyboardShortcut(.cancelAction)
            Button(opening ? "Opening…" : project.isEmpty ? "Open Tunnel" : "Add to Project") { project.isEmpty ? open() : add() }.primaryAction().keyboardShortcut(.defaultAction).disabled(f == nil || opening)
        }
        .frame(width: 560)
        .settingsPage()
        .onAppear {
            kind = switch want { case 3306: .mysql; case 6379: .redis; case nil, 5432: .postgres; default: .other }
            if let want { remotePort = "\(want)" }
            preset(); project = inProject.flatMap { r in stacks.stacks.contains { $0.root == r } ? r : nil } ?? ""
        }
    }

    private var forward: SSHForward? {
        guard let r = UInt16(remotePort), let l = UInt16(localPort), !remoteHost.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return SSHForward(local: l, remoteHost: remoteHost.trimmingCharacters(in: .whitespaces), remotePort: r)
    }

    /// The service's usual port on the server, and the first free one on this Mac from the range Devtop keeps for
    /// extra database ports (5433…, 3310…, 6382…), skipping the registry, saved projects and Devtop's own.
    private func preset() {
        let (remote, from): (UInt16, UInt16) = switch kind {
        case .postgres: (5432, 5433)
        case .mysql: (3306, 3310)
        case .redis: (6379, 6382)
        case .other: (UInt16(remotePort) ?? 8080, 8140)
        }
        remotePort = "\(remote)"
        let taken = model.takenPorts.union(SavedPorts.others(stacks.stacks, besides: "")).union(DevtopPorts.own)
        let free = (from...from + 200).first { !taken.contains($0) && model.registry?.owner($0) == nil } ?? from
        localPort = "\(free)"
    }

    /// Without a project: ssh runs on its own until it is stopped from the list of tunnels.
    private func open() {
        guard let f = forward, !Demo.on else { return dismiss() }
        opening = true; problem = nil
        Task {
            problem = await Task.detached { SSHServer.open(host.alias, f) }.value
            opening = false
            if problem == nil { dismiss() }
        }
    }
    private func add() {
        guard let f = forward, var stack = stacks.stacks.first(where: { $0.root == project }) else { return }
        var name = "tunnel-\(host.alias)"
        if stack.parts.contains(where: { $0.name == name }) { name += "-\(f.local)" }
        let part = StackPart(name: name, command: SSHConfig.tunnelCommand(host: host.alias, f), port: f.local)
        stack.parts.append(part)
        stacks.save(stack)
        if startNow { stacks.start(stack, parts: [part], procs: model.live.snapshot?.procs ?? []) }
        dismiss()
    }
}
