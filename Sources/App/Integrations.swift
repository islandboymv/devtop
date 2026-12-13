import AppKit
import Engine

struct AppLink: Identifiable, Equatable { let name: String, bundle: String; var id: String { bundle } }

/// Apps found on this Mac. Nothing is installed or configured for the user.
@MainActor enum Integrations {
    private static func installed(_ l: [(String, String)]) -> [AppLink] {
        l.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.1) != nil }.map { AppLink(name: $0.0, bundle: $0.1) }
    }
    static let editors = installed([("Visual Studio Code", "com.microsoft.VSCode"), ("Cursor", "com.todesktop.230313mzl4w4u92"), ("Windsurf", "com.exafunction.windsurf"),
        ("Zed", "dev.zed.Zed"), ("PhpStorm", "com.jetbrains.PhpStorm"), ("WebStorm", "com.jetbrains.WebStorm"), ("PyCharm", "com.jetbrains.pycharm"), ("GoLand", "com.jetbrains.goland"),
        ("IntelliJ IDEA", "com.jetbrains.intellij"), ("Sublime Text", "com.sublimetext.4"), ("Nova", "com.panic.Nova"), ("Android Studio", "com.google.android.studio"), ("Xcode", "com.apple.dt.Xcode")])
    static let terminals = installed([("Warp", "dev.warp.Warp-Stable"), ("iTerm", "com.googlecode.iterm2"), ("Ghostty", "com.mitchellh.ghostty"), ("kitty", "net.kovidgoyal.kitty"),
        ("WezTerm", "com.github.wez.wezterm"), ("Terminal", "com.apple.Terminal")])
    static let gitClients = installed([("GitHub Desktop", "com.github.GitHubClient"), ("Fork", "com.DanPristupov.Fork"), ("Tower", "com.fournova.Tower3"), ("Sourcetree", "com.torusknot.SourceTreeNotMAS")])
    static let database = installed([("TablePlus", "com.tinyapp.TablePlus"), ("DBngin", "com.tinyapp.DBngin")])
    static let others = installed([("Docker", "com.docker.docker"), ("OrbStack", "dev.kdrag0n.MacVirt"), ("Herd", "de.beyondco.herd"), ("Postman", "com.postmanlabs.mac"), ("Insomnia", "com.insomnia.app")])

    static func preferred(_ key: String, _ list: [AppLink]) -> AppLink? {
        let b = UserDefaults.standard.string(forKey: key)
        return list.first { $0.bundle == b } ?? list.first
    }
    static var editor: AppLink? { preferred("editor", editors) }
    static var terminal: AppLink? { preferred("terminal", terminals) }

    static func open(_ folder: String, in app: AppLink?) {
        guard let app, let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundle) else { return }
        var target = URL(fileURLWithPath: folder)
        // Xcode opens projects rather than folders when one is present.
        if app.bundle == "com.apple.dt.Xcode", let names = try? FileManager.default.contentsOfDirectory(atPath: folder),
           let p = names.first(where: { $0.hasSuffix(".xcworkspace") }) ?? names.first(where: { $0.hasSuffix(".xcodeproj") }) ?? names.first(where: { $0 == "Package.swift" }) {
            target.appendPathComponent(p)
        }
        NSWorkspace.shared.open([target], withApplicationAt: u, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }
    /// Runs a command in a new window of the chosen terminal: a small .command script, which Terminal, iTerm and Warp
    /// run when they open it. Other terminals can't, so Terminal runs it for them.
    static func run(_ command: String, in app: AppLink?, name: String = "devtop") {
        let dir = Paths.support + "/run"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = dir + "/\(name.replacingOccurrences(of: "[^A-Za-z0-9_.-]", with: "-", options: .regularExpression)).command"
        FileManager.default.createFile(atPath: file, contents: Data("#!/bin/zsh -l\nclear\n\(command)\n".utf8), attributes: [.posixPermissions: 0o700])
        let runs = ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable"]
        let bundle = app.map(\.bundle).flatMap { runs.contains($0) ? $0 : nil } ?? "com.apple.Terminal"
        guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
        NSWorkspace.shared.open([URL(fileURLWithPath: file)], withApplicationAt: u, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }
    /// Opens a file at a line in the chosen editor, using each editor's own link format; others just open the file.
    static func openFile(_ path: String, line: Int, column: Int? = nil) {
        guard FileManager.default.fileExists(atPath: path) else { return }
        let enc = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        let q = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? path
        let col = column ?? 1
        let link: String? = switch editor?.bundle {
        case "com.microsoft.VSCode": "vscode://file\(enc):\(line):\(col)"
        case "com.todesktop.230313mzl4w4u92": "cursor://file\(enc):\(line):\(col)"
        case "com.exafunction.windsurf": "windsurf://file\(enc):\(line):\(col)"
        case "dev.zed.Zed": "zed://file\(enc):\(line):\(col)"
        case "com.sublimetext.4": "subl://open?url=file://\(q)&line=\(line)&column=\(col)"
        case "com.panic.Nova": "nova://open?path=\(q)&line=\(line)"
        case let b? where b.hasPrefix("com.jetbrains.") || b == "com.google.android.studio": "jetbrains://\(jetbrainsTool(b))/navigate/reference?path=\(q):\(line - 1)"
        default: nil
        }
        if let link, let u = URL(string: link), NSWorkspace.shared.urlForApplication(toOpen: u) != nil { NSWorkspace.shared.open(u); return }
        if editor?.bundle == "com.apple.dt.Xcode" {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/xed"); p.arguments = ["--line", String(line), path]
            if (try? p.run()) != nil { return }
        }
        open(path, in: editor)
    }
    private static func jetbrainsTool(_ bundle: String) -> String {
        switch bundle {
        case "com.jetbrains.PhpStorm": "php-storm"
        case "com.jetbrains.WebStorm": "web-storm"
        case "com.jetbrains.pycharm": "pycharm"
        case "com.jetbrains.goland": "goland"
        case "com.google.android.studio": "studio"
        default: "idea"
        }
    }
    static func launch(_ app: AppLink) {
        guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundle) else { return }
        NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    /// Herd or Valet address for a Laravel-style project in a parked or linked folder.
    static func herdSite(_ root: String) -> URL? {
        let base = NSHomeDirectory() + "/Library/Application Support/Herd/config/valet", name = (root as NSString).lastPathComponent
        guard FileManager.default.fileExists(atPath: root + "/composer.json") || FileManager.default.fileExists(atPath: root + "/public/index.php"),
              let d = FileManager.default.contents(atPath: base + "/config.json"), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        let parked = (j["paths"] as? [String] ?? []).contains((root as NSString).deletingLastPathComponent)
        let linked = (try? FileManager.default.destinationOfSymbolicLink(atPath: base + "/Sites/" + name)) != nil
        return parked || linked ? URL(string: "http://\(name.lowercased()).\(j["tld"] as? String ?? "test")") : nil
    }

    /// Opens a local database in TablePlus when it is installed.
    static func databaseURL(_ s: Server) -> URL? {
        guard database.contains(where: { $0.name == "TablePlus" }) else { return nil }
        switch s.proc.name.lowercased() {
        case "postgres": return URL(string: "postgresql://postgres@127.0.0.1:\(s.port)")
        case "mysqld", "mariadbd": return URL(string: "mysql://root@127.0.0.1:\(s.port)")
        case "redis-server": return URL(string: "redis://127.0.0.1:\(s.port)")
        default: return nil
        }
    }

    static func lanAddress() -> String? {
        if Demo.on { return "192.168.1.24" } // demo media never shows this Mac's real address
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var i = list
        while let a = i?.pointee {
            if let sa = a.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET), String(cString: a.ifa_name).hasPrefix("en"), Int32(a.ifa_flags) & IFF_UP != 0 {
                var h = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &h, socklen_t(h.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let s = String(cString: h)
                    if !s.hasPrefix("169.254") { return s }
                }
            }
            i = a.ifa_next
        }
        return nil
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? { nil }
    }
    /// One request, only when the user asks: automatic probes would fill dev server logs and trigger compiles.
    static func check(_ u: URL) async -> String {
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 8
        let session = URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil), t = Date()
        defer { session.finishTasksAndInvalidate() }
        do {
            let (_, r) = try await session.data(from: u)
            return "\((r as? HTTPURLResponse)?.statusCode ?? 0) in \(Int(-t.timeIntervalSinceNow * 1000)) ms"
        } catch let e as URLError { return e.code == .timedOut ? "Timed out" : "No HTTP response" }
        catch { return "No HTTP response" }
    }

    /// A Markdown summary for an issue, a chat or a coding agent.
    static func report(_ title: String, _ procs: [Proc], git: GitInfo?) -> String {
        var o = "## \(title)\n\n"
        if let git { o += "Git: \(git.summary)\n\n" }
        o += "| Process | PID | CPU | Memory | Ports | Uptime |\n|---|---|---|---|---|---|\n"
        for p in procs.sorted(by: { ($0.memory ?? 0) > ($1.memory ?? 0) }) {
            o += "| \(p.label) | \(p.pid) | \(Format.cpu(p.cpu)) | \(Format.memory(p.memory)) | \(Set(p.listeners.map(\.port)).sorted().map(String.init).joined(separator: ", ")) | \(Format.uptime(p.key)) |\n"
        }
        return o
    }
}
