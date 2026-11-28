import Foundation

/// Bytes per second for each process, from macOS's `nettop`. Runs only while someone is looking.
public struct NetRate: Identifiable, Sendable, Equatable {
    public let pid: Int32, name: String
    public let down: Double, up: Double          // bytes per second
    public let totalIn: UInt64, totalOut: UInt64 // since the process started
    public var id: Int32 { pid }
    public init(pid: Int32, name: String, down: Double, up: Double, totalIn: UInt64, totalOut: UInt64) {
        self.pid = pid; self.name = name; self.down = down; self.up = up; self.totalIn = totalIn; self.totalOut = totalOut
    }
}

public final class NetTop: @unchecked Sendable {
    private var process: Process?
    private var previous: [Int32: (UInt64, UInt64)] = [:]
    private var previousTime: Date?
    private var frame: [Int32: (String, UInt64, UInt64)] = [:]
    private var buffer = Data()
    private let lock = NSLock()
    public var onFrame: (([NetRate]) -> Void)?
    public init() {}

    public func start(every seconds: Int = 2) {
        lock.lock(); defer { lock.unlock() }
        guard process == nil else { return }
        let p = Process()
        // nettop only streams to a terminal; `script` gives it one. Through a plain pipe it prints nothing.
        p.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        p.arguments = ["-q", "/dev/null", "/usr/bin/nettop", "-P", "-x", "-J", "bytes_in,bytes_out", "-s", "\(seconds)", "-L", "0"]
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            self?.feed(d)
        }
        do { try p.run(); process = p } catch { process = nil }
    }

    public func stop() {
        lock.lock(); let p = process; process = nil; previous = [:]; previousTime = nil; frame = [:]; buffer = Data(); lock.unlock()
        if let p, p.isRunning { p.terminate() }
    }

    func feed(_ d: Data) {
        lock.lock()
        buffer.append(d)
        var finished: [[NetRate]] = []
        while let nl = buffer.firstIndex(of: 10) {
            let line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self).trimmingCharacters(in: .controlCharacters); buffer.removeSubrange(buffer.startIndex...nl)
            if line.contains("bytes_in") { // a header starts the next frame
                if !frame.isEmpty { finished.append(close(Date())) }
                continue
            }
            if let r = Self.parse(line) { frame[r.pid] = (r.name, r.inBytes, r.outBytes) }
        }
        lock.unlock()
        for f in finished { onFrame?(f) }
    }

    private func close(_ now: Date) -> [NetRate] {
        let dt = previousTime.map { now.timeIntervalSince($0) } ?? 0
        var out: [NetRate] = []
        for (pid, v) in frame {
            let (i0, o0) = previous[pid] ?? (v.1, v.2)
            let down = dt > 0 && v.1 >= i0 ? Double(v.1 - i0) / dt : 0, up = dt > 0 && v.2 >= o0 ? Double(v.2 - o0) / dt : 0
            out.append(.init(pid: pid, name: v.0, down: down, up: up, totalIn: v.1, totalOut: v.2))
        }
        previous = frame.mapValues { ($0.1, $0.2) }; previousTime = now; frame = [:]
        return out.sorted { ($0.down + $0.up, $0.totalIn + $0.totalOut) > ($1.down + $1.up, $1.totalIn + $1.totalOut) }
    }

    /// "Google Chrome H.1234,5678,910," (streaming mode adds a leading time) → name, pid, bytes in, bytes out
    static func parse(_ line: String) -> (name: String, pid: Int32, inBytes: UInt64, outBytes: UInt64)? {
        var c = line.split(separator: ",", omittingEmptySubsequences: false)
        if c.count >= 4, c[0].contains(":"), c[0].first?.isNumber == true { c.removeFirst() }
        guard c.count >= 3, let dot = c[0].lastIndex(of: "."), let pid = Int32(c[0][c[0].index(after: dot)...]),
              let i = UInt64(c[1]), let o = UInt64(c[2]) else { return nil }
        return (String(c[0][..<dot]), pid, i, o)
    }
}

public enum Remote {
    /// "fd  TCP 192.168.1.4:52311 → 140.82.112.3:443" → (address, port). Listening and local-only sockets are skipped.
    public static func peers(_ sockets: [String]) -> [(String, UInt16)] {
        sockets.compactMap { s in
            guard let r = s.range(of: "→ ") else { return nil }
            let peer = s[r.upperBound...]
            guard let c = peer.lastIndex(of: ":"), let port = UInt16(peer[peer.index(after: c)...]) else { return nil }
            let host = String(peer[..<c])
            if host.hasPrefix("127.") || host == "::1" || host == "*" || host.isEmpty { return nil }
            return (host, port)
        }
    }

    /// Remote ends of a process's TCP connections.
    public static func peers(pid: Int32) -> [(String, UInt16)] { peers(Kernel.openFiles(pid).sockets) }

    private static let cache = NSCache<NSString, NSString>()
    /// Reverse DNS, cached. Blocking: call off the main thread.
    public static func name(_ address: String) -> String {
        if let c = cache.object(forKey: address as NSString) { return c as String }
        var hints = addrinfo(ai_flags: AI_NUMERICHOST, ai_family: AF_UNSPEC, ai_socktype: 0, ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var res: UnsafeMutablePointer<addrinfo>?
        var out = address
        if getaddrinfo(address, nil, &hints, &res) == 0, let a = res {
            var h = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a.pointee.ai_addr, a.pointee.ai_addrlen, &h, socklen_t(h.count), nil, 0, NI_NAMEREQD) == 0 { out = String(cString: h) }
            freeaddrinfo(res)
        }
        cache.setObject(out as NSString, forKey: address as NSString)
        return out
    }
}
