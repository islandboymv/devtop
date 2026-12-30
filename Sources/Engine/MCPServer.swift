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
    /// Added under every tool's answer when it says something, such as that a newer version is installed. With
    /// `reload` set, only once replacing the program has failed.
    public var footer: @Sendable () -> String? = { nil }
    /// Set: when the program is replaced on disk (Devtop was updated), the server swaps itself for the new one at the
    /// next message, keeping the connection.
    public var reload: MCPReload?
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
        /// What the app agreed to at initialize, and whether it said it is initialized: handed to a replacement.
        var protocolVersion: String?
        var initialized = false
        /// Versions of the program (MCPStaleCheck.Identity) this server tried to switch to, so it tries each once.
        var reloadTried = Set<String>()
        var reloadFailed = false
        /// The replacement noticed between messages, and how often each version didn't run when tried.
        var seen: (version: String, at: Date)?
        var probes: [String: Int] = [:]
        /// From the server this one replaced: input it had read but not handled.
        var pending = Data()
        var resumed = false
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

    /// Reads requests until stdin closes. Reads stdin itself (no stdio buffer), so when it replaces itself with a
    /// newer program every byte read but not yet handled goes along.
    public func run(input: Int32 = STDIN_FILENO) {
        setvbuf(stdout, nil, _IOLBF, 0)
        state.lock.lock(); let reader = MCPLineReader(fd: input, buffered: state.pending); state.pending = Data()
        var resumed = state.resumed; state.lock.unlock()
        while true {
            // Between messages: an update is taken at once, so the app hears of new tools without calling one first.
            while reload != nil, !resumed, !reader.ready(within: 3) { autoreleasepool { _ = reloadWhileIdle() } }
            guard let data = reader.next() else { break }
            // This loop lasts as long as the connection: a pool for each message, or what they autorelease piles up.
            autoreleasepool {
                let line = String(decoding: data, as: UTF8.self)
                if line.trimmingCharacters(in: .whitespaces).isEmpty { return }
                if resumed {
                    // The message the server before this one took in: answer it, then tell the app the tools changed.
                    resumed = false
                    receive(line) { [self] in toolsChanged() }
                    return
                }
                if reloadIfReplaced(line: data, rest: reader.buffered) { return }
                receive(line)
            }
        }
        // The app has gone: stop waiting, and let calls that are finishing write their answers.
        state.lock.lock(); let calls = state.inFlight.values; state.lock.unlock()
        calls.forEach { $0.cancel() }
        state.group.wait()
    }

    /// Takes one message: tool calls go to a background queue and answer when done, everything else answers at once.
    /// `then` runs once the answer (if any) is sent.
    public func receive(_ line: String, then: (@Sendable () -> Void)? = nil) {
        guard let msg = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
              msg["method"] as? String == "tools/call", let id = msg["id"] else {
            if let reply = handle(line) { send(reply) }
            then?()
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
        if let refusal { if let r = error(id, refusal.hasPrefix("A request") ? -32600 : -32000, refusal) { send(r) }; then?(); return }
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
            then?()
            state.group.leave()
        }
    }

    /// Waits for tool calls that are still running (tests and the end of input).
    public func drain() { state.group.wait() }

    // MARK: - Replacing itself after an update

    /// Takes over from the server this one replaced: what the app agreed to, its subscriptions, and the input that
    /// server had read but not handled. run() answers the first message of it, then sends tools/list_changed.
    public func resume(_ h: MCPHandoff) {
        state.lock.lock()
        state.protocolVersion = h.protocolVersion
        state.initialized = h.initialized
        state.subscribed = Set(h.subscribed)
        if let v = h.version { state.reloadTried.insert(v) }
        state.pending = h.pending
        state.resumed = !h.pending.isEmpty
        state.lock.unlock()
        if !h.subscribed.isEmpty { watchResources() }
        // Nothing to answer first: say so at once.
        if h.pending.isEmpty { toolsChanged() }
    }

    /// Tells an initialized app to fetch the list of tools again.
    func toolsChanged() {
        state.lock.lock(); let ready = state.initialized; state.lock.unlock()
        if ready { send(encode(["jsonrpc": "2.0", "method": "notifications/tools/list_changed"])) }
    }

    /// The state a replacement takes over, with `pending` (the message just read, then the rest already read).
    func handoff(pending: Data, version: String?) -> MCPHandoff {
        state.lock.lock(); defer { state.lock.unlock() }
        return MCPHandoff(protocolVersion: state.protocolVersion, initialized: state.initialized, subscribed: state.subscribed.sorted(),
                          pending: pending, version: version, extras: reload?.extras() ?? [:])
    }

    /// The same between messages, with nothing to hand over but the connection itself. A file still being copied in
    /// can't run yet, so it is tried a few times before giving up on it.
    func reloadWhileIdle() -> Bool {
        guard let now = reload?.check.replacement() else { return false }
        state.lock.lock()
        let first = state.seen?.version != now.text
        if first { state.seen = (now.text, Date()) }
        let settled = -state.seen!.at.timeIntervalSinceNow >= reload!.settle
        state.lock.unlock()
        return settled && reloadIfReplaced(line: nil, rest: Data())
    }

    /// When the program was replaced on disk and no tool call is running, hands everything over to the new program
    /// and runs it in this process. Returns only if that didn't happen (false), or, from tests' `exec`, true when it
    /// would have.
    func reloadIfReplaced(line: Data?, rest: Data) -> Bool {
        guard let reload, let now = reload.check.replacement() else { return false }
        state.lock.lock()
        let busy = !state.inFlight.isEmpty, tried = state.reloadTried.contains(now.text)
        // Still being copied in (written in the last two seconds): wait for a later message.
        let settled = Date().timeIntervalSince1970 - Double(now.modified) >= reload.settle
        if !busy && !tried && settled { state.reloadTried.insert(now.text) }
        state.lock.unlock()
        guard !busy, !tried, settled else { return false }
        var pending = Data()
        if let line { pending = line; pending.append(0x0A); pending.append(rest) }
        // Too much to hand over in the environment: stay, and say to reconnect.
        guard pending.count <= MCPHandoff.maxPending else { state.lock.lock(); state.reloadFailed = true; state.lock.unlock(); return false }
        // A program that can't run (half copied, or overwritten in place, which macOS kills for its signature) would
        // end the connection: stay, and say to reconnect.
        guard reload.probe(reload.check.path) else {
            state.lock.lock()
            state.probes[now.text, default: 0] += 1
            if state.probes[now.text]! < 5 { state.reloadTried.remove(now.text) }
            state.reloadFailed = true
            state.lock.unlock()
            return false
        }
        let h = handoff(pending: pending, version: now.text)
        // Held through the switch, so no other thread is halfway through writing a message when this process becomes
        // the new program (it goes with the old one).
        state.writeLock.lock()
        if reload.exec(reload.check.path, reload.arguments, h) { state.writeLock.unlock(); return true }
        state.writeLock.unlock()
        state.lock.lock(); state.reloadFailed = true; state.lock.unlock()
        return false
    }

    /// The footer under tool answers: with `reload` set, only once replacing the program has failed.
    func note() -> String? {
        if reload != nil { state.lock.lock(); let failed = state.reloadFailed; state.lock.unlock(); if !failed { return nil } }
        return footer()
    }

    private func watchResources() {
        guard let resources else { return }
        state.lock.lock(); let start = !state.watching; state.watching = true; state.lock.unlock()
        guard start else { return }
        let state = self.state, server = self
        resources.watch { changed in
            state.lock.lock(); let wanted = state.subscribed.contains(changed); state.lock.unlock()
            if wanted { server.send(server.encode(["jsonrpc": "2.0", "method": "notifications/resources/updated", "params": ["uri": changed]])) }
        }
    }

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
            // listChanged: after Devtop is updated the server replaces itself and says the tools changed.
            var caps: [String: Any] = ["tools": ["listChanged": true]]
            if resources != nil { caps["resources"] = ["subscribe": true, "listChanged": false] }
            let agreed = Self.versions.contains(asked) ? asked : Self.versions[0]
            state.lock.lock(); state.protocolVersion = agreed; state.lock.unlock()
            result = ["protocolVersion": agreed,
                      "capabilities": caps,
                      "serverInfo": ["name": name, "title": "Devtop", "version": version],
                      "instructions": instructions]
        case "ping": result = [:]
        case "tools/list":
            result = ["tools": tools.map { t in
                var d: [String: Any] = ["name": t.name, "description": t.description, "inputSchema": t.schema]
                if let h = ToolHints.of(t.name) {
                    d["title"] = h.title
                    d["annotations"] = h.annotations(changes: t.changes)
                } else {
                    d["annotations"] = ["readOnlyHint": !t.changes, "destructiveHint": t.changes, "openWorldHint": false]
                }
                return d
            }]
        case "tools/call":
            let name = params["name"] as? String ?? ""
            guard let tool = tools.first(where: { $0.name == name }) else {
                return error(id, -32602, "Unknown tool: \(name)")
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            let note = self.note().map { "\n\n" + $0 } ?? ""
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
            state.lock.unlock()
            if method == "resources/subscribe" { watchResources() }
            result = [:]
        case "notifications/initialized":
            state.lock.lock(); state.initialized = true; state.lock.unlock()
            return nil
        default:
            if id == nil { return nil } // other notifications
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
/// the old one connected. The server then replaces itself (MCPReload); when it can't, the new tools only appear once
/// the app reconnects.
public struct MCPStaleCheck: Sendable {
    /// One version of the file: which file (inode) and when it was written.
    public struct Identity: Equatable, Sendable {
        public let inode: UInt64, modified: Int
        public var text: String { "\(inode)-\(modified)" }
    }
    public let path: String
    let inode: UInt64, modified: Int
    public init(executable: String) {
        path = URL(fileURLWithPath: executable).resolvingSymlinksInPath().path
        (inode, modified) = Self.identity(path) ?? (0, 0)
    }
    static func identity(_ path: String) -> (UInt64, Int)? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        return (UInt64(st.st_ino), Int(st.st_mtimespec.tv_sec))
    }
    /// The program now at the path, when it isn't the one this process started from (and is there at all).
    public func replacement() -> Identity? {
        guard inode != 0, let now = Self.identity(path), now != (inode, modified) else { return nil }
        return Identity(inode: now.0, modified: now.1)
    }
    /// The note to add, or nil while this is still the installed program.
    public func note() -> String? {
        guard replacement() != nil else { return nil }
        return "Note: a newer Devtop has been installed since this connection started, so some tools may be missing or out of date. Reconnect the devtop MCP server (in Claude Code: /mcp, devtop, Reconnect) to use it."
    }
}

