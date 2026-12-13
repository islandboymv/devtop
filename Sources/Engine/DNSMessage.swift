import Darwin
import Foundation

/// A tiny DNS server. macOS sends it the names in Devtop's resolver files; it answers Devtop's domains with Devtop's loopback
/// address and passes anything else on to the normal DNS servers.
public enum DNS {
    public struct Question: Equatable, Sendable { public var name: String; public var type: UInt16; public var end: Int }

    /// The first question in a query, or nil if the message can't be read.
    public static func question(_ m: [UInt8]) -> Question? {
        guard m.count >= 12, (UInt16(m[4]) << 8 | UInt16(m[5])) >= 1 else { return nil }
        var i = 12, labels: [String] = []
        while i < m.count {
            let len = Int(m[i])
            if len == 0 { i += 1; break }
            guard len < 64, i + 1 + len <= m.count else { return nil } // no compression in questions
            labels.append(String(decoding: m[(i + 1)..<(i + 1 + len)], as: UTF8.self))
            i += 1 + len
        }
        guard i + 4 <= m.count else { return nil }
        return Question(name: labels.joined(separator: ".").lowercased(), type: UInt16(m[i]) << 8 | UInt16(m[i + 1]), end: i + 4)
    }

    /// An authoritative answer: one A record for an A query, no records (but no error) for anything else.
    public static func answer(_ query: [UInt8], _ q: Question, ipv4: [UInt8]?, rcode: UInt8 = 0, ttl: UInt32 = 30) -> [UInt8] {
        var r = Array(query[0..<2])
        let rd = query[2] & 0x01
        r += [0x84 | rd, 0x80 | rcode]          // QR, AA, RD as asked; RA; rcode
        let records = (q.type == 1 || q.type == 255) && ipv4 != nil ? 1 : 0
        r += [0, 1, 0, UInt8(records), 0, 0, 0, 0]
        r += query[12..<q.end]
        if records == 1, let ip = ipv4 {
            r += [0xC0, 0x0C, 0, 1, 0, 1]
            r += [UInt8(ttl >> 24), UInt8(ttl >> 16 & 0xff), UInt8(ttl >> 8 & 0xff), UInt8(ttl & 0xff)]
            r += [0, 4] + ip
        }
        return r
    }
    public static func failure(_ query: [UInt8], rcode: UInt8) -> [UInt8] {
        guard query.count >= 12 else { return [] }
        var r = Array(query)
        r[2] = 0x80 | (query[2] & 0x79); r[3] = 0x80 | rcode
        return r
    }
    /// A plain A query, used by Setup's checks.
    public static func query(_ name: String, id: UInt16 = UInt16.random(in: 1...UInt16.max)) -> [UInt8] {
        var m: [UInt8] = [UInt8(id >> 8), UInt8(id & 0xff), 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0]
        for l in name.split(separator: ".") { m.append(UInt8(l.utf8.count)); m += Array(l.utf8) }
        return m + [0, 0, 1, 0, 1]
    }
    /// The IPv4 addresses in an answer.
    public static func addresses(_ m: [UInt8]) -> [String] {
        guard let q = question(m), m.count >= 12 else { return [] }
        let count = Int(m[6]) << 8 | Int(m[7])
        var i = q.end, out: [String] = []
        for _ in 0..<count {
            guard i < m.count else { break }
            if m[i] & 0xC0 == 0xC0 { i += 2 } else { while i < m.count && m[i] != 0 { i += Int(m[i]) + 1 }; i += 1 }
            guard i + 10 <= m.count else { break }
            let type = Int(m[i]) << 8 | Int(m[i + 1]), len = Int(m[i + 8]) << 8 | Int(m[i + 9])
            i += 10
            guard i + len <= m.count else { break }
            if type == 1 && len == 4 { out.append(m[i..<(i + 4)].map(String.init).joined(separator: ".")) }
            i += len
        }
        return out
    }

    public static func ipv4(_ s: String) -> [UInt8]? {
        let p = s.split(separator: ".").compactMap { UInt8($0) }
        return p.count == 4 ? p : nil
    }

    /// The DNS servers macOS would use otherwise, from /etc/resolv.conf.
    public static func systemUpstreams() -> [String] {
        let t = (try? String(contentsOfFile: "/etc/resolv.conf", encoding: .utf8)) ?? ""
        return t.split(separator: "\n").compactMap { l in
            let w = l.split(whereSeparator: \.isWhitespace)
            return w.count >= 2 && w[0] == "nameserver" ? String(w[1]) : nil
        }
    }

    /// Sends a query over UDP and waits up to `timeout` for the reply.
    public static func exchange(_ query: [UInt8], server: String, port: UInt16 = 53, timeout: TimeInterval = 3) -> [UInt8]? {
        let v6 = server.contains(":")
        let fd = socket(v6 ? AF_INET6 : AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - floor(timeout)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var sent = -1
        if v6 {
            var a = sockaddr_in6(); a.sin6_family = sa_family_t(AF_INET6); a.sin6_port = port.bigEndian
            guard inet_pton(AF_INET6, server, &a.sin6_addr) == 1 else { return nil }
            sent = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, query, query.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) } }
        } else {
            var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian
            guard inet_pton(AF_INET, server, &a.sin_addr) == 1 else { return nil }
            sent = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, query, query.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        }
        guard sent == query.count else { return nil }
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = recv(fd, &buf, buf.count, 0)
            guard n >= 12 else { return nil }
            if buf[0] == query[0] && buf[1] == query[1] { return Array(buf[0..<n]) }
        }
    }
}

