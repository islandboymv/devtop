import Foundation

/// PHP conveniences that need no change to a project: `dump()` calls caught in Devtop instead of printed into the
/// page, and Xdebug switched on for one part at a time. Both are set up as a part starts, through environment
/// variables and an extra ini folder that only that process reads (Herd's PHP through its own variable, any other PHP
/// through PHP_INI_SCAN_DIR). Herd's own settings, php.ini and the project's files are never touched.
public enum PHPDev {
    /// Where `dump()` sends to (registered in the port registry).
    public static let dumpPort: UInt16 = 8139
    public static var dumpHost: String { "127.0.0.1:\(dumpPort)" }
    public static var folder: String { Paths.support + "/php" }
    static let herdConfig = NSHomeDirectory() + "/Library/Application Support/Herd/config/php"
    static let herdXdebug = "/Applications/Herd.app/Contents/Resources/xdebug"

    /// Whether `dump()` calls go to Devtop. Read as each part starts.
    /// Where the settings below live: the app's own defaults, or a test's private set.
    nonisolated(unsafe) public static var defaults = UserDefaults.standard
    public static var catchDumps: Bool { defaults.bool(forKey: "catchDumps") }
    /// Parts to start with Xdebug, as "root|part".
    public static var xdebugParts: Set<String> { Set(defaults.stringArray(forKey: "xdebugParts") ?? []) }
    public static func key(_ root: String, _ part: String) -> String { root + "|" + part }
    public static func setXdebug(_ on: Bool, root: String, part: String) {
        var s = xdebugParts
        if on { s.insert(key(root, part)) } else { s.remove(key(root, part)) }
        defaults.set(s.sorted(), forKey: "xdebugParts")
    }
    /// The xdebug.so to load for a part whose PHP isn't Herd's and doesn't load Xdebug itself, as "root|part".
    public static var xdebugFiles: [String: String] { (defaults.dictionary(forKey: "xdebugFiles") as? [String: String]) ?? [:] }
    public static func setXdebugFile(_ so: String?, root: String, part: String) {
        var d = xdebugFiles; d[key(root, part)] = so
        defaults.set(d, forKey: "xdebugFiles")
    }

