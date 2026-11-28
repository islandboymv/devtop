import Darwin
import Foundation

public struct StorageItem: Identifiable, Sendable {
    public let name: String, path: String, bytes: UInt64, kind: String, hint: String
    public var id: String { path }
    public init(name: String, path: String, bytes: UInt64, kind: String, hint: String) {
        self.name = name; self.path = path; self.bytes = bytes; self.kind = kind; self.hint = hint
    }
}

public enum Storage {
    /// (name, path below home, the tool's own command for clearing it)
    static let caches: [(String, String, String)] = [
        ("Xcode derived data", "Library/Developer/Xcode/DerivedData", "Xcode › Settings › Locations"),
        ("Xcode device support", "Library/Developer/Xcode/iOS DeviceSupport", ""), ("Simulators", "Library/Developer/CoreSimulator", "xcrun simctl delete unavailable"),
        ("npm cache", ".npm", "npm cache clean --force"), ("pnpm store", "Library/pnpm", "pnpm store prune"), ("pnpm cache", "Library/Caches/pnpm", "pnpm cache delete"),
        ("Yarn cache", "Library/Caches/Yarn", "yarn cache clean"), ("Bun cache", ".bun/install/cache", "bun pm cache rm"),
        ("Homebrew cache", "Library/Caches/Homebrew", "brew cleanup -s"), ("Composer cache", "Library/Caches/composer", "composer clear-cache"),
        ("pip cache", "Library/Caches/pip", "pip cache purge"), ("uv cache", ".cache/uv", "uv cache clean"), ("Gradle", ".gradle", "gradle --stop"),
        ("Cargo registry", ".cargo/registry", "cargo cache -a"), ("Go modules", "go/pkg/mod", "go clean -modcache"), ("CocoaPods cache", "Library/Caches/CocoaPods", "pod cache clean --all"),
        ("Playwright browsers", "Library/Caches/ms-playwright", "npx playwright uninstall --all"), ("Docker Desktop", "Library/Containers/com.docker.docker", "docker system prune"),
        ("Hugging Face", ".cache/huggingface", "huggingface-cli delete-cache"), ("Ollama models", ".ollama/models", "ollama rm <model>"), ("Expo", ".expo", ""),
    ]
    static let buildFolders: Set<String> = ["node_modules", "vendor", "target", ".next", ".nuxt", "dist", "build", ".build", "DerivedData", ".venv", "venv", "Pods", ".turbo", ".gradle"]

    /// Bytes on disk. Doesn't follow links or cross onto other volumes; stops early when cancelled.
    public static func size(_ path: String, cancelled: () -> Bool = { false }) -> UInt64 {
        guard let c = strdup(path) else { return 0 }
        defer { free(c) }
        var argv: [UnsafeMutablePointer<CChar>?] = [c, nil], total: UInt64 = 0, n = 0
        guard let f = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return 0 }
        defer { fts_close(f) }
        while let e = fts_read(f) {
            n += 1
            if n % 2048 == 0, cancelled() { break }
            let info = Int32(e.pointee.fts_info)
            if info == FTS_F || info == FTS_D || info == FTS_SL, let s = e.pointee.fts_statp {
                total += UInt64(max(0, s.pointee.st_blocks)) * 512 / (info == FTS_F ? UInt64(max(1, s.pointee.st_nlink)) : 1)
            }
        }
        return total
    }

    public static func scan(home: String = NSHomeDirectory(), projects: String?, cancelled: @escaping () -> Bool, found: @escaping (StorageItem) -> Void) {
        for (name, p, hint) in caches {
            if cancelled() { return }
            let path = home + "/" + p
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let b = size(path, cancelled: cancelled)
            if b > 5 << 20 { found(.init(name: name, path: path, bytes: b, kind: "Cache", hint: hint)) }
        }
        guard let projects else { return }
        walk(projects, 0, root: projects, cancelled, found)
    }

    private static func walk(_ dir: String, _ depth: Int, root: String, _ cancelled: () -> Bool, _ found: (StorageItem) -> Void) {
        guard depth < 5, !cancelled(), let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        for n in names {
            let path = dir + "/" + n
            var s = stat()
            guard lstat(path, &s) == 0, s.st_mode & S_IFMT == S_IFDIR else { continue }
            if depth > 0, buildFolders.contains(n), rebuildable(n, dir) {
                let b = size(path, cancelled: cancelled)
                if b > 50 << 20 { found(.init(name: "\(dir.dropFirst(root.count + 1)) › \(n)", path: path, bytes: b, kind: "Project", hint: "")) }
            } else if !n.hasPrefix(".") { walk(path, depth + 1, root: root, cancelled, found) }
        }
    }
    /// "build", "dist", "vendor" and "target" can be real source folders, so they count only beside a matching manifest.
    static func rebuildable(_ n: String, _ dir: String) -> Bool {
        func has(_ f: String) -> Bool { FileManager.default.fileExists(atPath: dir + "/" + f) }
        switch n {
        case "target": return has("Cargo.toml") || has("pom.xml")
        case "vendor": return has("composer.json")
        case "dist", "build": return has("package.json") || has("build.gradle") || has("build.gradle.kts")
        default: return true
        }
    }
}

