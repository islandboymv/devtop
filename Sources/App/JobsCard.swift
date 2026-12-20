import AppKit
import Engine
import SwiftUI

/// A Laravel project's background work on its page: whether a queue worker and the scheduler run, failed jobs with
/// retry, and what the scheduler will run next.
struct JobsCard: View {
    let root: String
    /// The Laravel app's folder in the project; "" when the project is the app.
    var folder = ""
    let model: Model
    @ObservedObject var stacks: StackStore
    @State private var failed: [LaravelJobs.Failed] = []
    @State private var tasks: [LaravelJobs.Task] = []
    @State private var loaded = false
    @State private var working = false
    @State private var note: String?

    private var stack: Stack? { stacks.stacks.first { $0.root == root } }
    private var dir: String { LaravelJobs.path(root, folder) }
    @State private var atOnce = false
    @State private var noPackages = false

    var body: some View {
            SectionCard("Background jobs", detail: note ?? (folder.isEmpty ? nil : folder)) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 18) {
                        if atOnce {
                            HStack(spacing: 6) { Dot(tone: .neutral); Text("Jobs run as they're sent").font(.callout).foregroundStyle(.secondary) }
                                .help("QUEUE_CONNECTION is sync in this app's .env, so there's no queue and no worker to start.")
                        } else { runner("Queue worker", words: LaravelJobs.workerWords, name: "queue", command: LaravelJobs.workerCommand(dir), watchable: true) }
                        runner("Scheduler", words: LaravelJobs.schedulerWords, name: "scheduler", command: "php artisan schedule:work")
                        Spacer()
                        if working { Spinner() }
                        IconButton("arrow.clockwise", "Read the jobs again") { Task { await load() } }.smallControls()
                    }
                    Divider()
                    HStack(alignment: .firstTextBaseline) {
                        if noPackages {
                            Text("Failed jobs can't be read until the PHP packages are installed (composer install)").font(.callout).foregroundStyle(.secondary)
                        } else {
                            Text(failed.isEmpty ? (loaded ? "No failed jobs" : "Looking for failed jobs…") : "\(failed.count) failed \(failed.count == 1 ? "job" : "jobs")").font(.callout.weight(.semibold))
                        }
                        Spacer()
                        if !failed.isEmpty {
                            Button("Retry All") { act { LaravelJobs.retryAll(dir) } done: { "Sent \(failed.count) jobs back to the queue." } }.smallControls().secondaryAction()
                            Button("Clear…") { clear() }.smallControls().destructiveAction()
                        }
                    }
                    ForEach(failed.prefix(6)) { f in
                        HStack(spacing: 8) {
                            Text((f.job as NSString).lastPathComponent.components(separatedBy: "\\").last ?? f.job).font(.callout).lineLimit(1)
                            Text(f.queue).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(f.at).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            Button("Retry") { act { LaravelJobs.retry(dir, f.id) } done: { "Retried \(f.job.components(separatedBy: "\\").last ?? f.job)." } }.smallControls().secondaryAction()
                        }
                    }
                    if failed.count > 6 { Text("and \(failed.count - 6) more").font(.caption).foregroundStyle(.secondary) }
                    if !tasks.isEmpty {
                        Divider()
                        Text(noPackages ? "Scheduled in the code" : "In Laravel's schedule").font(.callout.weight(.semibold))
                        ForEach(tasks.prefix(12)) { t in
                            HStack(spacing: 8) {
                                Text(t.cron).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).frame(minWidth: 90, alignment: .leading).fixedSize()
                                Text(t.command).font(.callout).lineLimit(1)
                                Spacer()
                                Text(t.next).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if tasks.count > 12 { Text("and \(tasks.count - 12) more").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 12)
            }
            .task(id: dir) { await load() }
    }