/// How `devtop mcp` replaces itself with a newer program at the same path.
public struct MCPReload: Sendable {
    public let check: MCPStaleCheck
    /// The arguments it was started with, given to the new program as they were.
    public var arguments: [String]
    /// Seconds the new file must have been left alone, so one still being copied in isn't run.
    public var settle: TimeInterval = 2
    /// Whether the new program runs at all, tried before this process becomes it.
    public var probe: @Sendable (_ path: String) -> Bool = { _ in true }
    /// More state for the new program, from what the tools keep (the problem watch's cursors).
    public var extras: @Sendable () -> [String: String] = { [:] }
    /// Runs `path` in this process with the handoff in its environment. Returns only when that failed (false); tests
    /// give their own, which returns true when it would have run it.
    public var exec: @Sendable (_ path: String, _ arguments: [String], _ handoff: MCPHandoff) -> Bool = MCPReload.execv
    public init(check: MCPStaleCheck, arguments: [String]) { self.check = check; self.arguments = arguments }

    /// Runs the program with `arguments` and says whether it exited with 0 within `timeout` seconds.
    public static func runs(_ path: String, _ arguments: [String], timeout: TimeInterval = 5) -> Bool {
        let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = arguments
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment; env[MCPHandoff.variable] = nil; p.environment = env
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        guard (try? p.run()) != nil else { return false }
        if done.wait(timeout: .now() + timeout) == .timedOut { p.terminate(); return false }
        return p.terminationReason == .exit && p.terminationStatus == 0
    }

