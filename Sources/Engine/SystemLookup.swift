import Darwin
import Foundation

/// Lookups the way the rest of macOS does them, for Setup's checks.
public enum SystemLookup {
    /// IPv4 addresses for a name through macOS's resolver (which reads /etc/resolver), like a browser.
    public static func addresses(_ name: String) -> [String] {
        var hints = addrinfo(), res: UnsafeMutablePointer<addrinfo>?
        hints.ai_family = AF_INET; hints.ai_socktype = SOCK_STREAM
        guard getaddrinfo(name, nil, &hints, &res) == 0, let first = res else { return [] }
        defer { freeaddrinfo(res) }
        var out: [String] = [], p: UnsafeMutablePointer<addrinfo>? = first
        while let i = p {
            if let sa = i.pointee.ai_addr {
                var sin = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                inet_ntop(AF_INET, &sin.sin_addr, &buf, socklen_t(buf.count))
                let s = String(cString: buf)
                if !out.contains(s) { out.append(s) }
            }
            p = i.pointee.ai_next
        }
        return out
    }

    /// Whether a TCP connection to host:port succeeds within `timeout` seconds.
    public static func connects(host: String, port: UInt16, timeout: TimeInterval = 1) -> Bool {
        var hints = addrinfo(), res: UnsafeMutablePointer<addrinfo>?
        hints.ai_socktype = SOCK_STREAM
        guard getaddrinfo(host, String(port), &hints, &res) == 0, let ai = res else { return false }
        defer { freeaddrinfo(res) }
        let fd = socket(ai.pointee.ai_family, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        if connect(fd, ai.pointee.ai_addr, ai.pointee.ai_addrlen) == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&pfd, 1, Int32(timeout * 1000)) == 1 else { return false }
        var err: Int32 = 0, len = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
        return err == 0
    }
}
