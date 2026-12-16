import Foundation

/// A service managed by `brew services`, such as PostgreSQL, Redis or nginx.
public struct BrewService: Identifiable, Sendable, Equatable {
    public let name: String, status: String
    public let running: Bool
    public let user: String?          // who started it; "root" means it was started with sudo
    public let pid: Int32?, exitCode: Int?
    public let command: String?, log: String?, errorLog: String?
    public var id: String { name }
    /// Started with sudo, so only `sudo brew services` can stop it.
    public var asRoot: Bool { user == "root" }
    public var failed: Bool { status == "error" }
    public init(name: String, status: String, running: Bool, user: String? = nil, pid: Int32? = nil, exitCode: Int? = nil, command: String? = nil, log: String? = nil, errorLog: String? = nil) {
        self.name = name; self.status = status; self.running = running; self.user = user; self.pid = pid; self.exitCode = exitCode
        self.command = command; self.log = log; self.errorLog = errorLog
    }
}

/// Runs Homebrew's own `brew services`. brew is slow (about a second), so callers keep it off the main thread.
public enum Brew {
    /// Looked up each time, so installing Homebrew while Devtop is open is noticed.
    public static var path: String? { ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) } }
    public static let site = URL(string: "https://brew.sh")!
    /// The lines of a failed brew run worth showing: its errors, or else the end of what it printed.
    public static func failure(_ errors: String, _ output: String) -> String {
        let lines = (errors + "\n" + output).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let errs = lines.filter { $0.hasPrefix("Error:") || $0.lowercased().contains("error") }
        return (errs.isEmpty ? Array(lines.suffix(3)) : Array(errs.prefix(3))).joined(separator: "\n")
    }
    public static var installed: Bool { path != nil }
    /// Where Homebrew keeps its formulas: /opt/homebrew on Apple silicon, /usr/local on Intel.
    public static var prefix: String { path.map { (($0 as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent } ?? "/opt/homebrew" }

    /// Every service with its status, process and log files; nil if brew couldn't be run.
    public static func services() -> [BrewService]? {
        guard let r = run(["services", "info", "--all", "--json"], timeout: 20), r.status == 0 else { return nil }
        return parse(Data(r.output.utf8))
    }
    /// The output of `brew services info --all --json`.
    public static func parse(_ data: Data) -> [BrewService]? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return list.compactMap { s in
            guard let name = s["name"] as? String else { return nil }
            return BrewService(name: name, status: s["status"] as? String ?? "none", running: s["running"] as? Bool ?? false,
                               user: s["user"] as? String, pid: (s["pid"] as? Int).map(Int32.init), exitCode: s["exit_code"] as? Int,
                               command: s["command"] as? String, log: s["log_path"] as? String, errorLog: s["error_log_path"] as? String)
        }.sorted { ($0.running ? 0 : 1, $0.name) < ($1.running ? 0 : 1, $1.name) }
    }

    public enum Action: String, Sendable { case start, stop, restart }
    /// Returns nil on success, or what brew said went wrong.
    public static func perform(_ action: Action, _ name: String) -> String? {
        guard let r = run(["services", action.rawValue, name], timeout: 60) else { return "Homebrew could not be run." }
        guard r.status != 0 else { return nil }
        let said = r.errors.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.last
        return said.map { $0.replacingOccurrences(of: "Error: ", with: "") } ?? "brew services \(action.rawValue) \(name) failed."
    }

    public static func run(_ args: [String], timeout: Double, env extra: [String: String] = [:]) -> (status: Int32, output: String, errors: String)? {
        guard let path else { return nil }
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        p.environment = ["HOME": NSHomeDirectory(), "USER": NSUserName(), "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                         "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1", "HOMEBREW_NO_ENV_HINTS": "1", "HOMEBREW_NO_COLOR": "1"].merging(extra) { $1 }
        p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let kill = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        // Read stderr alongside stdout so neither pipe fills up and blocks brew.
        final class Box: @unchecked Sendable { var data = Data() }
        let e = Box(), g = DispatchGroup()
        g.enter(); DispatchQueue.global().async { e.data = err.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        g.wait(); p.waitUntilExit(); kill.cancel()
        return (p.terminationStatus, String(decoding: d, as: UTF8.self), String(decoding: e.data, as: UTF8.self))
    }
}
