import Charts
import Engine
import SwiftUI

// MARK: Stacks

struct StacksScreen: View {
    let model: Model
    @ObservedObject var store: StackStore
    @ObservedObject var live: Live
    @State private var editing: Stack?
    var body: some View {
        let procs = live.snapshot?.procs ?? [], q = model.query.lowercased()
        let saved = store.stacks.filter { q.isEmpty || $0.name.lowercased().contains(q) }
        let suggested = store.suggestions.filter { q.isEmpty || $0.name.lowercased().contains(q) }
        Screen {
            ScreenNote("A stack is everything one project needs running. Ports come from your port registry, and a part never starts on a port that something else holds.")
            if saved.isEmpty && suggested.isEmpty {
                Empty(title: "No stacks yet", icon: "play.rectangle.on.rectangle", text: "Projects with a package.json dev script, a Laravel app, a Procfile or a compose file are suggested here.").frame(height: 240)
            }
            if !saved.isEmpty {
                Block(title: "Your stacks", count: saved.count) {
                    CardGrid(count: saved.count, minimum: 420) {
                        ForEach(saved) { StackCard(stack: $0, model: model, store: store, procs: procs, suggested: false) { editing = $0 } }
                    }
                }
            }
            if !suggested.isEmpty {
                Block(title: "Suggested", count: suggested.count) {
                    CardGrid(count: suggested.count, minimum: 420) {
                        ForEach(suggested) { StackCard(stack: $0, model: model, store: store, procs: procs, suggested: true) { editing = $0 } }
                    }
                }
            }
        }
        .onAppear { store.suggest(scope: model.registry?.scope ?? NSHomeDirectory() + "/dev", registry: model.registry) }
        .sheet(item: $editing) { StackEditor(stack: $0, store: store) }
        .onReceive(NotificationCenter.default.publisher(for: Tour.open)) { n in if n.object as? String == "stack" { editing = store.stacks.first } else if n.object as? String == "close" { editing = nil } }
    }
}

struct StackCard: View {
    let stack: Stack, model: Model
    @ObservedObject var store: StackStore
    let procs: [Proc], suggested: Bool
    let edit: (Stack) -> Void
    var body: some View {
        let states = stack.parts.map { store.state($0, stack.root, procs: procs) }
        let up = states.filter { if case .ours = $0 { true } else if case .elsewhere = $0 { true } else { false } }.count
        VStack(alignment: .leading, spacing: Metrics.inner) {
            CardHeader(title: stack.name) {
                if !suggested { Pill(up == 0 ? "Stopped" : up == stack.parts.count ? "Running" : "\(up) of \(stack.parts.count) running", up == 0 ? .neutral : .good) }
            }
            ForEach(Array(stack.parts.enumerated()), id: \.element.id) { i, part in
                row(part, states[i])
            }
            CardActions {
                FolderButtons(folder: stack.root)
            } trailing: {
                Button("Edit…") { edit(stack) }.secondaryAction()
                if suggested {
                    Button("Use This Stack") { store.save(stack) }.secondaryAction()
                } else {
                    Button("Logs") { model.showLogs(stack.name, root: stack.root) }.secondaryAction()
                    if up > 0 { Button("Stop All") { store.stop(stack, model: model) }.secondaryAction() }
                    if up < stack.parts.count { Button(up == 0 ? "Start" : "Start the Rest") { store.start(stack, procs: procs); refresh() }.secondaryAction() }
                }
            }
        }.card(up > 0 ? Theme.disk : nil, fill: true)
    }
    private func refresh() { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { model.tick(full: true) } }

