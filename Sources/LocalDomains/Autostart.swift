import Darwin
import Engine
import Foundation

/// Starts the stacks marked "Start when you log in", once per boot (devtopd may restart later without starting them twice).
enum Autostart {
    static var marker: String { LocalDomainsConfig.directory + "/autostarted" }
    /// Kept for the life of devtopd: it reaps the parts it started and notes how each one ended (exits.jsonl), and
    /// takes them out of running.json, so a crash is reported with its exit code and a stop isn't taken for one.
    static let runner = StackRunner()

    static func bootTime() -> Int {
        var tv = timeval(), size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &tv, &size, nil, 0) == 0 else { return 0 }
        return tv.tv_sec
    }

    static func runOncePerBoot(_ say: (String) -> Void) {
        let boot = String(bootTime())
        guard (try? String(contentsOfFile: marker, encoding: .utf8)) != boot else { return }
        FileManager.default.createFile(atPath: marker, contents: Data(boot.utf8), attributes: [.posixPermissions: 0o600])
        let stacks = StackFile.load().filter { $0.autoStart == true }
        guard !stacks.isEmpty else { return }
        let runner = Self.runner
        // Each project on its own thread, so one waiting for its identity server or database doesn't hold up the rest.
        DispatchQueue.concurrentPerform(iterations: stacks.count) { i in
            let s = stacks[i]
            // Parts start after the parts they name in `after`, once those answer (up to a minute each).
            StartOrder.run(s.parts, start: { part in
                if runner.started(s.root, part.name) != nil { return true }
                do {
                    _ = try runner.start(part, in: s.root) { port in SystemLookup.connects(host: "127.0.0.1", port: port, timeout: 0.3) ? "another process" : nil }
                    say("started \(s.name) › \(part.name)")
                    return true
                } catch { say("couldn't start \(s.name) › \(part.name): \(error)"); return false }
            }, note: { part, text in say("\(s.name): \(text)"); StackRunner.note(text, root: s.root, part: part.name) })
        }
    }
}
