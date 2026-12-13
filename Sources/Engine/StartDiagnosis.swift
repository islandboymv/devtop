import Foundation

/// Why a server stopped or won't start, read from the last lines of its output, with the fix when there is a known one.
public enum StartDiagnosis {
    public enum Fix: Sendable, Equatable {
        case command(String)          // run in the part's folder, then start again
        case anotherPort              // its port is taken
        case startService(UInt16)     // a database or cache it needs isn't running on this port
        case createDatabase(String)
    }
    public struct Finding: Sendable, Equatable {
        public let title: String, detail: String
        public let fix: Fix?
        public init(title: String, detail: String, fix: Fix?) { self.title = title; self.detail = detail; self.fix = fix }
        public var fixTitle: String? {
            switch fix {
            case .command(let c): c.contains("install") || c.contains("sync") ? "Install and Start" : c.contains("key:generate") ? "Generate Key and Start" : c.contains("migrate") ? "Migrate and Start" : "Fix and Start"
            case .anotherPort: "Use Another Port"
            case .startService: "Start It"
            case .createDatabase: "Create It"
            case nil: nil
            }
        }
    }

    /// The first known cause in the output, most specific first.
    public static func diagnose(_ lines: [String], root: String) -> Finding? {
        let text = lines.suffix(60).joined(separator: "\n")
        func has(_ p: String) -> Bool { text.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
        func match(_ p: String) -> [String] {
            guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]),
                  let m = re.matches(in: text, range: NSRange(text.startIndex..., in: text)).last else { return [] }
            return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
        }
        let fm = FileManager.default
        func exists(_ f: String) -> Bool { fm.fileExists(atPath: root + "/" + f) }

