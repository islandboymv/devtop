import Darwin
import Foundation

public struct Container: Identifiable, Sendable, Equatable {
    public let id: String, name: String, image: String, state: String, status: String
    public let compose: String?, folder: String?
    public let ports: [UInt16]
    /// Container port → the port it is published on, for routing that names a container's own port.
    public let published: [UInt16: UInt16]
    public let labels: [String: String]
    public var cpu: Double?, memory: UInt64?
    public var running: Bool { state == "running" }
    /// The compose file the container came from, when compose started it.
    public var composeFile: String? { labels["com.docker.compose.project.config_files"]?.split(separator: ",").first.map(String.init) }
    public init(id: String, name: String, image: String, state: String, status: String, compose: String?, folder: String?, ports: [UInt16],
                published: [UInt16: UInt16] = [:], labels: [String: String] = [:], cpu: Double? = nil, memory: UInt64? = nil) {
        self.id = id; self.name = name; self.image = image; self.state = state; self.status = status
        self.compose = compose; self.folder = folder; self.ports = ports; self.published = published; self.labels = labels; self.cpu = cpu; self.memory = memory
    }
}

/// Talks to the Docker Engine API over its local socket. Works with Docker Desktop, OrbStack and Colima.
public final class DockerClient: @unchecked Sendable {
    public enum Failure: Error, Equatable { case unavailable, http(Int, String), malformed }
    public enum Action: String, Sendable { case start, stop, restart }
    private let paths: [String]
    private let lock = NSLock()
    private var previous: [String: (total: Double, system: Double)] = [:]

    public init(paths: [String]? = nil) {
        let h = NSHomeDirectory()
        self.paths = paths ?? [h + "/.docker/run/docker.sock", h + "/.orbstack/run/docker.sock", h + "/.colima/default/docker.sock", "/var/run/docker.sock"]
    }

