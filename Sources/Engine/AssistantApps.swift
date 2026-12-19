import Foundation

/// Apps that can use Devtop's tools through `devtop mcp`: where each keeps its list of tool servers, whether it is on
/// this Mac, and adding Devtop to it or taking it out again. Other entries in their settings are kept as they are.
public struct AssistantApp: Sendable, Identifiable, Hashable {
    public enum Format: Sendable, Hashable {
        case json(key: String, typed: Bool)   // { key: { "devtop": { "command": …, "args": ["mcp"] } } }; typed adds "type": "stdio"
        case toml                             // [mcp_servers.devtop]
        case command                          // the app's own command line adds and removes it
    }
    public let id: String, name: String, symbol: String
    public let config: String                 // the settings file, relative to home
    public let format: Format
    public let installed: [String]            // any of these existing (relative to home, or absolute) means it is on this Mac
    public var restart: String?               // what the person does after connecting

    public static let server = "devtop"

    public static let all: [AssistantApp] = [
        .init(id: "claude-code", name: "Claude Code", symbol: "terminal", config: ".claude.json", format: .command,
              installed: [".local/bin/claude", ".claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"], restart: "Start a new session to use it."),
        .init(id: "claude-desktop", name: "Claude Desktop", symbol: "bubble.left.and.text.bubble.right",
              config: "Library/Application Support/Claude/claude_desktop_config.json", format: .json(key: "mcpServers", typed: false),
              installed: ["/Applications/Claude.app", "Applications/Claude.app"], restart: "Quit and reopen it to use it."),
        .init(id: "codex", name: "Codex", symbol: "chevron.left.forwardslash.chevron.right", config: ".codex/config.toml", format: .toml,
              installed: [".codex", "/Applications/Codex.app", "/opt/homebrew/bin/codex", "/usr/local/bin/codex"], restart: "Start a new session to use it."),
        .init(id: "cursor", name: "Cursor", symbol: "cursorarrow.rays", config: ".cursor/mcp.json", format: .json(key: "mcpServers", typed: false),
              installed: ["/Applications/Cursor.app", "Applications/Cursor.app", ".cursor"], restart: "Turn it on under Cursor Settings › MCP if Cursor asks."),
        .init(id: "gemini", name: "Gemini CLI", symbol: "sparkle", config: ".gemini/settings.json", format: .json(key: "mcpServers", typed: false),
              installed: [".gemini", "/opt/homebrew/bin/gemini", "/usr/local/bin/gemini"], restart: "Start a new session to use it."),
        .init(id: "windsurf", name: "Windsurf", symbol: "wind", config: ".codeium/windsurf/mcp_config.json", format: .json(key: "mcpServers", typed: false),
              installed: ["/Applications/Windsurf.app", ".codeium/windsurf"], restart: "Refresh its MCP list to use it."),
        .init(id: "vscode", name: "VS Code", symbol: "curlybraces", config: "Library/Application Support/Code/User/mcp.json", format: .json(key: "servers", typed: true),
              installed: ["/Applications/Visual Studio Code.app", "Library/Application Support/Code/User"], restart: "Start it from the MCP list in Copilot's agent mode."),
    ]

    public func path(home: String) -> String { home + "/" + config }
    public func isInstalled(home: String) -> Bool {
        installed.contains { FileManager.default.fileExists(atPath: $0.hasPrefix("/") ? $0 : home + "/" + $0) }
    }
    /// The Claude Code binary, for `.command`.
    func binary(home: String) -> String? {
        installed.map { $0.hasPrefix("/") ? $0 : home + "/" + $0 }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

public enum AssistantLink {
    public enum State: Sendable, Equatable {
        case notInstalled, available, connected
        case elsewhere(String)   // set up, but with a different devtop (an old copy, or one from dist/)
    }
    public struct Failure: Error, LocalizedError {
        public let message: String
        public var errorDescription: String? { message }
    }

    public static func state(_ app: AssistantApp, binary: String, home: String = NSHomeDirectory()) -> State {
        let entry = current(app, home: home)
        if let entry { return entry == binary ? .connected : .elsewhere(entry) }
        return app.isInstalled(home: home) ? .available : .notInstalled
    }

    /// The command its Devtop entry runs, if it has one.
    public static func current(_ app: AssistantApp, home: String = NSHomeDirectory()) -> String? {
        let path = app.path(home: home)
        switch app.format {
        case .json, .command:
            // Claude Code keeps its user-wide servers in ~/.claude.json under mcpServers too.
            var key = "mcpServers"
            if case .json(let k, _) = app.format { key = k }
            guard let d = FileManager.default.contents(atPath: path), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let s = (o[key] as? [String: Any])?[AssistantApp.server] as? [String: Any] else { return nil }
            return s["command"] as? String
        case .toml:
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
            let lines = text.components(separatedBy: "\n")
            guard let i = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "[mcp_servers.\(AssistantApp.server)]" }) else { return nil }
            for l in lines[(i + 1)...] {
                let t = l.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("[") { break }
                if t.hasPrefix("command"), let q = t.firstIndex(of: "\""), let e = t.lastIndex(of: "\""), q < e {
                    return String(t[t.index(after: q)..<e]).replacingOccurrences(of: "\\\\", with: "\\")
                }
            }
            return nil
        }
    }