    public static let execv: @Sendable (String, [String], MCPHandoff) -> Bool = { path, arguments, h in
        guard access(path, X_OK) == 0 else { return false }
        setenv(MCPHandoff.variable, h.encoded(), 1)
        var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        Foundation.execv(path, &argv)
        // Still here: it failed. Nothing changed but the environment.
        argv.forEach { free($0) }
        unsetenv(MCPHandoff.variable)
        return false
    }
}

/// What a server passes to the newer program that replaces it, in the environment (DEVTOP_MCP_HANDOFF).
public struct MCPHandoff: Codable, Equatable, Sendable {
    public static let variable = "DEVTOP_MCP_HANDOFF"
    /// More input than this already read stays with the old program (the environment has limited room).
    public static let maxPending = 256 * 1024
    public var protocolVersion: String?
    public var initialized: Bool
    public var subscribed: [String]
    /// Input read from stdin but not yet handled, as it came: the message being taken in first.
    public var pending: Data
    /// The version of the program switched to (MCPStaleCheck.Identity.text), never switched to again.
    public var version: String?
    public var extras: [String: String]
    public init(protocolVersion: String?, initialized: Bool, subscribed: [String] = [], pending: Data = Data(), version: String? = nil, extras: [String: String] = [:]) {
        self.protocolVersion = protocolVersion; self.initialized = initialized; self.subscribed = subscribed
        self.pending = pending; self.version = version; self.extras = extras
    }
    public func encoded() -> String { ((try? JSONEncoder().encode(self)) ?? Data()).base64EncodedString() }
    public static func decode(_ text: String) -> MCPHandoff? {
        Data(base64Encoded: text).flatMap { try? JSONDecoder().decode(MCPHandoff.self, from: $0) }
    }
    /// The handoff this process was started with, taken out of the environment so nothing it starts inherits it.
    public static func take() -> MCPHandoff? {
        guard let v = getenv(variable) else { return nil }
        let text = String(cString: v)
        unsetenv(variable)
        return decode(text)
    }
}