    private func connect(_ path: String, timeout: Int) -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: a.sun_path) else { close(fd); return nil }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: bytes) }
        var tv = timeval(tv_sec: timeout, tv_usec: 0), on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        if ok != 0 { close(fd); return nil }
        return fd
    }

    func request(_ method: String, _ path: String, timeout: Int = 4) throws -> Data {
        var found: Int32?
        for p in paths { if let fd = connect(p, timeout: timeout) { found = fd; break } }
        guard let fd = found else { throw Failure.unavailable }
        defer { close(fd) }
        let req = Array("\(method) \(path) HTTP/1.1\r\nHost: docker\r\nConnection: close\r\nContent-Length: 0\r\n\r\n".utf8)
        var off = 0
        while off < req.count {
            let n = req[off...].withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) }
            if n <= 0 { throw Failure.unavailable }
            off += n
        }
        var data = Data(), buf = [UInt8](repeating: 0, count: 65536)
        while data.count < 16 << 20 {
            let n = recv(fd, &buf, buf.count, 0)
            if n < 0 && data.isEmpty { throw Failure.unavailable }
            if n <= 0 { break }
            data.append(contentsOf: buf[0..<n])
        }
        return try Self.parse(data)
    }

    static func parse(_ data: Data) throws -> Data {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { throw Failure.malformed }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let parts = head[0].split(separator: " ")
        guard parts.count > 1, let code = Int(parts[1]) else { throw Failure.malformed }
        var body = Data(data[end.upperBound...])
        if head.contains(where: { $0.lowercased().hasPrefix("transfer-encoding:") && $0.lowercased().contains("chunked") }) { body = dechunk(body) }
        guard (200..<300).contains(code) || code == 304 else {
            let m = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["message"] as? String
            throw Failure.http(code, m ?? String(decoding: body.prefix(200), as: UTF8.self))
        }
        return body
    }

    static func dechunk(_ d: Data) -> Data {
        var out = Data(), i = d.startIndex
        while let e = d[i...].range(of: Data("\r\n".utf8)) {
            let size = Int(String(decoding: d[i..<e.lowerBound], as: UTF8.self).split(separator: ";").first.map(String.init) ?? "", radix: 16) ?? 0
            guard size > 0, e.upperBound + size <= d.endIndex else { break }
            out.append(d[e.upperBound..<(e.upperBound + size)])
            i = min(e.upperBound + size + 2, d.endIndex)
        }
        return out
    }

    public func containers(stats: Bool = true) throws -> [Container] {
        guard let list = try JSONSerialization.jsonObject(with: request("GET", "/containers/json?all=1")) as? [[String: Any]] else { throw Failure.malformed }
        var out = list.compactMap { c -> Container? in
            guard let id = c["Id"] as? String else { return nil }
            let labels = c["Labels"] as? [String: String] ?? [:]
            let mapped = c["Ports"] as? [[String: Any]] ?? []
            let ports = mapped.compactMap { ($0["PublicPort"] as? Int).flatMap(UInt16.init(exactly:)) }
            var published: [UInt16: UInt16] = [:]
            for m in mapped { if let a = (m["PrivatePort"] as? Int).flatMap(UInt16.init(exactly:)), let b = (m["PublicPort"] as? Int).flatMap(UInt16.init(exactly:)) { published[a] = b } }
            return Container(id: id, name: String(((c["Names"] as? [String])?.first ?? id).drop { $0 == "/" }), image: c["Image"] as? String ?? "",
                             state: c["State"] as? String ?? "", status: c["Status"] as? String ?? "",
                             compose: labels["com.docker.compose.project"], folder: labels["com.docker.compose.project.working_dir"],
                             ports: Array(Set(ports)).sorted(), published: published, labels: labels, cpu: nil, memory: nil)
        }
        if stats {
            let running = out.indices.filter { out[$0].running }
            var results = [(Double?, UInt64?)](repeating: (nil, nil), count: out.count)
            let l = NSLock()
            DispatchQueue.concurrentPerform(iterations: running.count) { k in
                let i = running[k], r = self.usage(out[i].id)
                l.lock(); results[i] = r; l.unlock()
            }
            for i in out.indices { out[i].cpu = results[i].0; out[i].memory = results[i].1 }
            lock.lock(); let ids = Set(out.map(\.id)); previous = previous.filter { ids.contains($0.key) }; lock.unlock()
        }
        return out.sorted { ($0.running ? 0 : 1, $0.compose ?? "~", $0.name) < ($1.running ? 0 : 1, $1.compose ?? "~", $1.name) }
    }

    private func usage(_ id: String) -> (Double?, UInt64?) {
        guard let d = try? request("GET", "/containers/\(id)/stats?stream=false&one-shot=true", timeout: 3),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return (nil, nil) }
        let cpu = j["cpu_stats"] as? [String: Any] ?? [:], mem = j["memory_stats"] as? [String: Any] ?? [:]
        let total = ((cpu["cpu_usage"] as? [String: Any])?["total_usage"] as? NSNumber)?.doubleValue
        let system = (cpu["system_cpu_usage"] as? NSNumber)?.doubleValue
        var pct: Double?
        if let total, let system {
            lock.lock(); let p = previous[id]; previous[id] = (total, system); lock.unlock()
            if let p, system > p.system, total >= p.total {
                pct = (total - p.total) / (system - p.system) * ((cpu["online_cpus"] as? NSNumber)?.doubleValue ?? 1) * 100
            }
        }
        let used = (mem["usage"] as? NSNumber)?.uint64Value
        let cache = ((mem["stats"] as? [String: Any])?["inactive_file"] as? NSNumber)?.uint64Value ?? 0
        return (pct, used.map { $0 > cache ? $0 - cache : $0 })
    }

    /// Images no tag points at any more, with their size.
    public func danglingImages() throws -> [(id: String, bytes: UInt64)] {
        let q = "{\"dangling\":[\"true\"]}".addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        guard let list = try JSONSerialization.jsonObject(with: request("GET", "/images/json?filters=\(q)")) as? [[String: Any]] else { throw Failure.malformed }
        return list.compactMap { i in (i["Id"] as? String).map { ($0, (i["Size"] as? NSNumber)?.uint64Value ?? 0) } }
    }
    /// Removes a stopped container (never a running one) or an image.
    public func removeContainer(_ id: String) throws { _ = try request("DELETE", "/containers/\(id)", timeout: 30) }
    public func removeImage(_ id: String) throws { _ = try request("DELETE", "/images/\(id)", timeout: 60) }

    public func perform(_ a: Action, _ id: String) throws { _ = try request("POST", "/containers/\(id)/\(a.rawValue)", timeout: 30) }

    public func logs(_ id: String, tail: Int = 200) throws -> String {
        Self.demux(try request("GET", "/containers/\(id)/logs?stdout=1&stderr=1&tail=\(tail)", timeout: 5))
    }

    /// Containers without a TTY send 8-byte frame headers; those with one send plain text.
    static func demux(_ d: Data) -> String {
        var out = Data(), i = d.startIndex
        while i + 8 <= d.endIndex, d[i] <= 2, d[i + 1] == 0, d[i + 2] == 0, d[i + 3] == 0 {
            let n = Int(d[i + 4]) << 24 | Int(d[i + 5]) << 16 | Int(d[i + 6]) << 8 | Int(d[i + 7])
            let e = min(i + 8 + n, d.endIndex)
            out.append(d[(i + 8)..<e]); i = e
        }
        return String(decoding: out.isEmpty ? d : out, as: UTF8.self)
    }
}
