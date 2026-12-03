import Foundation

/// A model a local model server has loaded into memory.
public struct LoadedModel: Identifiable, Sendable, Equatable {
    public let name: String
    public let bytes: UInt64, gpuBytes: UInt64
    public let parameters: String?, quantization: String?
    public let context: Int?
    public let unloads: Date?        // nil when it stays loaded until the server stops
    public var id: String { name }
    public init(name: String, bytes: UInt64, gpuBytes: UInt64 = 0, parameters: String? = nil, quantization: String? = nil, context: Int? = nil, unloads: Date? = nil) {
        self.name = name; self.bytes = bytes; self.gpuBytes = gpuBytes; self.parameters = parameters; self.quantization = quantization; self.context = context; self.unloads = unloads
    }
}

/// Ollama's local API. Only asked while an Ollama server is running; nothing leaves this Mac.
public enum Ollama {
    public static let port: UInt16 = 11434
    public static var installed: Bool {
        let h = NSHomeDirectory()
        return ["/Applications/Ollama.app", h + "/Applications/Ollama.app", "/opt/homebrew/bin/ollama", "/usr/local/bin/ollama", h + "/.ollama"].contains(where: FileManager.default.fileExists)
    }
    /// The server itself, not the runner processes it starts for each model (those listen on random ports).
    public static func isServer(_ p: Proc) -> Bool {
        p.name.lowercased() == "ollama" && !p.command.contains(" runner") && !p.listeners.isEmpty
    }
    public static func isRunner(_ p: Proc) -> Bool { p.name.lowercased() == "ollama" && p.command.contains(" runner") }

    /// The models loaded right now, largest first; nil if the server didn't answer.
    public static func loaded(port: UInt16 = port) async -> [LoadedModel]? {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/ps")!); r.timeoutInterval = 3
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parse(d)
    }
    /// Frees a model's memory straight away; returns nil on success.
    public static func unload(_ name: String, port: UInt16 = port) async -> String? {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/generate")!); r.timeoutInterval = 30
        r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["model": name, "keep_alive": 0])
        guard let (_, resp) = try? await URLSession.shared.data(for: r) else { return "Ollama did not answer." }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return code == 200 ? nil : "Ollama answered \(code)."
    }

    /// The answer of `GET /api/ps`.
    public static func parse(_ data: Data) -> [LoadedModel]? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = j["models"] as? [[String: Any]] else { return nil }
        return list.compactMap { m in
            guard let name = m["name"] as? String ?? m["model"] as? String else { return nil }
            let details = m["details"] as? [String: Any]
            func bytes(_ k: String) -> UInt64 { (m[k] as? NSNumber)?.uint64Value ?? 0 }
            let expires = (m["expires_at"] as? String).flatMap(date)
            // Kept loaded for good (keep_alive -1) shows as an expiry centuries away.
            let unloads = expires.flatMap { $0.timeIntervalSinceNow > 365 * 86400 ? nil : $0 }
            return LoadedModel(name: name, bytes: bytes("size"), gpuBytes: bytes("size_vram"), parameters: details?["parameter_size"] as? String,
                               quantization: details?["quantization_level"] as? String, context: m["context_length"] as? Int, unloads: unloads)
        }.sorted { $0.bytes > $1.bytes }
    }
    /// "2024-06-04T14:38:31.83753-07:00": Go writes any number of fraction digits, so they are dropped.
    static func date(_ s: String) -> Date? {
        let plain = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: plain)
    }
}
