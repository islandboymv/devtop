import Foundation

/// A Laravel app's failed jobs and scheduled tasks, read through artisan.
public enum LaravelJobs {
    public struct Failed: Sendable, Equatable, Identifiable {
        public let id: String, at: String, queue: String, job: String
        public init(id: String, at: String, queue: String, job: String) { self.id = id; self.at = at; self.queue = queue; self.job = job }
    }
    public struct Task: Sendable, Equatable, Identifiable {
        public let cron: String, command: String, next: String
        public init(cron: String, command: String, next: String) { self.cron = cron; self.command = command; self.next = next }
        public var id: String { cron + command }
    }

    /// The project's Laravel apps, as folders relative to it: "" when the project is one itself, "shop-backend" when the
    /// app sits beside its front end.
    public static func folders(_ root: String) -> [String] {
        let fm = FileManager.default
        return ([""] + StackSuggest.subfolders(root)).filter { fm.fileExists(atPath: path(root, $0) + "/artisan") }
    }
    public static func path(_ root: String, _ folder: String) -> String { folder.isEmpty ? root : root + "/" + folder }

    /// The app runs its jobs as they're sent (QUEUE_CONNECTION=sync), so a queue worker would have nothing to do.
    public static func runsAtOnce(_ dir: String) -> Bool {
        let text = (try? String(contentsOfFile: dir + "/.env", encoding: .utf8)) ?? ""
        return text.split(whereSeparator: \.isNewline).last { $0.hasPrefix("QUEUE_CONNECTION=") }
            .map { $0.dropFirst("QUEUE_CONNECTION=".count).split(separator: "#").first?.trimmingCharacters(in: CharacterSet(charactersIn: " \"'\t")) == "sync" } ?? false
    }
    /// The saved part that runs an app's queue worker or scheduler.
    public static func runner(_ words: [String], folder: String, in stack: Stack?) -> StackPart? {
        stack?.parts.first { p in p.folder == folder && words.contains { p.command.contains($0) } }
            // Saved at the project's root with a cd into the app, or the other way round.
            ?? stack?.parts.first { p in words.contains { p.command.contains($0) } && (folder.isEmpty || p.folder.isEmpty && p.command.contains(folder)) }
    }
    public static let workerWords = ["queue:work", "queue:listen", "artisan horizon"], schedulerWords = ["schedule:work"]

    /// `php artisan queue:failed`, in Laravel's current dotted layout or the older table.
    public static func parseFailed(_ out: String) -> [Failed] {
        var list: [Failed] = []
        let dotted = try! NSRegularExpression(pattern: #"^\s*(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\s+(\S+)\s+\.*\s*(\S+@\S+)\s+(\S+)\s*$"#)
        for line in out.components(separatedBy: "\n") {
            let ns = NSRange(line.startIndex..., in: line)
            if let m = dotted.firstMatch(in: line, range: ns) {
                func g(_ i: Int) -> String { Range(m.range(at: i), in: line).map { String(line[$0]) } ?? "" }
                list.append(Failed(id: g(2), at: g(1), queue: g(3), job: g(4)))
            } else if line.hasPrefix("|") {
                let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.count >= 5, cells[0] != "ID" { list.append(Failed(id: cells[0], at: cells[4], queue: cells[1] + "@" + cells[2], job: cells[3])) }
            }
        }
        return list
    }
    /// `php artisan schedule:list`.
    public static func parseSchedule(_ out: String) -> [Task] {
        let re = try! NSRegularExpression(pattern: #"^\s*((?:\S+\s+){4}\S+)\s+(.+?)\s+(?:\.{2,}\s*)?Next Due:\s*(.+?)\s*$"#)
        return out.components(separatedBy: "\n").compactMap { line in
            guard let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
            func g(_ i: Int) -> String { Range(m.range(at: i), in: line).map { String(line[$0]) } ?? "" }
            return Task(cron: g(1), command: g(2).replacingOccurrences(of: "php artisan ", with: ""), next: g(3))
        }
    }

    public static func failed(_ root: String) -> [Failed] { parseFailed(artisan(root, "queue:failed")) }
    public static func schedule(_ root: String) -> [Task] { parseSchedule(artisan(root, "schedule:list")) }
    public static func retryAll(_ root: String) -> String { artisan(root, "queue:retry all") }
    public static func retry(_ root: String, _ id: String) -> String { artisan(root, "queue:retry " + Shell.quote(id)) }
    public static func flush(_ root: String) -> String { artisan(root, "queue:flush") }

    public static func artisan(_ root: String, _ args: String) -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = Shell.userArgs("cd \(Shell.quote(root)) && " + Runtimes.shellPrefix(for: root) + "php artisan " + args + " --no-ansi --no-interaction 2>&1")
        p.standardOutput = out; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let t = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: t)
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); t.cancel()
        return String(decoding: d, as: UTF8.self)
    }
}
