import Foundation

/// A booted iOS, watchOS, tvOS or visionOS simulator.
public struct BootedSimulator: Identifiable, Sendable, Equatable {
    public let udid: String
    public let name: String
    /// "iOS 27.2"
    public let runtime: String
    /// Memory of every process the simulator runs, and how many there are; nil until the processes are seen.
    public var memory: UInt64?
    public var processes: Int
    public var id: String { udid }
    public init(udid: String, name: String, runtime: String, memory: UInt64? = nil, processes: Int = 0) {
        self.udid = udid; self.name = name; self.runtime = runtime; self.memory = memory; self.processes = processes
    }
}

/// Xcode's simulators. Whether one runs is read from the process list Devtop already has; simctl is asked only then.
public enum Simulators {
    public static var installed: Bool {
        FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/Developer/CoreSimulator/Devices")
    }

    /// Each booted simulator's launchd_sim, by the simulator's id. Its command names the device's folder:
    /// `launchd_sim …/CoreSimulator/Devices/<UDID>/data/var/run/launchd_bootstrap.plist`.
    public static func roots(_ procs: [Proc]) -> [String: Int32] {
        var r: [String: Int32] = [:]
        for p in procs where p.name == "launchd_sim" {
            guard let range = p.command.range(of: "/CoreSimulator/Devices/") else { continue }
            let udid = p.command[range.upperBound...].prefix { $0 != "/" }
            if udid.count == 36 { r[String(udid)] = p.pid }
        }
        return r
    }

    /// The memory of a simulator's launchd_sim and everything under it, and how many processes that is.
    public static func usage(of root: Int32, in procs: [Proc]) -> (memory: UInt64, processes: Int) {
        var children: [Int32: [Proc]] = [:]
        for p in procs { children[p.ppid, default: []].append(p) }
        var memory = procs.first { $0.pid == root }?.memory ?? 0, count = 1, stack = [root]
        while let pid = stack.popLast() {
            for c in children[pid] ?? [] { memory += c.memory ?? 0; count += 1; stack.append(c.pid) }
        }
        return (memory, count)
    }

    /// An app running in a simulator, and the port on this Mac it's connected to (Metro, a dev server, an API).
    public struct App: Sendable, Equatable, Identifiable {
        public let udid: String, name: String, pid: Int32
        public let ports: [UInt16]
        public var id: String { "\(udid)|\(pid)" }
    }

    /// Apps installed in a simulator (not the simulator's own system apps) that talk to one of the given ports.
    /// Shows which booted simulator runs a project's app: an Expo or React Native app keeps a connection to Metro.
    public static func apps(_ procs: [Proc], ports: Set<UInt16>, connected: (Int32) -> Set<UInt16> = Kernel.connectedPorts) -> [App] {
        guard !ports.isEmpty else { return [] }
        let roots = roots(procs)
        guard !roots.isEmpty else { return [] }
        return procs.compactMap { p -> App? in
            guard let r = p.path.range(of: "/CoreSimulator/Devices/"), p.path.contains("/data/Containers/Bundle/Application/") else { return nil }
            let udid = String(p.path[r.upperBound...].prefix { $0 != "/" })
            guard roots[udid] != nil else { return nil }
            let hit = connected(p.pid).intersection(ports)
            guard !hit.isEmpty else { return nil }
            return App(udid: udid, name: (p.path as NSString).lastPathComponent, pid: p.pid, ports: hit.sorted())
        }
    }

    /// The answer of `xcrun simctl list devices booted -j`, as booted simulators without their memory.
    public static func parse(_ data: Data) -> [BootedSimulator]? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let all = j["devices"] as? [String: [[String: Any]]] else { return nil }
        return all.flatMap { key, devices in
            devices.compactMap { d -> BootedSimulator? in
                guard d["state"] as? String == "Booted", let udid = d["udid"] as? String, let name = d["name"] as? String else { return nil }
                return BootedSimulator(udid: udid, name: name, runtime: runtime(key))
            }
        }.sorted { ($0.name, $0.udid) < ($1.name, $1.udid) }
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-27-2" → "iOS 27.2"; also "…xrOS-2-0" → "visionOS 2.0".
    public static func runtime(_ key: String) -> String {
        let last = key.split(separator: ".").last.map(String.init) ?? key
        let parts = last.split(separator: "-")
        guard let os = parts.first else { return last }
        let numbers = parts.dropFirst().prefix { $0.allSatisfy(\.isNumber) }
        let name = os == "xrOS" ? "visionOS" : String(os)
        return numbers.isEmpty ? name : name + " " + numbers.joined(separator: ".")
    }

    /// The booted simulators with their memory, or nil when simctl didn't answer.
    public static func booted(procs: [Proc]) -> [BootedSimulator]? {
        guard let out = simctl(["list", "devices", "booted", "-j"]), var list = parse(Data(out.utf8)) else { return nil }
        let roots = roots(procs)
        for i in list.indices {
            if let root = roots[list[i].udid] { let u = usage(of: root, in: procs); list[i].memory = u.memory; list[i].processes = u.processes }
        }
        return list
    }

    /// Shuts a simulator down, as Device › Shut Down in Simulator does. nil on success, else what went wrong.
    public static func shutDown(_ udid: String) -> String? {
        guard udid.count == 36, udid.allSatisfy({ $0.isHexDigit || $0 == "-" }) else { return "That isn't a simulator id." }
        return simctl(["shutdown", udid], timeout: 60) == nil ? "simctl couldn't shut it down." : nil
    }

    private static func simctl(_ args: [String], timeout: Double = 10) -> String? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun"); p.arguments = ["simctl"] + args
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let t = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: t)
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); t.cancel()
        return p.terminationStatus == 0 ? String(decoding: d, as: UTF8.self) : nil
    }
}
