import AppKit
import Engine
import SwiftUI

/// Runs projects' scheduled tasks while Devtop is open, and keeps their runs.
@MainActor final class TaskStore: ObservableObject {
    static let shared = TaskStore()
    @Published private(set) var tasks: [ScheduledTask] = Demo.on ? TaskStore.demo : TaskFile.load()
    @Published private(set) var runs: [TaskRun] = Demo.on ? [] : TaskFile.runs()
    @Published private(set) var running: Set<String> = []
    private var looping = false

    func tasks(_ root: String) -> [ScheduledTask] { tasks.filter { $0.root == root } }
    func last(_ t: ScheduledTask) -> TaskRun? { runs.filter { $0.task == t.id }.max { $0.started < $1.started } }
    func history(_ t: ScheduledTask) -> [TaskRun] { runs.filter { $0.task == t.id }.sorted { $0.started > $1.started } }

    func save(_ t: ScheduledTask) {
        if let i = tasks.firstIndex(where: { $0.id == t.id }) { tasks[i] = t } else { tasks.append(t) }
        persist()
    }
    func delete(_ t: ScheduledTask) { tasks.removeAll { $0.id == t.id }; runs.removeAll { $0.task == t.id }; persist() }
    func toggle(_ t: ScheduledTask) { var n = t; n.enabled.toggle(); save(n) }
    private func persist() { guard !Demo.on else { return }; let t = tasks, r = runs; Task.detached { TaskFile.save(t); TaskFile.save(runs: r) } }

    /// Checks every 30 seconds for tasks that are due.
    func loop(_ model: Model) async {
        guard !looping else { return }
        looping = true
        while !Task.isCancelled {
            tick(model)
            try? await Task.sleep(for: .seconds(30))
        }
        looping = false
    }

    private func tick(_ model: Model) {
        guard !Demo.on else { return }
        let now = Date(), procs = model.live.snapshot?.procs ?? []
        let live = Set(procs.compactMap(\.projectRoot))
        for t in tasks where t.enabled && !running.contains(t.id) {
            if t.whileRunning && !live.contains(t.root) { continue }
            switch t.decide(last: last(t)?.started, now: now) {
            case .wait: continue
            case .skip: runs.append(TaskRun(task: t.id, started: now, ended: now, skipped: true)); persist()
            case .run: run(t)
            }
        }
    }

    func run(_ t: ScheduledTask) {
        guard !running.contains(t.id) else { return }
        running.insert(t.id)
        if Demo.on {
            Task { try? await Task.sleep(for: .seconds(1)); running.remove(t.id); runs.append(TaskRun(task: t.id, started: Date(), ended: Date(), status: 0, tail: ["Done."])) }
            return
        }
        Task.detached {
            let r = TaskFile.run(t, path: AgentCLI.loginPath)
            await MainActor.run {
                self.running.remove(t.id)
                self.runs.append(r)
                self.persist()
                if !r.ok {
                    Notifier.post(title: "\((t.root as NSString).lastPathComponent): \(t.name) failed",
                                  body: r.tail.last ?? "It ended with status \(r.status.map(String.init) ?? "?").", kind: "tasks|\(t.root)")
                }
            }
        }
    }

    static let demo: [ScheduledTask] = [
        ScheduledTask(root: Demo.api, name: "Prune old models", command: "php artisan model:prune", every: .daily(hour: 3, minute: 0)),
        ScheduledTask(root: Demo.api, name: "Sync currency rates", command: "php artisan rates:sync", every: .hourly(minute: 0), whileRunning: true),
    ]
}

/// The project's scheduled tasks, on its Jobs tab.
struct TasksCard: View {
    let root: String
    let model: Model
    @ObservedObject var store = TaskStore.shared
    @State private var editing: ScheduledTask?
    @State private var output: ScheduledTask?

