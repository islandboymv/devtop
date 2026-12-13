import Darwin
import Foundation

/// Installing and removing local domains: devtopd's LaunchAgent, the root helper and the uninstall steps. Shared by the app
/// (which asks for the password with macOS's administrator prompt) and `devtop domains setup` (which uses sudo).
public enum LocalDomainsInstaller {
    /// Runs a shell script as root; returns nil when it worked, else what went wrong.
    public typealias Administrator = (_ script: String, _ reason: String) -> String?

    /// devtopd and the helper sit next to the running binary: Devtop.app/Contents/Helpers for the command-line tool, the build folder
    /// during development, or Contents/Helpers of the app bundle for the app itself.
    public static func bundled(_ name: String, bundle: Bundle = .main) -> String? {
        var candidates = [bundle.bundleURL.appendingPathComponent("Contents/Helpers/\(name)").path]
        if let exe = bundle.executableURL?.resolvingSymlinksInPath() { candidates.append(exe.deletingLastPathComponent().appendingPathComponent(name).path) }
        let arg0 = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        candidates.append(arg0.deletingLastPathComponent().appendingPathComponent(name).path)
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    @discardableResult
    public static func launchctl(_ args: [String]) -> (Int32, String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl"); p.arguments = args
        p.standardOutput = pipe; p.standardError = pipe
        guard (try? p.run()) != nil else { return (-1, "launchctl didn't run") }
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
    static var agentTarget: String { "gui/\(getuid())/\(LocalDomainsConfig.label)" }

    /// Writes devtopd's LaunchAgent (it starts at login, as this user) and starts it; waits up to 10 seconds for its socket.
    public static func startService(binary: String) -> String? {
        let plist: [String: Any] = [
            "Label": LocalDomainsConfig.label,
            "ProgramArguments": [binary],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "StandardOutPath": LocalDomainsConfig.log,
            "StandardErrorPath": LocalDomainsConfig.log,
            "ProcessType": "Interactive",
        ]
        let path = LocalDomainsConfig.agentPlist, fm = FileManager.default
        try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: Paths.logs, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: LocalDomainsConfig.settingsFile) { try? LocalDomainsSettings().save() }
        guard (plist as NSDictionary).write(toFile: path, atomically: true) else { return "Couldn't write \(path)." }
        launchctl(["bootout", agentTarget])
        let r = launchctl(["bootstrap", "gui/\(getuid())", path])
        if r.0 != 0, !r.1.contains("already") { return "launchctl couldn't start devtopd: \(r.1)" }
        for _ in 0..<40 {
            if DaemonClient().reachable { return nil }
            usleep(250_000)
        }
        return "devtopd didn't start. Its log is in ~/Library/Logs/Devtop/devtopd.log."
    }

    public static func restartService() -> String? {
        launchctl(["kickstart", "-k", agentTarget])
        for _ in 0..<40 { if DaemonClient().reachable { return nil }; usleep(250_000) }
        return "devtopd didn't come back. Its log is in ~/Library/Logs/Devtop/devtopd.log."
    }
    public static func stopService() { launchctl(["bootout", agentTarget]) }

    /// The root script that installs the helper as a LaunchDaemon.
    public static func helperScript(binary: String, uid: uid_t = getuid()) -> String {
        let H = LocalDomainsHelper.self, label = LocalDomainsConfig.helperLabel
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>Label</key><string>\(label)</string>
        <key>ProgramArguments</key><array><string>\(H.binary)</string></array>
        <key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
        <key>StandardOutPath</key><string>\(H.log)</string><key>StandardErrorPath</key><string>\(H.log)</string>
        </dict></plist>
        """
        return """
        set -e
        mkdir -p /Library/PrivilegedHelperTools '\(H.folder)' /Library/Logs/Devtop
        /usr/bin/install -m 0755 -o root -g wheel \(Shell.quote(binary)) '\(H.binary)'
        printf '{"uid":%d}\\n' \(uid) > '\(H.config)'
        chmod 600 '\(H.config)'
        cat > '\(H.plist)' <<'PLIST'
        \(plist)
        PLIST
        chown root:wheel '\(H.plist)'
        chmod 644 '\(H.plist)'
        launchctl bootout system/\(label) >/dev/null 2>&1 || true
        launchctl bootstrap system '\(H.plist)'
        """
    }

    public static func installHelper(binary: String, admin: Administrator) -> String? {
        if let e = admin(helperScript(binary: binary), "install its network helper, which lets macOS find your local domains") { return e }
        for _ in 0..<40 {
            if (try? LocalDomainsHelper.status()) != nil { return nil }
            usleep(250_000)
        }
        return "The helper didn't start. Its log is in /Library/Logs/Devtop/helper.log."
    }

    public static var removeHelperScript: String {
        let H = LocalDomainsHelper.self
        return """
        launchctl bootout system/\(LocalDomainsConfig.helperLabel) >/dev/null 2>&1 || true
        rm -f '\(H.plist)' '\(H.binary)' '\(H.socket)' '\(H.config)' '\(H.stateFile)' '\(H.anchorFile)'
        /sbin/pfctl -a '\(H.anchor)' -F all >/dev/null 2>&1 || true
        """
    }

    /// Everything off this Mac except, unless `everything`, the domains and certificates (so setting up again restores them).
    /// Certificate trust is removed by the caller (it lives in the user's trust settings).
    public static func remove(everything: Bool, admin: Administrator) -> String? {
        _ = try? LocalDomainsHelper.send(HelperRequest(op: .clear))
        if FileManager.default.fileExists(atPath: LocalDomainsHelper.plist) || LocalDomainsHelper.installed {
            if let e = admin(removeHelperScript, "remove its network helper") { return e }
        }
        stopService()
        try? FileManager.default.removeItem(atPath: LocalDomainsConfig.agentPlist)
        if everything { try? FileManager.default.removeItem(atPath: LocalDomainsConfig.directory) }
        return nil
    }

    /// Root through sudo, for the command-line tool (sudo asks for the password in the terminal).
    public static func sudo(_ script: String, _ reason: String) -> String? {
        print("Devtop needs your password to \(reason).")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo"); p.arguments = ["/bin/sh", "-c", script]
        guard (try? p.run()) != nil else { return "sudo didn't run." }
        p.waitUntilExit()
        return p.terminationStatus == 0 ? nil : "That didn't work (exit \(p.terminationStatus))."
    }

    /// The certificate authority in this user's trust settings, through the security tool (macOS asks for the password).
    public static func trustWithSecurityTool() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["add-trusted-cert", "-r", "trustRoot", "-p", "ssl", "-p", "basic", "-k", NSHomeDirectory() + "/Library/Keychains/login.keychain-db", LocalDomainsConfig.caCertificate]
        guard (try? p.run()) != nil else { return "security didn't run." }
        p.waitUntilExit()
        return p.terminationStatus == 0 ? nil : "macOS didn't trust the certificate authority (exit \(p.terminationStatus))."
    }

    /// Whether macOS trusts the certificate authority for this user.
    public static func trusted() -> Bool? {
        guard FileManager.default.fileExists(atPath: LocalDomainsConfig.caCertificate) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["verify-cert", "-c", LocalDomainsConfig.caCertificate, "-p", "basic", "-L", "-q"]
        p.standardOutput = Pipe(); p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
}
