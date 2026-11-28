import Foundation

/// PID plus start time, so a recycled PID is never mistaken for the original process.
public struct ProcKey: Hashable, Sendable {
    public let pid: Int32
    public let start: UInt64 // microseconds since epoch
    public init(pid: Int32, start: UInt64) { self.pid = pid; self.start = start }
}

public struct Listener: Hashable, Sendable {
    public let port: UInt16
    public let address: String // "*" means every interface
    public init(port: UInt16, address: String) { self.port = port; self.address = address }
}

public struct Proc: Sendable {
    public let key: ProcKey
    public let ppid: Int32
    public let uid: UInt32
    public let name: String
    public let label: String
    public let command: String
    public let path: String
    public let cwd: String
    public let projectRoot: String?
    public let zombie: Bool
    public let cpu: Double?      // percent of one core; nil = unavailable
    public let memory: UInt64?   // physical footprint; nil = unavailable
    public let listeners: [Listener]
    public let cpuAverage: Double?  // last minute of samples; nil until there are enough
    public let diskRead: Double?, diskWrite: Double? // bytes per second
    public let memoryGrowth: UInt64? // since the start of recent history; nil until it is full
    public var pid: Int32 { key.pid }
    public var project: String? { projectRoot.map { ($0 as NSString).lastPathComponent } }

    public init(key: ProcKey, ppid: Int32, uid: UInt32, name: String, label: String, command: String = "",
                path: String = "", cwd: String = "", projectRoot: String? = nil, zombie: Bool = false,
                cpu: Double? = nil, memory: UInt64? = nil, listeners: [Listener] = [],
                cpuAverage: Double? = nil, memoryGrowth: UInt64? = nil,
                diskRead: Double? = nil, diskWrite: Double? = nil) {
        self.diskRead = diskRead; self.diskWrite = diskWrite
        self.cpuAverage = cpuAverage; self.memoryGrowth = memoryGrowth
        self.key = key; self.ppid = ppid; self.uid = uid; self.name = name; self.label = label
        self.command = command; self.path = path; self.cwd = cwd; self.projectRoot = projectRoot
        self.zombie = zombie; self.cpu = cpu; self.memory = memory; self.listeners = listeners
    }
}

public struct SystemStats: Sendable {
    public var cpu = 0.0          // 0...100 across all cores
    public var memoryUsed: UInt64 = 0
    public var memoryTotal: UInt64 = 0
    public var swapUsed: UInt64 = 0
    public var pressure = 1       // 1 normal, 2 warning, 4 critical
    public var user = 0.0, kernel = 0.0  // percent of all cores
    public var cores: [Double] = []      // percent each, efficiency cores first
    public var efficiencyCores = 0
    public var app: UInt64 = 0, wired: UInt64 = 0, compressed: UInt64 = 0, cached: UInt64 = 0
    public var free: UInt64 { let u = memoryUsed + cached; return memoryTotal > u ? memoryTotal - u : 0 }
    public var down = 0.0, up = 0.0      // bytes per second
    public var received: UInt64 = 0, sent: UInt64 = 0 // since this sampler started
    public var diskTotal: UInt64 = 0, diskFree: UInt64 = 0
    public init() {}
    public func average(_ r: Range<Int>) -> Double? {
        guard !r.isEmpty, r.upperBound <= cores.count else { return nil }
        return cores[r].reduce(0, +) / Double(r.count)
    }
}

public struct Snapshot: Sendable {
    public let procs: [Proc]
    public let system: SystemStats
    public let sampleMillis: Double
    public let restricted: Int
    public init(procs: [Proc], system: SystemStats, sampleMillis: Double, restricted: Int) {
        self.procs = procs; self.system = system; self.sampleMillis = sampleMillis; self.restricted = restricted
    }
}

public struct Detail: Sendable {
    public let key: ProcKey
    public let threads: Int?
    public let files: [String]
    public let sockets: [String]
    public let cpuHistory: [Float]
    public let memoryHistory: [Float]
    public init(key: ProcKey, threads: Int?, files: [String], sockets: [String], cpuHistory: [Float], memoryHistory: [Float]) {
        self.key = key; self.threads = threads; self.files = files; self.sockets = sockets; self.cpuHistory = cpuHistory; self.memoryHistory = memoryHistory
    }
}

public enum ProcTree {
    /// The process and all its descendants, deepest first.
    public static func subtree(of root: ProcKey, in procs: [Proc]) -> [Proc] {
        guard let first = procs.first(where: { $0.key == root }) else { return [] }
        let kids = Dictionary(grouping: procs.filter { $0.pid != $0.ppid }, by: \.ppid)
        var order = [first], seen: Set<ProcKey> = [root], i = 0
        while i < order.count {
            for c in kids[order[i].pid] ?? [] where seen.insert(c.key).inserted { order.append(c) }
            i += 1
        }
        return order.reversed()
    }
}