    var body: some View {
        let list = store.tasks(root)
        let suggestions = TaskFile.suggestions(root, folders: folders, ports: webPorts).filter { s in !list.contains { $0.command == s.command && $0.folder == s.folder } }
        SectionCard(title: "Scheduled tasks", detail: list.isEmpty ? nil : "\(list.count)") {
            Menu {
                Button("New Task…") { editing = ScheduledTask(root: root, name: "", command: "", every: .daily(hour: 9, minute: 0)) }
                if !suggestions.isEmpty {
                    Divider()
                    ForEach(suggestions, id: \.key) { s in Button("\(s.name)\(s.folder.isEmpty ? "" : " in \(s.folder)") · \(s.phrase)") { editing = s } }
                }
            } label: { Label("Add Task", systemImage: "plus") }
                .menuButton().fixedSize()
        } content: {
            if list.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Run a command on a schedule: rebuild a sitemap every night, sync data each hour, fetch from git while you work. Tasks run while Devtop is open; one missed while your Mac slept runs when it wakes.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if !suggestions.isEmpty {
                        FlowChips {
                            ForEach(suggestions.prefix(5), id: \.key) { s in
                                Button { editing = s } label: { Label(s.name, systemImage: "plus") }.smallControls().secondaryAction()
                            }
                        }
                    }
                }
                .padding(Metrics.cardPadding)
            } else {
                VStack(spacing: 0) {
                    ColumnHeader(columns: [.init(title: "Task"), .init(title: "When", width: 170), .init(title: "Last run", width: 150)], trailing: 96)
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, t in row(t, last: i == list.count - 1) }
                }
            }
        }
        .sheet(item: $editing) { t in TaskEditor(task: t, folders: folders) { store.save($0) } }
        .sheet(item: $output) { t in TaskOutput(task: t, runs: store.history(t)) }
    }

    /// Each folder's web part's port, for calling its cron routes.
    private var webPorts: [String: UInt16] {
        var out: [String: UInt16] = [:]
        for p in model.stacks.stacks.first(where: { $0.root == root })?.parts ?? [] where out[p.folder] == nil { if let port = p.port { out[p.folder] = port } }
        return out
    }
    private var folders: [String] {
        let parts = model.stacks.stacks.first { $0.root == root }?.parts.map(\.folder) ?? []
        return [""] + Set(parts.filter { !$0.isEmpty }).sorted()
    }

    private func row(_ t: ScheduledTask, last: Bool) -> some View {
        let r = store.last(t), busy = store.running.contains(t.id)
        return HoverRow(last: last, action: { output = t }) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t.name).foregroundStyle(t.enabled ? .primary : .secondary)
                Text(t.command).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.phrase)
                Group {
                    if !t.enabled { Text("Paused") }
                    else if t.whileRunning { Text("while it runs · next ") + Text(t.next(after: r?.started ?? t.created), style: .relative) }
                    else { Text("next in ") + Text(t.next(after: max(r?.started ?? t.created, Date().addingTimeInterval(-60))), style: .relative) }
                }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.frame(width: 170, alignment: .leading)
            Group {
                if busy { HStack(spacing: 6) { Spinner(.mini); Text("Running").foregroundStyle(.secondary) } }
                else if let r {
                    HStack(spacing: 6) {
                        Image(systemName: r.skipped ? "moon.zzz" : r.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(r.skipped ? .secondary : Color(nsColor: (r.ok ? Tone.good : Tone.critical).color))
                        Text(r.started, format: .relative(presentation: .named)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .help(r.skipped ? "Skipped: the Mac was asleep at its time" : r.tail.last ?? "")
                } else { Text("Not yet").foregroundStyle(.tertiary) }
            }.font(.callout).frame(width: 150, alignment: .leading)
            HStack(spacing: 6) {
                SquareIconButton("play.fill", "Run Now") { store.run(t) }.disabled(busy)
                Toggle("", isOn: Binding(get: { t.enabled }, set: { _ in store.toggle(t) })).labelsHidden().smallSwitch()
                    .help(t.enabled ? "Pause" : "Resume")
                MoreMenu {
                    Button("Edit…") { editing = t }
                    Button("Show Output") { output = t }
                    Divider()
                    Button("Delete", role: .destructive) { store.delete(t) }
                }
            }.frame(width: 96, alignment: .trailing)
        }
    }
}