    @ViewBuilder private func row(_ part: StackPart, _ state: StackStore.State) -> some View {
        let (tone, note): (Tone, String) = switch state {
        case .stopped: (.neutral, "")
        case .ours(let s): (.good, "started here · PID \(s.pid)")
        case .elsewhere(let p): (.good, "running · \(p.label) \(p.pid)")
        case .blocked(let p): (.critical, "port taken by \(p.label)\(p.project.map { " in \($0)" } ?? "")")
        }
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Dot(tone: tone)
                Text(part.name).fontWeight(.medium)
                if let p = part.port { Text(verbatim: ":\(p)").monospacedDigit().foregroundStyle(.secondary) }
                if !part.folder.isEmpty { Text(part.folder + "/").font(.caption).foregroundStyle(.tertiary) }
                Spacer()
                Text(note).font(.caption).foregroundStyle(Color(nsColor: tone == .critical ? Theme.critical : .secondaryLabelColor)).lineLimit(1)
                if !suggested {
                    switch state {
                    case .stopped: IconButton("play.circle", "Start \(part.name)") { store.start(stack, parts: [part], procs: procs); refresh() }
                    case .ours, .elsewhere:
                        if let port = part.port { IconButton("safari", "Open in browser") { NSWorkspace.shared.open(URL(string: "http://localhost:\(port)")!) } }
                        IconButton("text.alignleft", "Logs") { logs(part, state) }
                        IconButton("stop.circle", "Stop \(part.name)") { store.stop(stack, parts: [part], model: model) }
                    case .blocked(let p): IconButton("info.circle", "Inspect what holds the port") { model.inspect(p.key) }
                    }
                }
            }.buttonStyle(.borderless)
            Text(part.command).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            if let why = store.problems[stack.root + "|" + part.name] { Label(why, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color(nsColor: Theme.critical)) }
        }
    }
    private func logs(_ part: StackPart, _ state: StackStore.State) {
        switch state {
        case .ours(let s): model.showLogs("\(stack.name) · \(part.name)", extra: [LogSource(name: "Output of \(part.name)", path: s.log)])
        case .elsewhere(let p): model.showLogs("\(stack.name) · \(part.name)", proc: p, root: stack.root)
        default: model.showLogs(stack.name, root: stack.root)
        }
    }
}

struct StackEditor: View {
    @State var stack: Stack
    let store: StackStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SheetFrame(title: "\(stack.name) stack", symbol: "play.rectangle.on.rectangle",
                   subtitle: "Each part runs in its folder through your login shell, so it has the same PATH as Terminal. Output goes to ~/Library/Logs/Devtop.") {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow { Text("Name"); Text("Folder"); Text("Command"); Text("Port"); Text("") }.font(.caption).foregroundStyle(.secondary)
                ForEach($stack.parts.indices, id: \.self) { i in
                    GridRow {
                        TextInput("web", text: $stack.parts[i].name).frame(width: 110)
                        TextInput("root", text: $stack.parts[i].folder).frame(width: 110)
                        TextInput("npm run dev", text: $stack.parts[i].command, monospaced: true).frame(minWidth: 320)
                        TextField("none", value: $stack.parts[i].port, format: .number.grouping(.never)).inputField().frame(width: 80)
                        IconButton("minus.circle", "Remove part") { stack.parts.remove(at: i) }
                    }
                }
            }
            Button { stack.parts.append(StackPart(name: "part\(stack.parts.count + 1)", command: "")) } label: { Label("Add Part", systemImage: "plus") }.secondaryAction()
        } footer: {
            if store.stacks.contains(where: { $0.root == stack.root }) { Button("Remove Stack", role: .destructive) { store.remove(stack); dismiss() }.secondaryAction() }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
            Button("Save") { stack.parts.removeAll { $0.command.trimmingCharacters(in: .whitespaces).isEmpty }; store.save(stack); dismiss() }
                .keyboardShortcut(.defaultAction).primaryAction().disabled(Set(stack.parts.map(\.name)).count != stack.parts.count)
        }
        .frame(minWidth: 720)
    }
}

// MARK: Logs