/// Lines from a file descriptor, read with read(2) so what was read past the current line is known.
final class MCPLineReader {
    private let fd: Int32
    private var buffer: Data
    init(fd: Int32, buffered: Data = Data()) { self.fd = fd; buffer = buffered }
    /// Read but not yet returned.
    var buffered: Data { buffer }
    /// Whether there is something to read (or the end of input) within this many seconds.
    func ready(within seconds: Double) -> Bool {
        if !buffer.isEmpty { return true }
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let n = poll(&p, 1, Int32(seconds * 1000))
        return n > 0 || n < 0 && errno != EINTR
    }
    /// The next line without its newline (and a carriage return before it), or nil at the end of input.
    func next() -> Data? {
        while true {
            if let nl = buffer.firstIndex(of: 0x0A) {
                var line = buffer.subdata(in: buffer.startIndex..<nl)
                buffer = buffer.subdata(in: buffer.index(after: nl)..<buffer.endIndex)
                if line.last == 0x0D { line.removeLast() }
                return line
            }
            var chunk = [UInt8](repeating: 0, count: 65536)
            let n = read(fd, &chunk, chunk.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 {
                guard !buffer.isEmpty else { return nil }
                defer { buffer = Data() }
                return buffer
            }
            buffer.append(contentsOf: chunk[0..<n])
        }
    }
}
