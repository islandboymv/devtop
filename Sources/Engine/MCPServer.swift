import Foundation

/// A tool that a connected app can call: a name, what it does, the arguments it takes (as JSON Schema) and the work.
public struct MCPTool: Sendable {
    public let name: String
    public let description: String
    public let schema: [String: any Sendable]
    /// Changes something (starts, stops, writes). Apps show these as actions that need the person's approval.
    public let changes: Bool
    public let run: @Sendable ([String: Any]) throws -> String
    public init(_ name: String, _ description: String, changes: Bool = false, properties: [String: [String: any Sendable]] = [:],
                required: [String] = [], run: @escaping @Sendable ([String: Any]) throws -> String) {
        self.name = name; self.description = description; self.changes = changes; self.run = run
        schema = ["type": "object", "properties": properties, "required": required]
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
public struct MCPServer: Sendable {
    public static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    public let name: String, version: String, instructions: String
    public let tools: [MCPTool]
    public init(name: String = "devtop", version: String, instructions: String, tools: [MCPTool]) {
        self.name = name; self.version = version; self.instructions = instructions; self.tools = tools
    }

    /// Reads requests until stdin closes.
    public func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = readLine(strippingNewline: true) {
            guard let reply = handle(line) else { continue }
            FileHandle.standardOutput.write(Data((reply + "\n").utf8))
        }
    }

    /// One message in, at most one message out (notifications get no reply).
    public func handle(_ line: String) -> String? {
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
            result = ["protocolVersion": Self.versions.contains(asked) ? asked : Self.versions[0],
                      "capabilities": ["tools": ["listChanged": false]],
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
            do { result = ["content": [["type": "text", "text": try tool.run(args)]], "isError": false] }
            catch { result = ["content": [["type": "text", "text": error.localizedDescription]], "isError": true] }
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
    func int(_ k: String) -> Int? { (self[k] as? Int) ?? (self[k] as? Double).map { Int($0) } ?? (self[k] as? String).flatMap { Int($0) } }
    func bool(_ k: String) -> Bool { (self[k] as? Bool) ?? ((self[k] as? String) == "true") }
}
