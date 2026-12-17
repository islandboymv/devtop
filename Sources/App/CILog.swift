import AppKit
import Engine
import SwiftUI

/// What a job prints. While it runs, each step's output is added as the step ends: GitHub shares it then, not line by
/// line. A failed job shows the part around what went wrong.
struct CILog: View {
    let s: GitState, run: CIRun, job: CIJob
    var height: CGFloat = 320
    @ObservedObject private var store = CIStore.shared
    @State private var tall: CGFloat?
    var body: some View {
        Group {
            if job.state == .failed {
                if let l = store.logs[job.id] { box(lines: l.count, copy: l) { text(l) } } else { waiting }
            } else {
                let begun = job.begun, known = store.stepLogs[job.id] ?? [:]
                if begun.isEmpty { Text(job.state.active ? "Waiting for a machine to run it." : "It has no steps to show.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6) }
                else {
                    box(lines: begun.reduce(0) { $0 + 2 + (known[$1.number]?.count ?? 0) }, copy: begun.flatMap { [$0.name] + (known[$0.number] ?? []) + [""] }) {
                        VStack(alignment: .leading, spacing: 8) { // not lazy: the box is as tall as this measures
                            ForEach(Array(begun.enumerated()), id: \.offset) { _, x in step(x, known[x.number]) }
                        }
                    }
                }
            }
        }
        .task(id: "\(job.id)|\(job.state)") { await follow() }
    }
    private func follow() async {
        if job.state == .failed {
            // Right after it fails GitHub may not have put the log away yet.
            for _ in 0..<4 where await store.loadLog(s, job).isEmpty && run.updated.timeIntervalSinceNow > -300 {
                try? await Task.sleep(for: .seconds(5))
                if Task.isCancelled { return }
                store.forgetLog(job.id)
            }
            return
        }
        var after = 0, first = true // the last steps' output arrives a moment after the job ends
        while !Task.isCancelled, after < 3 {
            if first || NSApp.isActive || after > 0 {
                first = false
                if job.state.active { await store.loadJobs(s, run) }
                let now = store.jobs[run.id]?.first { $0.id == job.id } ?? job
                await store.loadSteps(s, now)
                if Demo.on || !job.state.active && now.unread(Set((store.stepLogs[job.id] ?? [:]).keys)).isEmpty { return }
                if !job.state.active { after += 1 }
            }
            try? await Task.sleep(for: .seconds(4))
        }
    }
    private func step(_ x: CIJob.Step, _ lines: [String]?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                CIMark(state: x.state)
                Text(x.name).font(.callout.weight(.medium)).lineLimit(1)
                if x.state == .running {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in Text(x.started.map { CILook.span(max(0, -$0.timeIntervalSinceNow)) } ?? "").font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                    Text("output when it ends").font(.caption).foregroundStyle(.tertiary).help("GitHub shares a step's output when the step ends, not while it runs. Its own page shows it line by line.")
                } else if let t = x.took, t >= 1 { Text(CILook.span(t)).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
            }
            if let lines, !lines.isEmpty { text(lines).padding(.leading, 26) }
        }
    }
    private func text(_ l: [String]) -> some View {
        Text(l.joined(separator: "\n")).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func box(lines: Int, copy: [String], @ViewBuilder _ content: () -> some View) -> some View {
        // As tall as its text, up to `height`; a guess from the line count only until it has been measured.
        ScrollView { content().padding(10).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 } }
            .defaultScrollAnchor(.bottom).frame(height: min(height, tall ?? CGFloat(lines) * 16 + 24)).outlinedBox()
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 4) {
                    if job.state.active, let u = job.url { IconButton("arrow.up.right", "Watch it line by line on GitHub") { NSWorkspace.shared.open(u) } }
                    IconButton("doc.on.doc", "Copy") { Format.copy(copy.joined(separator: "\n")) }
                }.smallControls().padding(6)
            }
    }
    private var waiting: some View { Spinner().frame(maxWidth: .infinity).padding(10) }
}

/// A run's log on a project's page: the job that runs or failed, or another you choose.
struct CIRunLog: View {
    let s: GitState, run: CIRun
    @ObservedObject private var store = CIStore.shared
    @State private var chosen: Int?
    var body: some View {
        let jobs = store.jobs[run.id] ?? []
        let usual = jobs.first { $0.state == .running } ?? jobs.first { $0.state == .failed } ?? jobs.first
        VStack(alignment: .leading, spacing: 8) {
            if let j = jobs.first(where: { $0.id == chosen }) ?? usual {
                if jobs.count > 1 { MenuPicker(options: jobs.map(\.id), selection: Binding { j.id } set: { chosen = $0 }) { id in jobs.first { $0.id == id }?.name ?? "" }.smallControls() }
                CILog(s: s, run: run, job: j, height: 260).id(j.id)
            } else { Spinner().frame(maxWidth: .infinity).padding(10) }
        }
        .task(id: run.id) { if store.jobs[run.id] == nil { await store.loadJobs(s, run) } }
    }
}
