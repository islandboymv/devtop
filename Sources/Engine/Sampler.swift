import Darwin
import Foundation

/// Not thread-safe: confine each instance to one serial queue.
/// Not thread-safe: the app calls it from one serial queue only, which is what makes handing it to that queue safe.
public final class Sampler: @unchecked Sendable {
    private final class Record {
        let key: ProcKey
        var comm: String
        var path = "", cwd = "", command = "", label = "", name = ""
        var project: String?
        var metaAt: UInt64 = 0, cwdAt: UInt64 = 0, portsAt: UInt64 = 0
        var system = false
        var cpuTime: UInt64 = 0, cpuAt: UInt64 = 0
        var listeners: [Listener] = []
        var cpuRing: [Float] = [], memRing: [Float] = [], ringPos = 0, samples = 0
        var average = 0.0, readBytes: UInt64 = 0, writtenBytes: UInt64 = 0
        init(_ k: ProcKey, _ c: String) { key = k; comm = c }
    }

    private var records: [ProcKey: Record] = [:]
    private var kinfo = [kinfo_proc](repeating: kinfo_proc(), count: 2048)
    private var fdBuffer = [proc_fdinfo](repeating: proc_fdinfo(), count: 1024)
    private let argBuffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 20, alignment: 16)
    private var projects = ProjectFinder()
    private let timebase: mach_timebase_info_data_t = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t }()
    private let uid = getuid()
    private var portsAt: UInt64 = 0
    private var lastCores: [(user: UInt32, sys: UInt32, idle: UInt32)] = []
    private var lastNet: [UInt16: (down: UInt32, up: UInt32)] = [:]
    private var interfaces: [UInt16: Bool] = [:]
    private var netAt: UInt64 = 0, received: UInt64 = 0, sent: UInt64 = 0
    private let efficiency: Int = {
        // perflevel1 is the efficiency cluster on Apple silicon; absent on Intel.
        var n: Int32 = 0, size = 4
        return sysctlbyname("hw.perflevel1.logicalcpu", &n, &size, nil, 0) == 0 ? Int(n) : 0
    }()
    private let historyLength = 120

    public init() {}
    deinit { argBuffer.deallocate() }

    private func nanos(_ ticks: UInt64) -> UInt64 {
        let r = ticks.multipliedFullWidth(by: UInt64(timebase.numer))
        return UInt64(timebase.denom).dividingFullWidth(r).quotient
    }

    private func listProcesses() -> Int {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        let stride = MemoryLayout<kinfo_proc>.stride
        for _ in 0..<6 {
            var n = kinfo.count * stride
            let r = kinfo.withUnsafeMutableBytes { sysctl(&mib, 4, $0.baseAddress, &n, nil, 0) }
            if r == 0 { return n / stride }
            guard errno == ENOMEM else { return 0 }
            kinfo = Array(repeating: kinfo_proc(), count: kinfo.count * 2)
        }
        return 0
    }

    public func sample() -> Snapshot {
        let now = DispatchTime.now().uptimeNanoseconds
        let scanPorts = portsAt == 0 || now - portsAt > 3_900_000_000
        if scanPorts { portsAt = now; projects.reset() }
        let count = listProcesses()
        var procs: [Proc] = []; procs.reserveCapacity(count)
        var live: [ProcKey: Record] = [:]; live.reserveCapacity(count)
        var restricted = 0

        for i in 0..<count {
            let pid = kinfo[i].kp_proc.p_pid
            if pid == 0 { continue }
            let key = ProcKey(pid: pid, start: Kernel.startTime(kinfo[i]))
            let comm = cString(kinfo[i].kp_proc.p_comm)
            let owner = kinfo[i].kp_eproc.e_ucred.cr_uid
            let zombie = Int32(kinfo[i].kp_proc.p_stat) == SZOMB
            let rec = records[key] ?? Record(key, comm)
            live[key] = rec

            if !zombie {
                let age = now &- rec.metaAt
                // exec() keeps the PID, and shells change directory, so metadata is refreshed now and then.
                // Staggering by PID avoids refreshing every process in one tick.
                let due = rec.metaAt == 0 || rec.comm != comm
                    || (owner == uid && age > 60_000_000_000 + UInt64(pid % 32) * 1_000_000_000)
                if due { refresh(rec, comm, own: owner == uid); rec.metaAt = now; rec.cwdAt = now }
                else if owner == uid, !rec.system, now &- rec.cwdAt > 10_000_000_000 + UInt64(pid % 8) * 1_000_000_000 {
                    rec.cwdAt = now
                    let d = Kernel.cwd(pid)
                    if d != rec.cwd { rec.cwd = d }
                    rec.project = projects.root(for: d)
                }
                // macOS's own agents rarely change ports, so they are scanned far less often.
                if scanPorts, owner == uid, !rec.system || now &- rec.portsAt > 30_000_000_000 + UInt64(pid % 16) * 1_000_000_000 {
                    rec.portsAt = now
                    rec.listeners = Kernel.listeners(pid, buffer: &fdBuffer) }
            } else {
                rec.listeners = []
                if rec.name.isEmpty { rec.name = comm; rec.label = comm }
            }

            var cpu: Double?, mem: UInt64?, read: Double?, write: Double?
            if !zombie {
                var r = rusage_info_v4()
                // Other users' usage needs root, so skip a call that can only fail.
                let ok = owner != uid && uid != 0 ? -1 : withUnsafeMutablePointer(to: &r) {
                    $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
                }
                if ok == 0 {
                    let t = DispatchTime.now().uptimeNanoseconds
                    let total = nanos(r.ri_user_time &+ r.ri_system_time)
                    mem = r.ri_phys_footprint
                    if rec.cpuAt != 0, t > rec.cpuAt {
                        let dt = Double(t - rec.cpuAt) / 1e9
                        read = r.ri_diskio_bytesread >= rec.readBytes ? Double(r.ri_diskio_bytesread - rec.readBytes) / dt : 0
                        write = r.ri_diskio_byteswritten >= rec.writtenBytes ? Double(r.ri_diskio_byteswritten - rec.writtenBytes) / dt : 0
                        cpu = total >= rec.cpuTime ? Double(total - rec.cpuTime) / Double(t - rec.cpuAt) * 100 : 0
                    }
                    if let cpu {
                        rec.samples += 1
                        rec.average += (cpu - rec.average) / Double(min(rec.samples, 30))
                    }
                    rec.readBytes = r.ri_diskio_bytesread; rec.writtenBytes = r.ri_diskio_byteswritten
                    rec.cpuTime = total; rec.cpuAt = t
                    push(rec, Float(cpu ?? 0), Float(r.ri_phys_footprint))
                } else { restricted += 1 }
            }
            procs.append(Proc(key: key, ppid: kinfo[i].kp_eproc.e_ppid, uid: owner, name: rec.name, label: rec.label,
                              command: rec.command, path: rec.path, cwd: rec.cwd, projectRoot: rec.project,
                              zombie: zombie, cpu: cpu, memory: mem, listeners: rec.listeners,
                              cpuAverage: rec.samples >= 30 ? rec.average : nil,
                              memoryGrowth: growth(rec, mem), diskRead: read, diskWrite: write))
        }
        records = live
        RuntimeLabel.inherit(&procs)
        let sys = systemStats()
        let ms = Double(DispatchTime.now().uptimeNanoseconds - now) / 1e6
        return Snapshot(procs: procs, system: sys, sampleMillis: ms, restricted: restricted)
    }

    private func refresh(_ r: Record, _ comm: String, own: Bool) {
        let pid = r.key.pid
        r.comm = comm
        r.path = Kernel.path(pid)
        r.system = r.path.hasPrefix("/System/") || r.path.hasPrefix("/usr/libexec/")
        r.name = r.path.isEmpty ? comm : (r.path as NSString).lastPathComponent
        var args: [String] = []
        if own {
            args = Kernel.arguments(pid, buffer: argBuffer)
            r.cwd = Kernel.cwd(pid)
            r.project = projects.root(for: r.cwd)
        }
        r.command = args.isEmpty ? r.path : args.joined(separator: " ")
        r.label = RuntimeLabel.label(name: r.name, args: args, path: r.path)
    }

    private func growth(_ r: Record, _ now: UInt64?) -> UInt64? {
        guard let now, r.memRing.count == historyLength else { return nil }
        let old = UInt64(r.memRing[r.ringPos])
        return now > old ? now - old : 0
    }

    private func push(_ r: Record, _ cpu: Float, _ mem: Float) {
        if r.cpuRing.count < historyLength { r.cpuRing.append(cpu); r.memRing.append(mem) }
        else {
            r.cpuRing[r.ringPos] = cpu; r.memRing[r.ringPos] = mem
            r.ringPos = (r.ringPos + 1) % historyLength
        }
    }

    /// Only system totals: a few microseconds, for the menu bar while the window is hidden.
    public func systemOnly() -> SystemStats { systemStats() }

    public func detail(_ key: ProcKey) -> Detail? {
        guard let r = records[key], Kernel.identity(key.pid) == key else { return nil }
        let f = Kernel.openFiles(key.pid)
        func ordered(_ a: [Float]) -> [Float] { Array(a[r.ringPos...] + a[..<r.ringPos]) }
        return Detail(key: key, threads: Kernel.threads(key.pid), files: f.files, sockets: f.sockets,
                      cpuHistory: ordered(r.cpuRing), memoryHistory: ordered(r.memRing))
    }

    private func systemStats() -> SystemStats {
        var s = SystemStats()
        s.memoryTotal = ProcessInfo.processInfo.physicalMemory
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        cores(host, &s)
        network(&s)
        var fs = statfs()
        if statfs("/System/Volumes/Data", &fs) == 0 {
            s.diskTotal = fs.f_blocks * UInt64(fs.f_bsize); s.diskFree = fs.f_bavail * UInt64(fs.f_bsize)
        }
        var n: mach_msg_type_number_t
        var vm = vm_statistics64()
        n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let b = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(host, HOST_VM_INFO64, $0, &n) }
        }
        if b == KERN_SUCCESS {
            // Same definition as Activity Monitor: app memory + wired + compressed.
            let page = UInt64(getpagesize())
            s.app = UInt64(max(0, Int64(vm.internal_page_count) - Int64(vm.purgeable_count))) * page
            s.wired = UInt64(vm.wire_count) * page
            s.compressed = UInt64(vm.compressor_page_count) * page
            s.cached = (UInt64(vm.external_page_count) + UInt64(vm.purgeable_count)) * page
            s.memoryUsed = s.app + s.wired + s.compressed
        }
        var sw = xsw_usage(), size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &sw, &size, nil, 0) == 0 { s.swapUsed = sw.xsu_used }
        var p: Int32 = 1; size = 4
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &p, &size, nil, 0) == 0 { s.pressure = Int(p) }
        return s
    }

    private func cores(_ host: mach_port_t, _ s: inout SystemStats) {
        var count: natural_t = 0, n: mach_msg_type_number_t = 0, info: processor_info_array_t?
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &n) == KERN_SUCCESS, let info else { return }
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(n) * vm_size_t(MemoryLayout<integer_t>.size)) }
        var now: [(user: UInt32, sys: UInt32, idle: UInt32)] = []
        for i in 0..<Int(count) {
            func t(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[i * Int(CPU_STATE_MAX) + Int(state)]) }
            now.append((t(CPU_STATE_USER) &+ t(CPU_STATE_NICE), t(CPU_STATE_SYSTEM), t(CPU_STATE_IDLE)))
        }
        if lastCores.count == now.count {
            var u = 0.0, k = 0.0, all = 0.0
            for (a, b) in zip(lastCores, now) { // counters are 32-bit and wrap
                let du = Double(b.user &- a.user), dk = Double(b.sys &- a.sys), total = du + dk + Double(b.idle &- a.idle)
                s.cores.append(total > 0 ? (du + dk) / total * 100 : 0)
                u += du; k += dk; all += total
            }
            if all > 0 { s.user = u / all * 100; s.kernel = k / all * 100; s.cpu = s.user + s.kernel }
        }
        s.efficiencyCores = efficiency
        lastCores = now
    }

    /// Wi-Fi and Ethernet only; VPN and bridge traffic already passes through these.
    private func network(_ s: inout SystemStats) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], n = 0
        guard sysctl(&mib, 6, nil, &n, nil, 0) == 0, n > 0 else { return }
        n += 4096
        var buf = [UInt8](repeating: 0, count: n)
        guard sysctl(&mib, 6, &buf, &n, nil, 0) == 0 else { return }
        // macOS gives apps only the low 32 bits of these counters, so differences are taken per interface with wrap-around.
        var now: [UInt16: (down: UInt32, up: UInt32)] = [:]
        buf.withUnsafeBytes { b in
            var o = 0
            while o + MemoryLayout<if_msghdr>.size <= n {
                let len = Int(b.loadUnaligned(fromByteOffset: o, as: UInt16.self))
                guard len > 0 else { break }
                if Int32(b[o + 3]) == RTM_IFINFO2, o + MemoryLayout<if_msghdr2>.size <= n {
                    let m = b.loadUnaligned(fromByteOffset: o, as: if_msghdr2.self)
                    // Looking up a name is the expensive part, so each interface is asked once.
                    let wanted = interfaces[m.ifm_index] ?? {
                        var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                        let en = if_indextoname(UInt32(m.ifm_index), &name) != nil && name[0] == 101 && name[1] == 110 // "en"
                        interfaces[m.ifm_index] = en
                        return en
                    }()
                    if wanted {
                        now[m.ifm_index] = (UInt32(truncatingIfNeeded: m.ifm_data.ifi_ibytes), UInt32(truncatingIfNeeded: m.ifm_data.ifi_obytes))
                    }
                }
                o += len
            }
        }
        let t = DispatchTime.now().uptimeNanoseconds
        if netAt != 0, t > netAt {
            var down: UInt64 = 0, up: UInt64 = 0
            for (i, n) in now {
                guard let l = lastNet[i] else { continue }
                // A jump of over 2 GB between samples means the interface reset, not real traffic.
                let d = n.down &- l.down, u = n.up &- l.up
                if d < 1 << 31 { down += UInt64(d) }
                if u < 1 << 31 { up += UInt64(u) }
            }
            let dt = Double(t - netAt) / 1e9
            s.down = Double(down) / dt; s.up = Double(up) / dt
            received += down; sent += up
        }
        s.received = received; s.sent = sent
        lastNet = now; netAt = t
    }
}
