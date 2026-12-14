import Foundation

/// A tool that a connected app can call: a name, what it does, the arguments it takes (as JSON Schema) and the work.
public struct MCPTool: Sendable {
    public let name: String
    public let description: String
    public let schema: [String: any Sendable]
    /// Changes something (starts, stops, writes). Apps show these as actions that need the person's approval.
    public let changes: Bool
    /// How many calls of it may run at once (nil: no limit of its own). For tools that wait a long time.
    public let concurrent: Int?
    public let run: @Sendable ([String: Any], MCPCall) throws -> String
    public init(_ name: String, _ description: String, changes: Bool = false, properties: [String: [String: any Sendable]] = [:],
                required: [String] = [], run: @escaping @Sendable ([String: Any]) throws -> String) {
        self.init(name, description, changes: changes, properties: properties, required: required) { a, _ in try run(a) }
    }
    /// A tool that may take a while and should stop when the app cancels the call.
    public init(_ name: String, _ description: String, changes: Bool = false, concurrent: Int? = nil, properties: [String: [String: any Sendable]] = [:],
                required: [String] = [], run: @escaping @Sendable ([String: Any], MCPCall) throws -> String) {
        self.name = name; self.description = description; self.changes = changes; self.concurrent = concurrent; self.run = run
        schema = ["type": "object", "properties": properties, "required": required]
    }
}

/// One tools/call in progress: the app can cancel it with notifications/cancelled.
public final class MCPCall: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var onCancel: [@Sendable () -> Void] = []
    public init() {}
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    public func cancel() {
        lock.lock(); let run = cancelled ? [] : onCancel; cancelled = true; onCancel = []; lock.unlock()
        run.forEach { $0() }
    }
    /// Runs `f` when the call is cancelled (at once if it already is).
    public func whenCancelled(_ f: @escaping @Sendable () -> Void) {
        lock.lock(); let now = cancelled; if !now { onCancel.append(f) }; lock.unlock()
        if now { f() }
    }
}

/// Readable things the server offers (resources/list, resources/read) and tells subscribers about when they change.
public struct MCPResources: Sendable {
    public struct Item: Sendable { public let uri, name, title, description: String
        public init(uri: String, name: String, title: String, description: String) { self.uri = uri; self.name = name; self.title = title; self.description = description }
    }
    public var list: @Sendable () -> [Item]
    /// The text of a resource, or nil when there is no such resource.
    public var read: @Sendable (String) -> String?
    /// Starts watching; `changed` is called with a resource's URI whenever it changes.
    public var watch: @Sendable (_ changed: @escaping @Sendable (String) -> Void) -> Void
    public init(list: @escaping @Sendable () -> [Item], read: @escaping @Sendable (String) -> String?,
                watch: @escaping @Sendable (_ changed: @escaping @Sendable (String) -> Void) -> Void) {
        self.list = list; self.read = read; self.watch = watch
    }
}

/// A failure a tool reports to the app as its answer, rather than as a protocol error.
public struct ToolFailure: Error, LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// The Model Context Protocol over stdin and stdout: one JSON-RPC message per line. This is how coding agents and
/// assistant apps (Cursor, Codex, Gemini CLI and others) call Devtop's tools.
///
/// Tool calls run off the reading loop, so a long one (wait_for_problem, start_project) never holds up the next
/// request; every message out goes through one lock, so lines never interleave. At most `maxCalls` run at once (a
/// tool can set a lower limit of its own), and tools that change things run one at a time, in the order asked.
public struct MCPServer: Sendable {
    public static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    /// Tool calls that may be in progress at once; more are refused until some finish.
    public static let maxCalls = 16
    public let name: String, version: String, instructions: String
    public let tools: [MCPTool]
    public let resources: MCPResources?
    /// Added under every tool's answer when it says something, such as that a newer version is installed.
    public var footer: @Sendable () -> String? = { nil }
    private let state = State()
    public init(name: String = "devtop", version: String, instructions: String, tools: [MCPTool], resources: MCPResources? = nil) {
        self.name = name; self.version = version; self.instructions = instructions; self.tools = tools; self.resources = resources
    }

    final class State: @unchecked Sendable {
        let lock = NSLock()
        var inFlight: [String: MCPCall] = [:]
        /// Tool name → calls of it in progress.
        var running: [String: Int] = [:]
        var subscribed = Set<String>()
        var watching = false
        let group = DispatchGroup()
        /// Tools that change things (start, stop, checkpoint) run here, one at a time.
        let changing = DispatchQueue(label: "Devtop MCP changes", qos: .userInitiated)
        let writeLock = NSLock()
        var out: @Sendable (String) -> Void = { line in FileHandle.standardOutput.write(Data((line + "\n").utf8)) }
    }

