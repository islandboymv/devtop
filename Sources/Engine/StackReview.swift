import Foundation

/// Compares a saved project with what its code needs now. A project is saved once, but its code goes on: a schedule or
/// a queue is added, and Devtop itself learns to notice more. What Devtop would suggest today is compared with what is
/// saved, so anything it learns to suggest is looked for in older projects too.
public enum StackReview {
    public struct Missing: Sendable, Equatable, Identifiable {
        public let part: StackPart
        /// What goes undone without it, in a sentence.
        public let why: String
        public var id: String { key }
        /// Remembered when you say it isn't needed.
        public var key: String { part.folder + "|" + part.command.split(separator: " ").prefix(3).joined(separator: " ") }
    }
    private static let kinds: [[String]] = [LaravelJobs.schedulerWords, LaravelJobs.workerWords, ["reverb:start"]]

    /// Background parts (a scheduler, a queue worker, a websocket server) the code needs and the saved project lacks.
    /// Not what you said isn't needed, and not what another part or one of Devtop's timed tasks already does.
    public static func missing(_ s: Stack, registry: PortRegistry? = nil, taken: Set<UInt16> = [], tasks: [ScheduledTask] = TaskFile.load()) -> [Missing] {
        laravel(s, registry: registry, taken: taken, tasks: tasks) + python(s)
    }
    /// Python workers the code needs (Celery, RQ, Dramatiq, arq, Huey) in an app the project runs, with no part running them.
    static func python(_ s: Stack) -> [Missing] {
        Set(s.parts.map(\.folder)).sorted().flatMap { f -> [Missing] in
            let dir = f.isEmpty ? s.root : s.root + "/" + f
            guard PythonJobs.isApp(dir) else { return [] }
            return PythonJobs.read(dir, folder: f).runners.compactMap { r in
                guard PythonJobs.part(r, folder: f, in: s) == nil else { return nil }
                let slug = r.title.lowercased().replacingOccurrences(of: " ", with: "-")
                var name = f.isEmpty ? slug : (f as NSString).lastPathComponent + "-" + slug
                if s.parts.contains(where: { $0.name == name }) { name += "-2" }
                let m = Missing(part: StackPart(name: name, folder: f, command: r.command), why: "\(f.isEmpty ? s.name : f): \(r.why)")
                return s.notNeeded?.contains(m.key) == true ? nil : m
            }
        }
    }
    static func laravel(_ s: Stack, registry: PortRegistry?, taken: Set<UInt16>, tasks: [ScheduledTask]) -> [Missing] {
        let mine = tasks.filter { $0.root == s.root && $0.enabled }
        return StackSuggest.parts(root: s.root, registry: registry, taken: taken.union(s.parts.flatMap(\.ports))).compactMap { p in
            guard let words = kinds.first(where: { k in k.contains { p.command.contains($0) } }),
                  s.parts.contains(where: { $0.folder == p.folder }) else { return nil }
            let here = s.parts.filter { $0.folder == p.folder || $0.folder.isEmpty }
            if here.contains(where: { o in words.contains { o.command.contains($0) } }) { return nil }
            let schedule = words == LaravelJobs.schedulerWords
            // `composer run dev` starts Laravel's queue worker too, but not its scheduler.
            if !schedule, here.contains(where: { $0.command.contains("composer") && $0.command.contains("dev") }) { return nil }
            if schedule, mine.contains(where: { $0.command.contains("schedule:") && ($0.folder == p.folder || $0.folder.isEmpty) }) { return nil }
            var p = p
            if s.parts.contains(where: { $0.name == p.name }) { p.name += "-2" }
            let app = p.folder.isEmpty ? s.name : p.folder
            let m = Missing(part: p, why: schedule ? scheduleText(app, scheduled(p.folder.isEmpty ? s.root : s.root + "/" + p.folder))
                : words == LaravelJobs.workerWords ? "\(app) puts its jobs (mail, exports) on a queue, but no part works through it, so they wait" : "\(app) uses Laravel Reverb, but no part runs it, so live updates don't arrive")
            return s.notNeeded?.contains(m.key) == true ? nil : m
        }
    }
    static func scheduleText(_ app: String, _ what: [String]) -> String {
        let names = what.prefix(4).joined(separator: ", ") + (what.count > 4 ? " and \(what.count - 4) more" : "")
        return what.isEmpty ? "\(app) has scheduled tasks, but no part runs them" : "\(app) schedules \(names), but no part runs \(what.count == 1 ? "it" : "them")"
    }
    /// The commands an app schedules, as written: "groups:sync --prune".
    static func scheduled(_ dir: String) -> [String] {
        ["routes/console.php", "bootstrap/app.php", "app/Console/Kernel.php"].flatMap { f -> [String] in
            let t = (try? String(contentsOfFile: dir + "/" + f, encoding: .utf8)) ?? ""
            return t.split(whereSeparator: \.isNewline).compactMap { l -> String? in
                let x = l.trimmingCharacters(in: .whitespaces)
                guard !x.hasPrefix("//"), !x.hasPrefix("*"), !x.hasPrefix("#") else { return nil }
                return x.firstMatch(of: #/(?:Schedule::|[sS]chedule->)command\(\s*['"]([^'"]+)['"]/#).map { String($0.1) }
            }
        }
    }
    /// Parts whose folder is no longer there.
    public static func gone(_ s: Stack) -> [StackPart] {
        s.parts.filter { !$0.folder.isEmpty && !FileManager.default.fileExists(atPath: s.root + "/" + $0.folder) }
    }
}