/// Something that could be removed to free space. Nothing happens until the person confirms.
public struct CleanupItem: Identifiable, Sendable, Equatable {
    public enum Action: Sendable, Equatable { case trash(String), command(String, [String]), container(String), image(String) }
    public let title: String, detail: String, bytes: UInt64?, action: Action
    public var id: String { title + detail }
    public init(title: String, detail: String, bytes: UInt64?, action: Action) {
        self.title = title; self.detail = detail; self.bytes = bytes; self.action = action
    }
}

public enum Cleanup {
    /// Build folders inside projects nobody has touched for `days`, old simulators and old device support files.
    public static func suggest(projects: String?, days: Int = 90, home: String = NSHomeDirectory(), cancelled: @escaping () -> Bool = { false }) -> [CleanupItem] {
        var out: [CleanupItem] = []
        let fm = FileManager.default
        if let projects {
            for name in (try? fm.contentsOfDirectory(atPath: projects)) ?? [] where !name.hasPrefix(".") {
                if cancelled() { return out }
                let root = projects + "/" + name
                guard let idle = idleDays(root), idle >= days else { continue }
                for f in ["node_modules", "vendor", ".next", ".nuxt", "target", ".build", ".venv", "venv", "Pods", ".turbo"] {
                    let path = root + "/" + f
                    guard fm.fileExists(atPath: path), Storage.rebuildable(f, root) else { continue }
                    let b = Storage.size(path, cancelled: cancelled)
                    if b > 20 << 20 { out.append(.init(title: "\(name) › \(f)", detail: "Project untouched for \(idle) days. It can be rebuilt from the lock file.", bytes: b, action: .trash(path))) }
                }
            }
        }
        let support = home + "/Library/Developer/Xcode/iOS DeviceSupport"
        let versions = ((try? fm.contentsOfDirectory(atPath: support)) ?? []).filter { !$0.hasPrefix(".") }.sorted { $0.compare($1, options: .numeric) == .orderedAscending }
        for v in versions.dropLast(2) where !cancelled() { // keep the two newest
            out.append(.init(title: "Device support \(v)", detail: "Debug symbols for an older iOS version. Xcode downloads them again if a device needs them.", bytes: Storage.size(support + "/" + v, cancelled: cancelled), action: .trash(support + "/" + v)))
        }
        if let n = unavailableSimulators(), n > 0 {
            out.append(.init(title: "\(n) unavailable simulator\(n == 1 ? "" : "s")", detail: "Simulators for runtimes that are no longer installed.", bytes: nil,
                             action: .command("/usr/bin/xcrun", ["simctl", "delete", "unavailable"])))
        }
        return out.sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) }
    }

    public static func docker(_ client: DockerClient) -> [CleanupItem] {
        var out: [CleanupItem] = []
        if let cs = try? client.containers(stats: false) {
            for c in cs where !c.running && ["exited", "created", "dead"].contains(c.state) {
                out.append(.init(title: "Container \(c.name)", detail: "\(c.image) · \(c.status)", bytes: nil, action: .container(c.id)))
            }
        }
        if let imgs = try? client.danglingImages() {
            for i in imgs { out.append(.init(title: "Untagged image \(i.id.replacingOccurrences(of: "sha256:", with: "").prefix(12))", detail: "No tag points at it any more.", bytes: i.bytes, action: .image(i.id))) }
        }
        return out
    }

    /// Days since anything at the top of a project, or its git index, changed.
    public static func idleDays(_ root: String) -> Int? {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: root) else { return nil }
        var latest = Date.distantPast
        for n in names + [".git/index", ".git/HEAD", ".git/FETCH_HEAD"] where !Storage.buildFolders.contains(n) {
            if let d = (try? fm.attributesOfItem(atPath: root + "/" + n))?[.modificationDate] as? Date, d > latest { latest = d }
        }
        guard latest > .distantPast else { return nil }
        return Int(Date().timeIntervalSince(latest) / 86400)
    }

    static func unavailableSimulators() -> Int? {
        guard FileManager.default.fileExists(atPath: "/Applications/Xcode.app") else { return nil }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun"); p.arguments = ["simctl", "list", "devices", "unavailable", "-j"]
        let o = Pipe(); p.standardOutput = o; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let devs = j["devices"] as? [String: [Any]] else { return nil }
        return devs.values.reduce(0) { $0 + $1.count }
    }
}
