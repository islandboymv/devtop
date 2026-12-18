import Darwin
import Foundation

func cString<T>(_ value: T) -> String {
    withUnsafeBytes(of: value) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
}

public enum Kernel {
    public static func startTime(_ k: kinfo_proc) -> UInt64 {
        let t = k.kp_proc.p_un.__p_starttime
        return UInt64(max(0, t.tv_sec)) * 1_000_000 + UInt64(max(0, t.tv_usec))
    }

    /// Live, non-zombie identity for a PID; nil when it has gone.
    public static func identity(_ pid: Int32) -> ProcKey? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var k = kinfo_proc(), n = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &k, &n, nil, 0) == 0, n > 0, k.kp_proc.p_pid == pid,
              Int32(k.kp_proc.p_stat) != SZOMB else { return nil }
        return ProcKey(pid: pid, start: startTime(k))
    }

    /// Running processes of this name (15 characters at most), by what the kernel calls them: still right when their
    /// program has been moved or deleted since.
    public static func pids(named name: String) -> [Int32] {
        var all = [Int32](repeating: 0, count: 16384)
        let n = proc_listallpids(&all, Int32(all.count * MemoryLayout<Int32>.size))
        return all.prefix(Int(max(0, n))).filter { pid in
            var b = [CChar](repeating: 0, count: 64)
            return pid > 0 && proc_name(pid, &b, 64) > 0 && String(cString: b) == name
        }
    }

    static func path(_ pid: Int32) -> String {
        withUnsafeTemporaryAllocation(byteCount: 4096, alignment: 1) { b in
            let n = proc_pidpath(pid, b.baseAddress!, 4096)
            return n > 0 ? String(decoding: b.prefix(Int(n)), as: UTF8.self) : ""
        }
    }

    static func cwd(_ pid: Int32) -> String {
        var v = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &v, size) == size else { return "" }
        return cString(v.pvi_cdir.vip_path)
    }

    static func threads(_ pid: Int32) -> Int? {
        var t = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &t, size) == size else { return nil }
        return Int(t.pti_threadnum)
    }

    /// Only argv is decoded. The environment that follows it can hold secrets and is never read.
    static func arguments(_ pid: Int32, buffer: UnsafeMutableRawBufferPointer) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var n = buffer.count
        guard sysctl(&mib, 3, buffer.baseAddress, &n, nil, 0) == 0 else { return [] }
        return parseArguments(UnsafeRawBufferPointer(rebasing: buffer[..<n]))
    }

    static func parseArguments(_ b: UnsafeRawBufferPointer) -> [String] {
        guard b.count > 4 else { return [] }
        let argc = Int(b.loadUnaligned(as: Int32.self))
        var i = 4
        while i < b.count, b[i] != 0 { i += 1 } // exec path
        while i < b.count, b[i] == 0 { i += 1 } // padding
        var out: [String] = []
        while out.count < argc, i < b.count {
            let s = i
            while i < b.count, b[i] != 0 { i += 1 }
            out.append(String(decoding: b[s..<i], as: UTF8.self))
            i += 1
        }
        return out
    }

    static func fds(_ pid: Int32, buffer: inout [proc_fdinfo]) -> Int {
        let stride = MemoryLayout<proc_fdinfo>.stride
        while true {
            let cap = buffer.count * stride
            let n = buffer.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32(cap)) }
            if n <= 0 { return 0 }
            if Int(n) < cap || buffer.count >= 1 << 20 { return Int(n) / stride }
            buffer = Array(repeating: proc_fdinfo(), count: buffer.count * 2)
        }
    }

    static func socket(_ pid: Int32, _ fd: Int32) -> socket_info? {
        var s = socket_fdinfo()
        let size = Int32(MemoryLayout<socket_fdinfo>.size)
        guard proc_pidfdinfo(pid, fd, PROC_PIDFDSOCKETINFO, &s, size) == size else { return nil }
        return s.psi
    }

    static func address(_ i: in_sockinfo, local: Bool) -> String {
        var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if i.insi_vflag & 1 != 0 { // INI_IPV4
            var a = local ? i.insi_laddr.ina_46.i46a_addr4 : i.insi_faddr.ina_46.i46a_addr4
            if a.s_addr == 0 { return "*" }
            inet_ntop(AF_INET, &a, &text, socklen_t(text.count))
        } else {
            var a = local ? i.insi_laddr.ina_6 : i.insi_faddr.ina_6
            if withUnsafeBytes(of: a, { $0.allSatisfy { $0 == 0 } }) { return "*" }
            inet_ntop(AF_INET6, &a, &text, socklen_t(text.count))
        }
        return String(cString: text)
    }

    static func port(_ raw: Int32) -> UInt16 { UInt16(truncatingIfNeeded: raw).byteSwapped }

    static func listeners(_ pid: Int32, buffer: inout [proc_fdinfo]) -> [Listener] {
        var out = Set<Listener>()
        for i in 0..<fds(pid, buffer: &buffer) where buffer[i].proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            guard let s = socket(pid, buffer[i].proc_fd), s.soi_kind == Int32(SOCKINFO_TCP) else { continue }
            let t = s.soi_proto.pri_tcp
            guard t.tcpsi_state == 1 else { continue } // TSI_S_LISTEN
            out.insert(Listener(port: port(t.tcpsi_ini.insi_lport), address: address(t.tcpsi_ini, local: true)))
        }
        return out.sorted { ($0.port, $0.address) < ($1.port, $1.address) }
    }

    /// The ports on this Mac a process has open TCP connections to (127.0.0.1, ::1 or this Mac's own address).
    public static func connectedPorts(_ pid: Int32) -> Set<UInt16> {
        var buf = Array(repeating: proc_fdinfo(), count: 256), out = Set<UInt16>()
        for i in 0..<fds(pid, buffer: &buf) where buf[i].proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            guard let s = socket(pid, buf[i].proc_fd), s.soi_kind == Int32(SOCKINFO_TCP) else { continue }
            let t = s.soi_proto.pri_tcp
            guard t.tcpsi_state == 4 else { continue } // TSI_S_ESTABLISHED
            let remote = address(t.tcpsi_ini, local: false), local = address(t.tcpsi_ini, local: true)
            if remote == "127.0.0.1" || remote == "::1" || remote == "::ffff:127.0.0.1" || remote == local { out.insert(port(t.tcpsi_ini.insi_fport)) }
        }
        return out
    }

    static func openFiles(_ pid: Int32) -> (files: [String], sockets: [String]) {
        var buf = Array(repeating: proc_fdinfo(), count: 1024)
        var files: [String] = [], socks: [String] = []
        for i in 0..<fds(pid, buffer: &buf) {
            let fd = buf[i].proc_fd
            if buf[i].proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var v = vnode_fdinfowithpath()
                let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
                if proc_pidfdinfo(pid, fd, PROC_PIDFDVNODEPATHINFO, &v, size) == size {
                    files.append("\(fd)  \(cString(v.pvip.vip_path))")
                }
            } else if buf[i].proc_fdtype == UInt32(PROX_FDTYPE_SOCKET), let s = socket(pid, fd) {
                if s.soi_kind == Int32(SOCKINFO_TCP) {
                    let t = s.soi_proto.pri_tcp, n = t.tcpsi_ini
                    let here = "\(address(n, local: true)):\(port(n.insi_lport))"
                    socks.append(t.tcpsi_state == 1 ? "\(fd)  TCP \(here) listening"
                                 : "\(fd)  TCP \(here) → \(address(n, local: false)):\(port(n.insi_fport))")
                } else if s.soi_kind == Int32(SOCKINFO_IN) {
                    let n = s.soi_proto.pri_in
                    socks.append("\(fd)  UDP \(address(n, local: true)):\(port(n.insi_lport))")
                }
            }
        }
        return (files, socks)
    }
}