    /// Adds (or points again at `binary`) Devtop's entry. The settings file is copied to `<file>.before-devtop` the
    /// first time Devtop changes it.
    public static func connect(_ app: AssistantApp, binary: String, home: String = NSHomeDirectory(),
                               run: (String, [String]) -> (Int32, String) = AssistantLink.run) throws {
        switch app.format {
        case .command:
            guard let claude = app.binary(home: home) else { throw Failure(message: "\(app.name) isn't installed.") }
            if current(app, home: home) != nil { _ = run(claude, ["mcp", "remove", "--scope", "user", AssistantApp.server]) }
            let (code, out) = run(claude, ["mcp", "add", "--scope", "user", AssistantApp.server, "--", binary, "mcp"])
            if code != 0 { throw Failure(message: "\(app.name) said: \(out.trimmingCharacters(in: .whitespacesAndNewlines))") }
        case .json(let key, let typed):
            var entry: [String: Any] = ["command": binary, "args": ["mcp"]]
            if typed { entry["type"] = "stdio" }
            try editJSON(app.path(home: home)) { o in
                var servers = o[key] as? [String: Any] ?? [:]
                servers[AssistantApp.server] = entry
                o[key] = servers
            }
        case .toml:
            let path = app.path(home: home)
            var text = removeTOML((try? String(contentsOfFile: path, encoding: .utf8)) ?? "")
            if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
            if !text.isEmpty && !text.hasSuffix("\n\n") { text += "\n" }
            let quoted = binary.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            text += "[mcp_servers.\(AssistantApp.server)]\ncommand = \"\(quoted)\"\nargs = [\"mcp\"]\n"
            try write(text, to: path)
        }
        // Apps that read skills get the one on working through Devtop.
        DevtopSkill.install(app.id, home: home)
    }

    public static func disconnect(_ app: AssistantApp, home: String = NSHomeDirectory(),
                                  run: (String, [String]) -> (Int32, String) = AssistantLink.run) throws {
        switch app.format {
        case .command:
            guard let claude = app.binary(home: home) else { return }
            let (code, out) = run(claude, ["mcp", "remove", "--scope", "user", AssistantApp.server])
            if code != 0 && current(app, home: home) != nil { throw Failure(message: "\(app.name) said: \(out.trimmingCharacters(in: .whitespacesAndNewlines))") }
        case .json(let key, _):
            guard FileManager.default.fileExists(atPath: app.path(home: home)) else { return }
            try editJSON(app.path(home: home)) { o in
                guard var servers = o[key] as? [String: Any] else { return }
                servers[AssistantApp.server] = nil
                o[key] = servers
            }
        case .toml:
            let path = app.path(home: home)
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
            try write(removeTOML(text), to: path)
        }
        DevtopSkill.remove(app.id, home: home)
    }

    /// The settings without Devtop's table (and any of its sub-tables, such as its env).
    static func removeTOML(_ text: String) -> String {
        var out: [String] = [], skipping = false
        let me = "[mcp_servers.\(AssistantApp.server)"
        for l in text.components(separatedBy: "\n") {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") { skipping = t == me + "]" || t.hasPrefix(me + ".") }
            if !skipping { out.append(l) }
        }
        var s = out.joined(separator: "\n")
        while s.hasSuffix("\n\n") { s.removeLast() }
        return s
    }

    static func editJSON(_ path: String, _ change: (inout [String: Any]) -> Void) throws {
        var o: [String: Any] = [:]
        if let d = FileManager.default.contents(atPath: path), !d.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) {
            guard let parsed = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
                throw Failure(message: "\((path as NSString).lastPathComponent) has something Devtop can't read (comments, perhaps), so Devtop left it alone. Add Devtop to it by hand.")
            }
            o = parsed
        }
        change(&o)
        let d = try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try write(String(decoding: d, as: UTF8.self) + "\n", to: path)
    }

    static func write(_ text: String, to path: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if fm.fileExists(atPath: path), !fm.fileExists(atPath: path + ".before-devtop") { try? fm.copyItem(atPath: path, toPath: path + ".before-devtop") }
        // Keep the file's permissions (some hold API keys and are private to the person).
        let mode = (try? fm.attributesOfItem(atPath: path)[.posixPermissions]) as? NSNumber
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        if let mode { try? fm.setAttributes([.posixPermissions: mode], ofItemAtPath: path) }
    }

    /// What to paste into an app Devtop doesn't set up itself.
    public static func snippet(binary: String) -> String {
        "\"\(AssistantApp.server)\": { \"command\": \"\(binary)\", \"args\": [\"mcp\"] }"
    }

    public static func run(_ tool: String, _ args: [String]) -> (Int32, String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return (1, error.localizedDescription) }
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: out, as: UTF8.self))
    }
}