    /// Running, or a button that adds it to the stack and starts it.
    @ViewBuilder private func runner(_ title: String, words: [String], name: String, command: String, watchable: Bool = false) -> some View {
        let procs = model.live.snapshot?.procs ?? []
        if let p = LaravelJobs.runner(words, folder: folder, in: stack), let st = stack {
            let up: Bool = { if case .stopped = stacks.state(p, root, procs: procs) { false } else { true } }()
            HStack(spacing: 6) {
                Dot(tone: up ? .good : .neutral)
                Text(title).font(.callout)
                if !up { Button("Start") { stacks.start(st, parts: [p], procs: procs) }.smallControls().startAction() }
                if watchable {
                    // The scheduler needs none: schedule:work runs each task in a new process.
                    Toggle("Restart on code changes", isOn: Binding(get: { p.watch == true }, set: { on in
                        if Demo.on { note = "Demo mode: nothing is changed."; return }
                        stacks.setWatch(root, p.name, on, model: model)
                    }))
                    .toggleStyle(.checkbox).smallControls().font(.callout)
                    .help(p.command.contains("horizon")
                          ? "Restarts Horizon when a file in the app changes (vendor, node_modules, storage and builds aside), so jobs never run old code."
                          : "Runs queue:work, which boots Laravel once and is faster than queue:listen, and restarts it when a file in the app changes (vendor, node_modules, storage and builds aside), so jobs never run old code.")
                    if let n = stacks.codeRestarts[root + "|" + p.name]?.count, n > 0 {
                        Text("· restarted \(n)×").font(.caption).foregroundStyle(.secondary)
                            .help("After changes to " + (stacks.codeRestarts[root + "|" + p.name]?.files.joined(separator: ", ") ?? ""))
                    }
                }
            }
        } else {
            HStack(spacing: 6) {
                Dot(tone: .neutral)
                Text(title).font(.callout).foregroundStyle(.secondary)
                Button("Add and Start") {
                    if Demo.on { note = "Demo mode: nothing is changed."; return }
                    var st = stack ?? Stack(root: root, parts: [])
                    let name = folder.isEmpty ? name : (folder as NSString).lastPathComponent + "-" + name
                    let new = StackPart(name: st.parts.contains { $0.name == name } ? name + "-2" : name, folder: folder, command: command)
                    st.parts.append(new); stacks.save(st)
                    stacks.start(st, parts: [new], procs: procs)
                }.smallControls().secondaryAction().help("Adds “\(command)” to the project's stack, so it starts with the rest")
            }
        }
    }

    private func load() async {
        if Demo.on {
            failed = [.init(id: "1", at: "2026-12-08 10:15", queue: "redis@default", job: "App\\Jobs\\SendInvoice"),
                      .init(id: "2", at: "2026-12-08 10:16", queue: "redis@emails", job: "App\\Mail\\OrderShipped")]
            tasks = [.init(cron: "0 * * * *", command: "orders:prune", next: "in 15 minutes"), .init(cron: "*/5 * * * *", command: "feeds:sync", next: "in 2 minutes")]
            loaded = true; return
        }
        let r = dir
        atOnce = LaravelJobs.runsAtOnce(r)
        noPackages = !LaravelJobs.installed(r)
        let (f, t) = await Task.detached { (LaravelJobs.failed(r), LaravelJobs.schedule(r)) }.value
        failed = f; tasks = t; loaded = true
    }
    private func act(_ run: @escaping @Sendable () -> String, done: @escaping () -> String) {
        if Demo.on { note = "Demo mode: nothing is changed."; return }
        working = true
        Task {
            let message = done()
            _ = await Task.detached(operation: run).value
            working = false; note = message
            JobsSummary.forget(root)
            await load()
        }
    }
    private func clear() {
        let a = NSAlert(); a.messageText = "Delete all \(failed.count) failed jobs?"; a.informativeText = "They are removed from the failed_jobs table and can't be retried afterwards."
        a.addButton(withTitle: "Delete"); a.addButton(withTitle: "Cancel")
        guard model.ask(a) else { return }
        act { LaravelJobs.flush(dir) } done: { "Cleared the failed jobs." }
    }
}