        if has("EADDRINUSE|address already in use|Failed to listen on|port \\d+ is (already )?in use|Address in use") {
            return Finding(title: "Its port is taken", detail: "Something else is already listening on the port it wants.", fix: .anotherPort)
        }
        if has("No application encryption key has been specified") {
            return Finding(title: "Laravel has no app key", detail: "APP_KEY in .env is empty.", fix: .command("php artisan key:generate"))
        }
        if has("vendor/autoload\\.php") {
            return Finding(title: "PHP packages aren't installed", detail: "The vendor folder is missing.", fix: .command("composer install"))
        }
        let refused = match("(?:ECONNREFUSED|Connection refused|connect(?:ion|ing)? to|could not connect to server).{0,80}?(?:127\\.0\\.0\\.1|localhost|::1)[:\\s,]+(?:port )?(\\d{2,5})")
        if refused.count == 2, let port = UInt16(refused[1]) {
            let what = [5432: "PostgreSQL", 3306: "MySQL", 6379: "Redis", 27017: "MongoDB", 11211: "Memcached", 7700: "Meilisearch", 9000: "MinIO"][Int(port)] ?? "The service"
            return Finding(title: "\(what) on port \(port) isn't running", detail: "It needs it to start.", fix: .startService(port))
        }
        if has("SQLSTATE\\[HY000\\] \\[2002\\]") {
            return Finding(title: "Its database isn't running", detail: "MySQL or PostgreSQL refused the connection.", fix: nil)
        }
        let unknownDB = match("(?:Unknown database '([\\w-]+)'|database \"([\\w-]+)\" does not exist)")
        if unknownDB.count == 3, let name = [unknownDB[1], unknownDB[2]].first(where: { !$0.isEmpty }) {
            return Finding(title: "The database \(name) doesn't exist", detail: "It's named in .env but hasn't been created.", fix: .createDatabase(name))
        }
        if has("Base table or view not found|relation \"[\\w.]+\" does not exist|no such table") {
            return Finding(title: "Migrations haven't run", detail: "A table it uses is missing.", fix: exists("artisan") ? .command("php artisan migrate --force") : exists("manage.py") ? .command("python manage.py migrate") : nil)
        }
        if has("Cannot find module|command not found: (next|vite|nuxt|astro|tsx|nodemon)|sh: (next|vite|nuxt|astro|tsx|nodemon): command not found|ERR_MODULE_NOT_FOUND") {
            return Finding(title: "JavaScript packages aren't installed", detail: "node_modules is missing or out of date.", fix: .command(nodeInstall(root)))
        }
        if has("ModuleNotFoundError: No module named|ImportError: No module named") {
            let cmd = exists("uv.lock") ? "uv sync" : exists("poetry.lock") ? "poetry install" : exists("requirements.txt") ? (exists(".venv") ? ".venv/bin/pip install -r requirements.txt" : "python3 -m venv .venv && .venv/bin/pip install -r requirements.txt") : nil
            return Finding(title: "Python packages aren't installed", detail: "A module it imports is missing.", fix: cmd.map(Fix.command))
        }
        if has("Could not find gem|Bundler::GemNotFound|run `bundle install`") {
            return Finding(title: "Ruby gems aren't installed", detail: "Gems in the Gemfile are missing.", fix: .command("bundle install"))
        }
        let engine = match("(?:requires|The engine \"node\" is incompatible[^\\n]*Expected version \"|Node\\.js version )[^\\d]*(\\d+(?:\\.\\d+)*)")
        if has("Unsupported engine|engine \"node\" is incompatible|requires Node\\.js|You are using Node\\.js") {
            return Finding(title: "It needs another Node version", detail: engine.count == 2 ? "It asks for Node \(engine[1])." : "Its package.json asks for a different one.",
                           fix: engine.count == 2 ? Runtimes.installCommand("node", engine[1]).map(Fix.command) : nil)
        }
        if has("Your PHP version|requires php [><=^~]|Composer detected issues in your platform") {
            return Finding(title: "It needs another PHP version", detail: "composer.json asks for a different one.", fix: nil)
        }
        if has("storage/logs/laravel\\.log.*(Permission denied|could not be opened)|The stream or file .* could not be opened") {
            return Finding(title: "Laravel can't write its storage folder", detail: "storage/ or bootstrap/cache isn't writable.", fix: .command("chmod -R u+rwX storage bootstrap/cache"))
        }
        if has("Permission denied") && has("\\.sh|bin/") {
            return Finding(title: "A script isn't executable", detail: "Permission denied running a file.", fix: nil)
        }
        if has("ENOSPC|No space left on device") {
            return Finding(title: "The disk is full", detail: "Free some space in Storage, then start it again.", fix: nil)
        }
        if has("System limit for number of file watchers reached|EMFILE: too many open files") {
            return Finding(title: "Too many open files", detail: "The file watcher hit the system limit.", fix: nil)
        }
        let tool = match(#"(?:zsh|bash|sh)(?:: line \d+)?: (?:command not found: ([\w.@/-]+)|([\w.@/-]+): command not found)"#)
        if tool.count == 3, let name = [tool[1], tool[2]].first(where: { !$0.isEmpty }) {
            return Finding(title: "\(name) isn't installed", detail: "Its command runs \(name), which this Mac's shell can't find.", fix: nil)
        }
        let file = match(#"can't open file '([^']+)'|Cannot find module '([^']+)'|(\S+): No such file or directory"#)
        if file.count == 4, let f = file[1...].first(where: { !$0.isEmpty }) {
            let short = f.hasPrefix(root + "/") ? String(f.dropFirst(root.count + 1)) : f
            return Finding(title: "A file it runs is missing", detail: "\(short) doesn't exist. Check the part's command and folder.", fix: nil)
        }
        return nil
    }

    public static func nodeInstall(_ root: String) -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: root + "/pnpm-lock.yaml") { return "pnpm install" }
        if fm.fileExists(atPath: root + "/yarn.lock") { return "yarn install" }
        if fm.fileExists(atPath: root + "/bun.lockb") || fm.fileExists(atPath: root + "/bun.lock") { return "bun install" }
        return "npm install"
    }
}

/// How long to wait before restarting a server that keeps crashing: 2 s, 5 s, 15 s, then give up until it has
/// stayed up for five minutes.
public struct RestartBackoff: Sendable {
    public static let delays: [TimeInterval] = [2, 5, 15]
    public static let calm: TimeInterval = 300
    public private(set) var attempts: [Date] = []
    public init() {}
    /// The delay before the next try, or nil when it has failed too often.
    public mutating func next(now: Date = Date()) -> TimeInterval? {
        attempts = attempts.filter { now.timeIntervalSince($0) < Self.calm }
        guard attempts.count < Self.delays.count else { return nil }
        defer { attempts.append(now) }
        return Self.delays[attempts.count]
    }
}
