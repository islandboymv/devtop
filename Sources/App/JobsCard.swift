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

    var body: some View {
            SectionCard("Background jobs", detail: note ?? (folder.isEmpty ? nil : folder)) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 18) {
                        if atOnce {
                            HStack(spacing: 6) { Dot(tone: .neutral); Text("Jobs run as they're sent").font(.callout).foregroundStyle(.secondary) }
                                .help("QUEUE_CONNECTION is sync in this app's .env, so there's no queue and no worker to start.")
                        } else { runner("Queue worker", words: LaravelJobs.workerWords, name: "queue", command: "php artisan queue:work --tries=3") }
                        runner("Scheduler", words: LaravelJobs.schedulerWords, name: "scheduler", command: "php artisan schedule:work")
                        Spacer()
                        if working { ProgressView().controlSize(.small) }
                        IconButton("arrow.clockwise", "Read the jobs again") { Task { await load() } }.controlSize(.small)
                    }
                    Divider()
                    HStack(alignment: .firstTextBaseline) {
                        Text(failed.isEmpty ? (loaded ? "No failed jobs" : "Looking for failed jobs…") : "\(failed.count) failed \(failed.count == 1 ? "job" : "jobs")").font(.callout.weight(.semibold))
                        Spacer()
                        if !failed.isEmpty {
                            Button("Retry All") { act { LaravelJobs.retryAll(dir) } done: { "Sent \(failed.count) jobs back to the queue." } }.controlSize(.small).secondaryAction()
                            Button("Clear…") { clear() }.controlSize(.small).destructiveAction()
                        }
                    }
                    ForEach(failed.prefix(6)) { f in
                        HStack(spacing: 8) {
                            Text((f.job as NSString).lastPathComponent.components(separatedBy: "\\").last ?? f.job).font(.callout).lineLimit(1)
                            Text(f.queue).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(f.at).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            Button("Retry") { act { LaravelJobs.retry(dir, f.id) } done: { "Retried \(f.job.components(separatedBy: "\\").last ?? f.job)." } }.controlSize(.small).secondaryAction()
                        }
                    }
                    if failed.count > 6 { Text("and \(failed.count - 6) more").font(.caption).foregroundStyle(.secondary) }
                    if !tasks.isEmpty {
                        Divider()
                        Text("In Laravel's schedule").font(.callout.weight(.semibold))
                        ForEach(tasks.prefix(12)) { t in
                            HStack(spacing: 8) {
                                Text(t.cron).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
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
    @ViewBuilder private func runner(_ title: String, words: [String], name: String, command: String) -> some View {
        let procs = model.live.snapshot?.procs ?? []
        if let p = LaravelJobs.runner(words, folder: folder, in: stack), let st = stack {
            let up: Bool = { if case .stopped = stacks.state(p, root, procs: procs) { false } else { true } }()
            HStack(spacing: 6) {
                Dot(tone: up ? .good : .neutral)
                Text(title).font(.callout)
                if !up { Button("Start") { stacks.start(st, parts: [p], procs: procs) }.controlSize(.small).startAction() }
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
                }.controlSize(.small).secondaryAction().help("Adds “\(command)” to the project's stack, so it starts with the rest")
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