/// Making or changing a task.
struct TaskEditor: View {
    @State var task: ScheduledTask
    let folders: [String]
    let save: (ScheduledTask) -> Void
    @Environment(\.dismiss) private var dismiss
    enum Kind: String, CaseIterable { case minutes = "Every few minutes", hourly = "Every hour", daily = "Every day", weekdays = "Weekdays", weekly = "Once a week" }
    @State private var kind: Kind = .daily
    @State private var minutes = 15
    @State private var time = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date())!
    @State private var weekday = 2

    var body: some View {
        SheetFrame(title: task.name.isEmpty ? "New Task" : task.name, symbol: "clock",
                   subtitle: "In \((task.root as NSString).lastPathComponent). It runs in a login shell, like Terminal, so the project's tools are on its PATH.") {
            Form {
                TextField("Name", text: $task.name, prompt: Text("Rebuild sitemap"))
                TextField("Command", text: $task.command, prompt: Text("npm run sitemap")).font(.body.monospaced())
                if folders.count > 1 {
                    LabeledContent("Folder") { MenuPicker(options: folders, selection: $task.folder) { $0.isEmpty ? "Project folder" : $0 }.fixedSize() }
                }
                LabeledContent("Runs") { MenuPicker(options: Kind.allCases, selection: $kind) { $0.rawValue }.fixedSize() }
                switch kind {
                case .minutes: Stepper("Every \(minutes) minutes", value: $minutes, in: 1...720, step: minutes < 10 ? 1 : 5)
                case .hourly: Stepper("At :\(String(format: "%02d", Calendar.current.component(.minute, from: time))) past the hour", onIncrement: { time = time.addingTimeInterval(300) }, onDecrement: { time = time.addingTimeInterval(-300) })
                case .weekly:
                    LabeledContent("Day") { MenuPicker(options: Array(1...7), selection: $weekday) { Calendar.current.weekdaySymbols[$0 - 1] }.fixedSize() }
                    DatePicker("At", selection: $time, displayedComponents: .hourAndMinute)
                default: DatePicker("At", selection: $time, displayedComponents: .hourAndMinute)
                }
                Toggle("Only while the project is running", isOn: $task.whileRunning)
                    .help("For tasks that need its servers, such as one calling its own API.")
                Toggle("Run once when the Mac wakes, if it slept through the time", isOn: $task.catchUp)
            }
            .formStyle(.grouped).scrollContentBackground(.hidden).frame(height: 330)
        } footer: {
            Button("Cancel") { dismiss() }.secondaryAction().keyboardShortcut(.cancelAction)
            Button("Save") { save(built()); dismiss() }.primaryAction().keyboardShortcut(.defaultAction)
                .disabled(task.name.trimmingCharacters(in: .whitespaces).isEmpty || task.command.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .frame(width: 560)
        .settingsPage()
        .onAppear { load() }
    }

    private func load() {
        let c = Calendar.current
        func set(_ h: Int, _ m: Int) { time = c.date(bySettingHour: h, minute: m, second: 0, of: Date()) ?? time }
        switch task.every {
        case .minutes(let n): kind = .minutes; minutes = n
        case .hourly(let m): kind = .hourly; set(0, m)
        case .daily(let h, let m): kind = .daily; set(h, m)
        case .weekdays(let h, let m): kind = .weekdays; set(h, m)
        case .weekly(let w, let h, let m): kind = .weekly; weekday = w; set(h, m)
        }
    }
    private func built() -> ScheduledTask {
        let c = Calendar.current, h = c.component(.hour, from: time), m = c.component(.minute, from: time)
        var t = task
        t.name = t.name.trimmingCharacters(in: .whitespaces)
        switch kind {
        case .minutes: t.every = .minutes(minutes)
        case .hourly: t.every = .hourly(minute: m)
        case .daily: t.every = .daily(hour: h, minute: m)
        case .weekdays: t.every = .weekdays(hour: h, minute: m)
        case .weekly: t.every = .weekly(weekday: weekday, hour: h, minute: m)
        }
        if t.every != task.every { t.created = Date() } // a new schedule starts counting now
        return t
    }
}

/// A task's recent runs and the output of the last one.
struct TaskOutput: View {
    let task: ScheduledTask, runs: [TaskRun]
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    var body: some View {
        SheetFrame(title: task.name, symbol: "clock", subtitle: "\(task.phrase) · \(task.command)") {
            VStack(alignment: .leading, spacing: 10) {
                if !runs.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(runs.prefix(20).reversed()) { r in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(r.skipped ? Color.secondary.opacity(0.3) : Color(nsColor: (r.ok ? Tone.good : Tone.critical).color))
                                .frame(width: 10, height: 18)
                                .help("\(r.started.formatted(date: .abbreviated, time: .shortened))\(r.skipped ? " · skipped" : r.ended.map { " · \(Int($0.timeIntervalSince(r.started)))s" } ?? "")")
                        }
                        Spacer()
                        Text("Last \(min(runs.count, 20)) runs").font(.caption).foregroundStyle(.secondary)
                    }
                }
                ScrollView {
                    Text(text.isEmpty ? "No output yet." : text).font(.caption.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .frame(height: 280).contentPanel(cornerRadius: 10)
            }
        } footer: {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: TaskFile.logPath(task))]) }.secondaryAction()
            Spacer()
            Button("Done") { dismiss() }.primaryAction().keyboardShortcut(.defaultAction)
        }
        .frame(width: 620)
        .task { text = LogText.clean((try? String(contentsOfFile: TaskFile.logPath(task), encoding: .utf8)) ?? runs.first?.tail.joined(separator: "\n") ?? "") }
    }
}

extension ScheduledTask {
    /// Stays the same for a suggestion across redraws, unlike its id.
    var key: String { folder + "|" + command }
}