    /// Whether the command runs PHP: `php …`, `artisan`, `composer run`, Symfony's server, FrankenPHP, Octane.
    public static func runsPHP(_ command: String) -> Bool {
        command.range(of: #"(^|[\s/;&|(])(php|php\d+|artisan|composer|symfony|frankenphp)(\s|$)"#, options: .regularExpression) != nil
    }

    /// The PHP versions Herd has folders for ("84", "83"…).
    static func herdVersions() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: herdConfig)) ?? []).filter { $0.count == 2 && Int($0) != nil }.sorted()
    }

    /// The part as it should start: extra variables, and a shell line that points Herd's PHP at Devtop's ini folder.
    public static func prepared(_ part: StackPart, root: String) -> (prefix: String, command: String, env: [String: String]) {
        guard runsPHP(part.command) else { return ("", part.command, [:]) }
        let dumps = catchDumps, xdebug = xdebugParts.contains(key(root, part.name))
        guard dumps || xdebug else { return ("", part.command, [:]) }
        var env: [String: String] = [:], command = part.command
        if dumps {
            env["VAR_DUMPER_FORMAT"] = "server"; env["VAR_DUMPER_SERVER"] = dumpHost
        }
        if xdebug {
            env["XDEBUG_MODE"] = "debug,develop"
            env["XDEBUG_CONFIG"] = "start_with_request=yes client_host=127.0.0.1 client_port=9003"
            env["XDEBUG_SESSION"] = "devtop"
            env["PHP_IDE_CONFIG"] = "serverName=\((root as NSString).lastPathComponent)"
        }
        // `artisan serve` drops all but a few variables on the way to its PHP server; Xdebug's are among those kept.
        // Herd's PHP gets the dump settings from the prepend file below, which also reaches an `artisan serve` run
        // inside `composer run dev`; any other PHP gets them by serving without the reloader.
        let versions = herdVersions()
        var lines: [String] = []
        // Any other PHP (Homebrew's): Xdebug from its own extension folder, loaded through an extra scan folder.
        // The empty entry first keeps PHP's usual folder; Herd's PHP ignores this variable.
        var scanned = false
        if xdebug, let so = xdebugFiles[key(root, part.name)], FileManager.default.fileExists(atPath: so),
           let d = write("api-" + ((so as NSString).deletingLastPathComponent as NSString).lastPathComponent, "xdebug", ini: "zend_extension=\"\(so)\"") {
            lines.append("export PHP_INI_SCAN_DIR=\"${PHP_INI_SCAN_DIR}:\(dq(d))\"")
            scanned = true
        }
        if (dumps && versions.isEmpty) || scanned, command.contains("artisan serve"), !command.contains("--no-reload") {
            command = command.replacingOccurrences(of: "artisan serve", with: "artisan serve --no-reload")
        }
        for v in versions {
            var dirs: [String] = []
            if dumps, let d = write(v, "dumps", ini: "auto_prepend_file=\"\(folder)/dumps.php\"") { dirs.append(d) }
            let so = "\(herdXdebug)/xdebug-\(v)-arm64.so"
            if xdebug, FileManager.default.fileExists(atPath: so), let d = write(v, "xdebug", ini: "zend_extension=\"\(so)\"") { dirs.append(d) }
            guard !dirs.isEmpty else { continue }
            let name = "HERD_PHP_\(v)_INI_SCAN_DIR"
            lines.append("export \(name)=\"${\(name):-\(dq(herdConfig + "/" + v + "/"))}:\(dirs.map(dq).joined(separator: ":"))\"")
        }
        if dumps, !versions.isEmpty { writePrepend() }
        return (lines.isEmpty ? "" : lines.joined(separator: "; ") + "; ", command, env)
    }

    /// Text safe inside double quotes in a shell.
    static func dq(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "\\$").replacingOccurrences(of: "`", with: "\\`")
    }

    private static func write(_ version: String, _ kind: String, ini: String) -> String? {
        let dir = "\(folder)/\(version)-\(kind)"
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try (ini + "\n").write(toFile: dir + "/devtop-\(kind).ini", atomically: true, encoding: .utf8)
            return dir
        } catch { return nil }
    }
    private static func writePrepend() {
        let php = """
        <?php
        // Added by Devtop to PHP it starts while dumps are caught: dump() goes to Devtop rather than into the page.
        if (!isset($_SERVER['VAR_DUMPER_FORMAT'])) { $_SERVER['VAR_DUMPER_FORMAT'] = 'server'; $_SERVER['VAR_DUMPER_SERVER'] = '\(dumpHost)'; }

        """
        try? php.write(toFile: folder + "/dumps.php", atomically: true, encoding: .utf8)
    }

    // MARK: Xdebug

    public enum XdebugState: Equatable, Sendable {
        case loaded(String)            // already part of PHP; its version
        case herd(String)              // Herd ships it for this PHP; Devtop loads it for the part
        case available(String, so: String)        // installed for this PHP but not switched on; Devtop loads it for the part
        case installable(String, pecl: String)    // Homebrew's PHP without it: pecl can build it
        case missing(String)           // PHP x.y without Xdebug
        case noPHP
    }
    /// What Xdebug looks like for the PHP a project runs with.
    public static func xdebug(root: String, path: String?) -> XdebugState {
        let script = #"echo PHP_MAJOR_VERSION.PHP_MINOR_VERSION, "\t", phpversion('xdebug') ?: '-', "\t", ini_get('extension_dir'), "\t", PHP_BINARY;"#
        guard let out = output(Shell.userArgs("cd \(Shell.quote(root)) && \(Runtimes.shellPrefix(for: root))php -r \(Shell.quote(script))"), path: path) else { return .noPHP }
        return xdebugState(out, brewPrefix: Brew.installed ? Brew.prefix : nil)
    }
    /// The state from what the check printed: version, Xdebug's version or "-", extension folder and PHP's path, by tabs.
    static func xdebugState(_ out: String, brewPrefix: String?, fm: FileManager = .default) -> XdebugState {
        let f = out.components(separatedBy: "\t")
        guard f.count == 4 else { return .noPHP }
        if f[1] != "-" { return .loaded(f[1]) }
        let dotted = f[0].count == 2 ? "\(f[0].first!).\(f[0].last!)" : f[0]
        if f[3].contains("/Herd/") { return fm.fileExists(atPath: "\(herdXdebug)/xdebug-\(f[0])-arm64.so") ? .herd(dotted) : .missing(dotted) }
        let so = f[2] + "/xdebug.so"
        if !f[2].isEmpty, fm.fileExists(atPath: so) { return .available(dotted, so: so) }
        let binary = URL(fileURLWithPath: f[3]).resolvingSymlinksInPath().path
        let pecl = (binary as NSString).deletingLastPathComponent + "/pecl"
        if let brewPrefix, binary.hasPrefix(brewPrefix + "/"), fm.isExecutableFile(atPath: pecl) { return .installable(dotted, pecl: pecl) }
        return .missing(dotted)
    }

    /// Builds Xdebug for Homebrew's PHP with its own pecl, leaving php.ini as it is (so Xdebug stays off until a part
    /// asks for it). Returns the xdebug.so, or what went wrong.
    public static func installXdebug(pecl: String) -> Result<String, XdebugInstallError> {
        let q = Shell.quote(pecl)
        // phpize needs autoconf; `-d php_ini=` stops pecl adding zend_extension to php.ini.
        let script = "(command -v autoconf >/dev/null 2>&1 || brew list autoconf >/dev/null 2>&1 || brew install autoconf) && printf '\\n' | \(q) -d php_ini= install xdebug; \(q) config-get ext_dir"
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = Shell.userArgs(script)
        p.standardOutput = out; p.standardError = out; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return .failure(.init(message: "pecl couldn't be run.")) }
        let kill = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 900, execute: kill)
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit(); kill.cancel()
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        if let dir = lines.last, FileManager.default.fileExists(atPath: dir + "/xdebug.so") { return .success(dir + "/xdebug.so") }
        let errs = lines.filter { $0.uppercased().hasPrefix("ERROR") || $0.lowercased().contains("error:") }
        return .failure(.init(message: (errs.isEmpty ? Array(lines.suffix(3)) : Array(errs.prefix(3))).joined(separator: "\n")))
    }
    public struct XdebugInstallError: Error { public let message: String }

    static func output(_ args: [String], path: String?) -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = args
        var env = ProcessInfo.processInfo.environment; if let path { env["PATH"] = path }
        p.environment = env
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return p.terminationStatus == 0 ? String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    // MARK: Dumps

    /// The catcher: listens where `dump()` sends, using the var-dumper of a project that has it, and prints one JSON
    /// line per dump. Each line is also added to `dumpLog` beside it, so `devtop mcp` can read what was caught.
    public static let catcher = #"""
    <?php
    // Devtop's dump catcher: prints each dump() it receives as one line of JSON, and keeps it in dumps.jsonl beside
    // this file (the older half in dumps-older.jsonl), so Devtop's tools can read the latest dumps.
    require $argv[1];
    use Symfony\Component\VarDumper\Server\DumpServer;
    use Symfony\Component\VarDumper\Dumper\CliDumper;
    $server = new DumpServer($argv[2]);
    $server->start();
    echo json_encode(['ready' => true]), "\n";
    $cli = new CliDumper();
    $cli->setColors(false);
    $server->listen(function ($data, array $context, int $client) use ($cli) {
        $out = ['time' => $context['timestamp'] ?? microtime(true), 'text' => $cli->dump($data, true)];
        if (method_exists($data, 'getContext')) { $out['label'] = $data->getContext()['label'] ?? null; }
        if (isset($context['source'])) { $out['file'] = $context['source']['file'] ?? null; $out['line'] = $context['source']['line'] ?? null; }
        if (isset($context['request'])) { $out['method'] = $context['request']['method'] ?? null; $out['uri'] = $context['request']['uri'] ?? null; }
        if (isset($context['cli'])) { $out['command'] = $context['cli']['command_line'] ?? null; }
        $line = json_encode($out, JSON_UNESCAPED_SLASHES | JSON_INVALID_UTF8_SUBSTITUTE | JSON_PARTIAL_OUTPUT_ON_ERROR);
        echo $line, "\n";
        $log = __DIR__ . '/dumps.jsonl';
        clearstatcache(true, $log);
        if (@filesize($log) > 4194304) { @rename($log, __DIR__ . '/dumps-older.jsonl'); }
        @file_put_contents($log, $line . "\n", FILE_APPEND | LOCK_EX);
    });
    """#

    /// Where the catcher keeps the dumps it caught, one JSON line each, newest last; `dumpLogOlder` has the ones before.
    public static var dumpLog: String { folder + "/dumps.jsonl" }
    public static var dumpLogOlder: String { folder + "/dumps-older.jsonl" }

    /// The dumps the catcher kept, oldest first.
    public static func keptDumps() -> [Dump] {
        [dumpLogOlder, dumpLog].flatMap { path -> [Dump] in
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
            return text.split(separator: "\n").compactMap { Dump.parse(String($0)) }
        }
    }

    /// Forgets kept dumps, as the window's Clear does: all of them, or those `keep` says no to.
    public static func forgetDumps(keeping keep: ((Dump) -> Bool)? = nil) {
        for path in [dumpLogOlder, dumpLog] {
            guard let keep else { try? FileManager.default.removeItem(atPath: path); continue }
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let lines = text.split(separator: "\n").filter { l in Dump.parse(String(l)).map(keep) ?? false }
            try? (lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")).write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    /// A Composer autoloader that can load the dump server: the first of these projects with symfony/var-dumper.
    public static func autoload(_ roots: [String]) -> String? {
        for r in roots {
            for dir in [r] + ((try? FileManager.default.contentsOfDirectory(atPath: r)) ?? []).map({ r + "/" + $0 }) {
                if FileManager.default.fileExists(atPath: dir + "/vendor/symfony/var-dumper/Server/DumpServer.php"),
                   FileManager.default.fileExists(atPath: dir + "/vendor/autoload.php") { return dir + "/vendor/autoload.php" }
            }
        }
        return nil
    }
}

/// One `dump()` caught.
public struct Dump: Codable, Sendable, Identifiable, Hashable {
    public var id = UUID()
    public var time: Date
    public var text: String
    public var label: String?
    public var file: String?
    public var line: Int?
    public var method: String?
    public var uri: String?
    public var command: String?
    public init(time: Date, text: String, label: String? = nil, file: String? = nil, line: Int? = nil, method: String? = nil, uri: String? = nil, command: String? = nil) {
        self.time = time; self.text = text; self.label = label; self.file = file; self.line = line; self.method = method; self.uri = uri; self.command = command
    }

    /// A line the catcher printed; nil for its ready line or anything else.
    public static func parse(_ line: String) -> Dump? {
        guard let d = line.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let text = o["text"] as? String else { return nil }
        let t = (o["time"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date()
        let capped = text.count > 200_000 ? String(text.prefix(200_000)) + "\n…" : text
        return Dump(time: t, text: capped.trimmingCharacters(in: .newlines), label: o["label"] as? String, file: o["file"] as? String,
                    line: o["line"] as? Int, method: o["method"] as? String, uri: o["uri"] as? String, command: o["command"] as? String)
    }

    /// The project it came from: the longest root that holds its file.
    public func project(in roots: [String]) -> String? {
        guard let file else { return nil }
        return roots.filter { file.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }.max { $0.count < $1.count }
    }
    /// "GET /orders", "artisan migrate", or nothing.
    public var origin: String? {
        if let method, let uri { return "\(method) \(URL(string: uri)?.path ?? uri)" }
        if let command { return command.replacingOccurrences(of: #"^\S*/"#, with: "", options: .regularExpression) }
        return nil
    }
}

/// Ports Devtop itself listens on: mail catcher, dump catcher, and the local-domains proxy and DNS. Never offered to a
/// project.
public enum DevtopPorts {
    public static let own: Set<UInt16> = [8135, PHPDev.dumpPort, 8143, 8153, 8180]
}
