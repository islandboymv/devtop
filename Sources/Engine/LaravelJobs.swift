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
        let re = try! NSRegularExpression(pattern: #"^\s*((?:\S+\s+){4}\S+)\s+(.+?)\s+(?:\.+\s*)?Next Due:\s*(.+?)\s*$"#)
        return out.components(separatedBy: "\n").compactMap { line in
            guard let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
            func g(_ i: Int) -> String { Range(m.range(at: i), in: line).map { String(line[$0]) } ?? "" }
            return Task(cron: g(1), command: g(2).replacingOccurrences(of: "php artisan ", with: ""), next: g(3))
        }
    }

    /// The worker command: Horizon when the app has it (it then runs the queues itself), else queue:listen, which picks
    /// up code changes as Laravel's own `composer dev` does.
    public static func workerCommand(_ dir: String) -> String {
        let composer = (try? String(contentsOfFile: dir + "/composer.json", encoding: .utf8)) ?? ""
        return composer.contains("\"laravel/horizon\"") ? "php artisan horizon" : "php artisan queue:listen --tries=1"
    }
    /// A worker's command once it is restarted on code changes (on) or no longer (off): queue:listen boots Laravel for
    /// every job so it never runs old code, which queue:work only does when it's restarted. Other commands stay.
    public static func watched(_ command: String, _ on: Bool) -> String {
        on ? command.replacingOccurrences(of: "artisan queue:listen", with: "artisan queue:work")
           : command.replacingOccurrences(of: "artisan queue:work", with: "artisan queue:listen")
    }
    /// artisan can only run once the PHP packages are installed.
    public static func installed(_ dir: String) -> Bool { FileManager.default.fileExists(atPath: dir + "/vendor/autoload.php") }
    public static let notInstalled = "PHP packages aren't installed (no vendor folder), so artisan can't run. composer install fixes it."

    public static func failed(_ root: String) -> [Failed] { installed(root) ? parseFailed(artisan(root, "queue:failed")) : [] }
    /// The schedule as artisan reports it, or, when artisan can't run, as the code declares it.
    public static func schedule(_ root: String) -> [Task] {
        installed(root) ? parseSchedule(artisan(root, "schedule:list")) : declared(root)
    }
    /// Scheduled commands read from the code (routes/console.php, bootstrap/app.php, app/Console/Kernel.php), with how
    /// often each runs in words. `next` is empty: only artisan knows that.
    public static func declared(_ dir: String) -> [Task] {
        let files = ["routes/console.php", "bootstrap/app.php", "app/Console/Kernel.php"]
        let text = files.compactMap { try? String(contentsOfFile: dir + "/" + $0, encoding: .utf8) }
            .joined(separator: "\n").split(whereSeparator: \.isNewline)
            .filter { let x = $0.trimmingCharacters(in: .whitespaces); return !x.hasPrefix("//") && !x.hasPrefix("*") && !x.hasPrefix("#") }
            .joined(separator: "\n")
        // Each statement: from a schedule call up to its semicolon.
        let re = try! NSRegularExpression(pattern: #"(?:Schedule::|\$schedule->)(command|job|call|exec)\(([\s\S]*?);"#)
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            guard let r = Range(m.range(at: 2), in: text), let k = Range(m.range(at: 1), in: text) else { return nil }
            let body = String(text[r]), kind = String(text[k])
            let what: String
            switch kind {
            case "command", "exec":
                guard let q = body.range(of: #"^\s*['"]([^'"]+)['"]"#, options: .regularExpression) else { return nil }
                what = String(body[q]).trimmingCharacters(in: CharacterSet(charactersIn: " \n\t'\"")).replacingOccurrences(of: "php artisan ", with: "")
            case "job":
                guard let q = body.range(of: #"new\s+\\?([\w\\]+)"#, options: .regularExpression) else { return nil }
                what = String(body[q].split(separator: "\\").last ?? "").replacingOccurrences(of: "new ", with: "").trimmingCharacters(in: .whitespaces)
            default: what = "A closure"
            }
            return Task(cron: frequency(body), command: what, next: "")
        }
    }
    /// "->dailyAt('02:00')" → "daily at 02:00", "->everyFiveMinutes()" → "every five minutes", "->cron('0 * * * *')".
    static func frequency(_ body: String) -> String {
        guard let r = body.range(of: #"->(every\w+|hourly\w*|daily\w*|weekly\w*|monthly\w*|quarterly\w*|yearly\w*|twiceDaily\w*|weekdays|weekends|mondays|tuesdays|wednesdays|thursdays|fridays|saturdays|sundays|cron)\(([^)]*)\)"#, options: .regularExpression) else { return "every minute" }
        let call = String(body[r]).dropFirst(2)
        let name = String(call.prefix { $0 != "(" })
        let arg = call.drop { $0 != "(" }.dropFirst().dropLast().trimmingCharacters(in: CharacterSet(charactersIn: " '\""))
        if name == "cron" { return arg }
        var words = ""
        for c in name { if c.isUppercase { words += " " + c.lowercased() } else { words.append(c) } }
        words = words.replacingOccurrences(of: " at", with: " at")
        return arg.isEmpty ? words : words.hasSuffix(" at") ? words + " " + arg : words + " " + arg
    }
    public static func retryAll(_ root: String) -> String { artisan(root, "queue:retry all") }
    public static func retry(_ root: String, _ id: String) -> String { artisan(root, "queue:retry " + Shell.quote(id)) }
    public static func flush(_ root: String) -> String { artisan(root, "queue:flush") }

    public static func artisan(_ root: String, _ args: String) -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = Shell.checkArgs("cd \(Shell.quote(root)) && " + Runtimes.shellPrefix(for: root) + "php artisan " + args + " --no-ansi --no-interaction 2>&1")
        p.standardOutput = out; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let t = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: t)
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); t.cancel()
        return String(decoding: d, as: UTF8.self)
    }
}