/// A Python app's background work: the workers its code needs, with Add and Start when no part runs one, and the
/// jobs it runs on a timer, with how often and the settings they read that .env leaves unset.
struct PythonJobsCard: View {
    let root: String
    let report: PythonJobs.Report
    let model: Model
    @ObservedObject var stacks: StackStore
    @State private var note: String?
    private var stack: Stack? { stacks.stacks.first { $0.root == root } }

    var body: some View {
        SectionCard("Background jobs", detail: note ?? (report.folder.isEmpty ? "Python" : report.folder)) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(report.runners) { r in
                    HoverRow(last: report.scheduler == nil && report.unset.isEmpty && r.id == report.runners.last?.id) { runner(r) }
                }
                if let s = report.scheduler {
                    HoverRow(last: report.jobs.isEmpty && report.unset.isEmpty) { timers(s) }
                    ForEach(report.jobs) { j in
                        HoverRow(last: report.unset.isEmpty && j.id == report.jobs.last?.id) {
                            Image(systemName: "clock").foregroundStyle(.secondary).frame(width: Metrics.icon)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(j.name).font(.callout.monospaced()).lineLimit(1)
                                Text(j.file).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer(minLength: 8)
                            Text(j.when).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                if !report.unset.isEmpty {
                    Notice(symbol: "exclamationmark.triangle", tone: .warning, title: "Settings the jobs read that .env doesn't set",
                           text: report.unset.joined(separator: ", ") + ". The code's defaults apply, and a switch left off keeps the jobs from running.") {
                        Button("Open Health") { model.openProject(root, tab: .health) }.linkAction()
                    }
                    .padding(Metrics.cardPadding)
                }
            }
        }
    }

    private func up(_ p: StackPart) -> Bool {
        let procs = model.live.snapshot?.procs ?? []
        if case .stopped = stacks.state(p, root, procs: procs) {
            // A worker started in a terminal runs too: a process in the app's folder with the part's command.
            return PythonJobs.running(p, folder: report.folder, root: root, procs: procs)
        }
        return true
    }

    @ViewBuilder private func runner(_ r: PythonJobs.Runner) -> some View {
        let procs = model.live.snapshot?.procs ?? []
        if let p = PythonJobs.part(r, folder: report.folder, in: stack), let st = stack {
            Dot(tone: up(p) ? .good : .neutral)
            VStack(alignment: .leading, spacing: 1) {
                Text(r.title)
                Text("Part \(p.name) · \(up(p) ? "running" : "stopped")").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !up(p) { Button("Start") { stacks.start(st, parts: [p], procs: procs) }.smallControls().startAction() }
        } else {
            Dot(tone: .warning)
            VStack(alignment: .leading, spacing: 1) {
                Text(r.title)
                Text("No part runs it, so " + r.why).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Add and Start") {
                if Demo.on { note = "Demo mode: nothing is changed."; return }
                var st = stack ?? Stack(root: root, parts: [])
                let slug = r.title.lowercased().replacingOccurrences(of: " ", with: "-")
                let name = report.folder.isEmpty ? slug : (report.folder as NSString).lastPathComponent + "-" + slug
                let new = StackPart(name: st.parts.contains { $0.name == name } ? name + "-2" : name, folder: report.folder, command: r.command)
                st.parts.append(new); stacks.save(st)
                stacks.start(st, parts: [new], procs: procs)
            }.smallControls().secondaryAction().help("Adds “\(r.command)” to the project's stack, so it starts with the rest")
        }
    }

    @ViewBuilder private func timers(_ scheduler: String) -> some View {
        let host = report.inProcess ? PythonJobs.appPart(folder: report.folder, in: stack) : nil
        Dot(tone: host.map { up($0) ? .good : .neutral } ?? .neutral)
        VStack(alignment: .leading, spacing: 1) {
            Text(report.jobs.count == 1 ? "1 timed job" : "\(report.jobs.count) timed jobs")
            Text(host.map { "\(scheduler) · inside part \($0.name), \(up($0) ? "running" : "stopped")" } ?? scheduler + ", which runs them")
                .font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
    }
}
