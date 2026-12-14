import Engine
import Foundation

/// `devtop test [project] [--failed]`: runs the project's tests (each app's, in a monorepo; only the app you're in when
/// you're inside one), shows their output, then the summary and failures. Exits 1 when any failed.
func testCommand() {
    let cwd = FileManager.default.currentDirectoryPath
    let root: String
    if let name = words.first { root = chosenStack(name).root }
    else {
        // The saved project this folder is in, else the folder itself.
        let saved = StackFile.load().filter { cwd == $0.root || cwd.hasPrefix($0.root + "/") }.max { $0.root.count < $1.root.count }
        root = saved?.root ?? cwd
    }
    var plans = TestDetect.plans(root)
    if plans.isEmpty { fail("No tests found in \(root). Set the command on the project's Tests tab in Devtop.", 2) }
    // Inside one app's folder: only that app.
    if words.first == nil, let mine = plans.filter({ !$0.folder.isEmpty && (cwd == root + "/" + $0.folder || cwd.hasPrefix(root + "/" + $0.folder + "/")) }).first {
        plans = [mine]
    }
    let failedOnly = args.contains("--failed")
    let last = TestFile.results()
    var anyFailed = false, ran = 0
    for plan in plans {
        let key = TestFile.key(root, plan.folder)
        var only: [TestFailure] = []
        let label = (root as NSString).lastPathComponent + (plan.folder.isEmpty ? "" : "/" + plan.folder)
        if failedOnly {
            only = last[key]?.report?.failures ?? []
            if only.isEmpty { print("\(label): no failures from the last run."); continue }
            if !plan.rerunsFailures { print("\(label): \(plan.tool.name) can't re-run single tests; running them all."); only = [] }
            else if !plan.filters(only) { print("\(label): the earlier failures can't be picked out one by one; running all the tests."); only = [] }
        }
        let job = TestJob(plan: plan, root: root, only: only)
        signal(SIGINT, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        src.setEventHandler { job.cancel() }
        src.resume()
        let r = job.run { print($0); fflush(stdout) }
        src.cancel()
        ran += 1
        print("")
        if r.cancelled { print("\(label): stopped."); exit(130) }
        // Re-running only the failures keeps the full run's other results.
        let keep = r.merged(after: last[key]?.report)
        TestFile.save(keep)
        let head = keep.report.map { $0.summary } ?? (r.status == 0 ? "passed" : r.status == nil ? "didn't start" : "failed (exit \(r.status!))")
        print("\(keep.ok ? "✓" : "✗") \(label): \(head) in \(r.took)\(r.onlyFailed ? " (earlier failures only)" : "")")
        if let note = keep.note { print("  " + note) }
        for f in keep.report?.failures ?? [] {
            print("  ✗ \(f.suite.isEmpty || f.name.contains(f.suite) ? f.name : f.shownSuite(in: root) + " › " + f.name)")
            if let at = f.location(in: root) { print("    \(at)") }
            for l in f.message.split(whereSeparator: \.isNewline).prefix(3) { print("    " + l) }
        }
        if !keep.ok { anyFailed = true }
    }
    if ran == 0 { exit(0) }
    exit(anyFailed ? 1 : 0)
}