struct LogViewer: View {
    let request: LogRequest
    @State private var source: LogSource?
    @State private var lines: [String] = []
    @State private var filter = ""
    @State private var errorsOnly = false
    @State private var follow = true
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SheetFrame(title: request.title, symbol: "text.alignleft") {
            if request.sources.isEmpty {
                Empty(title: "No logs found", icon: "text.alignleft", text: "macOS doesn't let other apps read a process's terminal output. Start it from a stack to capture its output, or look in the project's log folder.")
            } else {
                HStack {
                    if request.sources.count > 1 {
                        MenuPicker(options: request.sources.map { Optional($0) }, selection: $source) { $0?.name ?? "" }.frame(maxWidth: 260)
                    }
                    TextInput("Filter", text: $filter).frame(maxWidth: 220)
                    Toggle("Errors only", isOn: $errorsOnly).toggleStyle(.switch)
                    Toggle("Follow", isOn: $follow).toggleStyle(.switch)
                    Spacer()
                    let n = lines.filter { LogText.level($0[...]) == .error }.count
                    if n > 0 { Text("\(n) error line\(n == 1 ? "" : "s")").font(.caption).foregroundStyle(Color(nsColor: Theme.critical)) }
                    if let s = source { IconButton("folder", s.path) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: s.path)]) } }
                    IconButton("doc.on.doc", "Copy shown lines") { Format.copy(shown.joined(separator: "\n")) }
                }.controlSize(.small)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(shown.enumerated()), id: \.offset) { i, l in
                                Text(l.isEmpty ? " " : l).font(.system(.caption, design: .monospaced)).foregroundStyle(color(l)).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading).id(i)
                            }
                        }.padding(10)
                    }
                    .well()
                    .onChange(of: lines.count) { if follow, !shown.isEmpty { proxy.scrollTo(shown.count - 1, anchor: .bottom) } }
                }
            }
        } footer: {
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
        }
        .frame(width: 980, height: 640)
        .onAppear { source = request.sources.first }
        .task(id: source?.path) {
            guard let s = source else { return }
            let tail = LogTail(path: s.path)
            lines = []
            while !Task.isCancelled {
                let r = await Task.detached { tail.read() }.value
                if r.reset { lines = [] }
                if !r.text.isEmpty {
                    var add = r.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                    if add.last == "" { add.removeLast() }
                    lines.append(contentsOf: add)
                    if lines.count > 5000 { lines.removeFirst(lines.count - 5000) }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
    private var shown: [String] {
        let f = filter.lowercased()
        return lines.filter { (f.isEmpty || $0.lowercased().contains(f)) && (!errorsOnly || LogText.level($0[...]) == .error) }
    }
    private func color(_ l: String) -> Color {
        switch LogText.level(l[...]) {
        case .error: Color(nsColor: Theme.critical)
        case .warning: Color(nsColor: Theme.memory)
        case .normal: .primary
        }
    }
}

// MARK: Diagnose

struct DiagnoseSheet: View {
    let model: Model
    @State private var progress = 0.0
    @State private var findings: [Finding]?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SheetFrame(title: "Why is my Mac slow?", symbol: "stethoscope",
                   subtitle: findings == nil ? "Watching CPU, memory, disk and temperature for 10 seconds…" : nil) {
            if let findings {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(findings) { f in
                            Notice(symbol: f.severity.symbol, tone: f.severity.tone, title: f.title, text: f.text) {
                                if let k = f.key { Button("Inspect") { dismiss(); model.inspect(k) } }
                            }
                        }
                    }.card()
                }
            } else {
                ProgressView(value: progress)
            }
        } footer: {
            if findings != nil { Button("Check Again") { run() }.secondaryAction() }
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
        }
        .frame(width: 560, height: findings == nil ? 170 : 480)
        .onAppear { run() }
    }
    private func run() {
        findings = nil; progress = 0
        Task { findings = await model.diagnose(seconds: Demo.on ? 3 : 10) { progress = $0 } }
    }
}