    /// Where messages go: stdout unless a test catches them. Each call is one whole line.
    public func output(_ f: @escaping @Sendable (String) -> Void) { state.lock.lock(); state.out = f; state.lock.unlock() }
    func send(_ line: String) {
        state.lock.lock(); let out = state.out; state.lock.unlock()
        state.writeLock.lock(); out(line); state.writeLock.unlock()
    }

    /// Reads requests until stdin closes.
    public func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = readLine(strippingNewline: true) { receive(line) }
        // The app has gone: stop waiting, and let calls that are finishing write their answers.
        state.lock.lock(); let calls = state.inFlight.values; state.lock.unlock()
        calls.forEach { $0.cancel() }
        state.group.wait()
    }

    /// Takes one message: tool calls go to a background queue and answer when done, everything else answers at once.
    public func receive(_ line: String) {
        guard let msg = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
              msg["method"] as? String == "tools/call", let id = msg["id"] else {
            if let reply = handle(line) { send(reply) }
            return
        }
        let call = MCPCall(), key = Self.key(id)
        let name = (msg["params"] as? [String: Any])?["name"] as? String ?? ""
        let tool = tools.first { $0.name == name }
        state.lock.lock()
        let refusal: String?
        if state.inFlight[key] != nil { refusal = "A request with this id is still running." }
        else if state.inFlight.count >= Self.maxCalls { refusal = "Too many tool calls at once (\(Self.maxCalls)). Wait for some to finish." }
        else if let limit = tool?.concurrent, state.running[name, default: 0] >= limit { refusal = "\(name) is already running \(limit) times. Wait for one to finish." }
        else { refusal = nil; state.inFlight[key] = call; if tool != nil { state.running[name, default: 0] += 1 } }
        state.lock.unlock()
        if let refusal { if let r = error(id, refusal.hasPrefix("A request") ? -32600 : -32000, refusal) { send(r) }; return }
        state.group.enter()
        let queue = tool?.changes == true ? state.changing : DispatchQueue.global(qos: .userInitiated)
        queue.async { [self] in
            // Cancelled while it waited its turn: never started.
            let reply = call.isCancelled ? nil : handle(line, call: call)
            state.lock.lock()
            if state.inFlight[key] === call { state.inFlight[key] = nil }
            if tool != nil { state.running[name, default: 1] -= 1 }
            state.lock.unlock()
            // A cancelled request gets no answer (the spec says the app will ignore one).
            if let reply, !call.isCancelled { send(reply) }
            state.group.leave()
        }
    }

    /// Waits for tool calls that are still running (tests and the end of input).
    public func drain() { state.group.wait() }

    private static func key(_ id: Any) -> String {
        if let s = id as? String { return "s:" + s }
        if let n = id as? NSNumber { return "n:" + n.stringValue }
        return "?"
    }

    /// One message in, at most one message out (notifications get no reply).
    public func handle(_ line: String, call: MCPCall = MCPCall()) -> String? {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        guard let msg = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else {
            return encode(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        }
        let id = msg["id"]
        guard let method = msg["method"] as? String else { return nil } // a reply to us; we never ask anything
        let params = msg["params"] as? [String: Any] ?? [:]
        let result: [String: Any]
        switch method {
        case "initialize":
            let asked = params["protocolVersion"] as? String ?? ""
            var caps: [String: Any] = ["tools": ["listChanged": false]]
            if resources != nil { caps["resources"] = ["subscribe": true, "listChanged": false] }
            result = ["protocolVersion": Self.versions.contains(asked) ? asked : Self.versions[0],
                      "capabilities": caps,
                      "serverInfo": ["name": name, "title": "Devtop", "version": version],
                      "instructions": instructions]
        case "ping": result = [:]
        case "tools/list":
            result = ["tools": tools.map { t in
                ["name": t.name, "description": t.description, "inputSchema": t.schema,
                 "annotations": ["readOnlyHint": !t.changes, "destructiveHint": t.changes, "openWorldHint": false]] as [String: Any]
            }]
        case "tools/call":
            let name = params["name"] as? String ?? ""
            guard let tool = tools.first(where: { $0.name == name }) else {
                return error(id, -32602, "Unknown tool: \(name)")
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            let note = footer().map { "\n\n" + $0 } ?? ""
            // A field the tool doesn't have is refused, not ignored: an agent whose list of tools is older than this
            // server would otherwise be told "Changed" for a setting that was never made.
            let known = Set(((tool.schema["properties"] as? [String: Any]) ?? [:]).keys)
            let unknown = args.keys.filter { !known.contains($0) }.sorted()
            if !unknown.isEmpty {
                let text = "\(name) doesn't take \(unknown.joined(separator: ", ")), so nothing was done. " + (known.isEmpty ? "It takes no fields. " : "It takes: \(known.sorted().joined(separator: ", ")). ")
                    + "If you expected that field, your list of Devtop's tools may be older than Devtop: reconnect to it to load the current one."
                return encode(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": text + note]], "isError": true]])
            }
            do { result = ["content": [["type": "text", "text": try tool.run(args, call) + note]], "isError": false] }
            catch { result = ["content": [["type": "text", "text": error.localizedDescription + note]], "isError": true] }
        case "notifications/cancelled":
            if let rid = params["requestId"] {
                state.lock.lock(); let c = state.inFlight[Self.key(rid)]; state.lock.unlock()
                c?.cancel()
            }
            return nil
        case "resources/list" where resources != nil:
            result = ["resources": resources!.list().map { ["uri": $0.uri, "name": $0.name, "title": $0.title, "description": $0.description, "mimeType": "text/plain"] }]
        case "resources/templates/list" where resources != nil:
            result = ["resourceTemplates": [] as [Any]]
        case "resources/read" where resources != nil:
            let uri = params["uri"] as? String ?? ""
            guard let text = resources!.read(uri) else { return error(id, -32002, "Resource not found: \(uri)") }
            result = ["contents": [["uri": uri, "mimeType": "text/plain", "text": text]]]
        case "resources/subscribe" where resources != nil, "resources/unsubscribe" where resources != nil:
            guard let uri = params["uri"] as? String, !uri.isEmpty else { return error(id, -32602, "Give the resource's uri.") }
            if method == "resources/subscribe", !resources!.list().contains(where: { $0.uri == uri }) {
                return error(id, -32602, "Resource not found: \(uri)")
            }
            state.lock.lock()
            if method == "resources/subscribe" { state.subscribed.insert(uri) } else { state.subscribed.remove(uri) }
            let startWatch = !state.watching && method == "resources/subscribe"
            if startWatch { state.watching = true }
            state.lock.unlock()
            if startWatch {
                let state = self.state, server = self
                resources!.watch { changed in
                    state.lock.lock(); let wanted = state.subscribed.contains(changed); state.lock.unlock()
                    if wanted { server.send(server.encode(["jsonrpc": "2.0", "method": "notifications/resources/updated", "params": ["uri": changed]])) }
                }
            }
            result = [:]
        default:
            if id == nil { return nil } // notifications/initialized and the like
            return error(id, -32601, "Method not found: \(method)")
        }
        guard let id else { return nil }
        return encode(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func error(_ id: Any?, _ code: Int, _ message: String) -> String? {
        guard let id else { return nil }
        return encode(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }
    private func encode(_ o: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

/// Reading arguments a tool was given.
public extension Dictionary where Key == String, Value == Any {
    func string(_ k: String) -> String? { (self[k] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } }
    func double(_ k: String) -> Double? { (self[k] as? Double) ?? (self[k] as? Int).map(Double.init) ?? (self[k] as? String).flatMap { Double($0) } }
    func int(_ k: String) -> Int? { (self[k] as? Int) ?? (self[k] as? Double).map { Int($0) } ?? (self[k] as? String).flatMap { Int($0) } }
    func bool(_ k: String) -> Bool { (self[k] as? Bool) ?? ((self[k] as? String) == "true") }
}

/// Notices when the program this server runs from is replaced (Devtop was updated or reinstalled) while an app keeps
/// the old one connected: the new tools only appear once the app reconnects.
public struct MCPStaleCheck: Sendable {
    let path: String, inode: UInt64, modified: Int
    public init(executable: String) {
        path = URL(fileURLWithPath: executable).resolvingSymlinksInPath().path
        (inode, modified) = Self.identity(path) ?? (0, 0)
    }
    static func identity(_ path: String) -> (UInt64, Int)? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        return (UInt64(st.st_ino), Int(st.st_mtimespec.tv_sec))
    }
    /// The note to add, or nil while this is still the installed program.
    public func note() -> String? {
        guard inode != 0, let now = Self.identity(path), now != (inode, modified) else { return nil }
        return "Note: a newer Devtop has been installed since this connection started, so some tools may be missing or out of date. Reconnect the devtop MCP server (in Claude Code: /mcp, devtop, Reconnect) to use it."
    }
}
