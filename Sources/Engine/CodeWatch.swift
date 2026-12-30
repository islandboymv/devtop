import CoreServices
import Foundation

/// Tells when the code in a folder changes, for parts that load it once and keep it (Laravel's queue:work, Horizon,
/// a Node worker). What a running app writes itself (logs, caches, builds) and what package managers install doesn't
/// count, so a worker isn't restarted by its own output. Several changes close together are told once.
public final class CodeWatch: @unchecked Sendable {
    public let path: String
    public let watchIgnore: [String]
    private let changed: @Sendable ([String]) -> Void
    private let queue = DispatchQueue(label: "devtop.codewatch")
    private var stream: FSEventStreamRef?
    private var pending: DispatchWorkItem?
    private var seen: [String] = []
    /// How long to wait after a change for more of them (a branch switch, a formatter, a save that writes twice).
    private let settle: Double
    /// The folder as given and as the file system names it (FSEvents reports real paths, such as /private/var/…).
    private let bases: [String]

    public init(path: String, watchIgnore: [String] = [], settle: Double = 1.0, changed: @escaping @Sendable ([String]) -> Void) {
        self.path = path; self.watchIgnore = watchIgnore; self.changed = changed; self.settle = settle
        let real = realpath(path, nil).map { p in defer { free(p) }; return String(cString: p) } ?? path
        bases = Array(Set([path, real])).map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info, let list = unsafeBitCast(paths, to: NSArray.self) as? [String] else { return }
            // Files only: a folder is "changed" whenever something in it is, the noise included.
            let files = (0..<min(count, list.count)).filter { flags[$0] & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsFile | kFSEventStreamEventFlagItemIsSymlink) != 0 }.map { list[$0] }
            Unmanaged<CodeWatch>.fromOpaque(info).takeUnretainedValue().saw(files)
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let s = FSEventStreamCreate(nil, callback, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags) else { return }
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }

    deinit {
        // On the stream's own queue, so no callback is still running with this object when it goes.
        queue.sync {
            pending?.cancel()
            if let s = stream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) }
        }
    }

    private func saw(_ paths: [String]) {
        let code = paths.compactMap { p -> String? in
            guard let base = bases.first(where: { p.hasPrefix($0) }) else { return nil }
            let rel = String(p.dropFirst(base.count))
            return Self.counts(rel, watchIgnore: watchIgnore) ? rel : nil
        }
        guard !code.isEmpty else { return }
        seen.append(contentsOf: code)
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let files = Array(Set(self.seen)).sorted(); self.seen = []
            self.changed(files)
        }
        pending = item
        queue.asyncAfter(deadline: .now() + settle, execute: item)
    }

    /// Folders an app, its tools or its package managers write to, anywhere in the path.
    static let ignoredFolders: Set<String> = ["vendor", "node_modules", "storage", "logs", "log", "tmp", "temp", "cache", "coverage",
                                              "dist", "build", "target", "out", "__pycache__", "venv", "env", "bower_components"]
    /// Paths from the folder's top that a framework writes while it runs (Laravel's compiled config, Vite's build and
    /// its hot file).
    static let ignoredPrefixes = ["bootstrap/cache/", "public/build/", "public/hot", "public/storage", "database/database.sqlite"]

    /// Whether a change at this path (relative to the watched folder) is a change to the code.
    public static func counts(_ rel: String, watchIgnore: [String] = []) -> Bool {
        guard !rel.isEmpty else { return false }
        // FSEvents can report a symlink itself. Match that name and its children, never a sibling like reports-src.
        for folder in watchIgnore {
            let prefix = folder.hasSuffix("/") ? folder : folder + "/"
            if rel.hasPrefix(prefix) || rel == prefix.dropLast() { return false }
        }
        if ignoredPrefixes.contains(where: { rel.hasPrefix($0) }) { return false }
        let parts = rel.split(separator: "/").map(String.init)
        guard let file = parts.last else { return false }
        // Hidden folders (.git, .idea, .next, .venv…) aren't code; hidden files aren't either, except .env files.
        if parts.dropLast().contains(where: { $0.hasPrefix(".") || ignoredFolders.contains($0.lowercased()) }) { return false }
        if file.hasPrefix(".") { return file == ".env" || file.hasPrefix(".env.") }
        // Editors' swap and backup files, and what runs leave behind.
        let lower = file.lowercased()
        if lower.hasSuffix("~") || lower.hasSuffix(".swp") || lower.hasSuffix(".tmp") || lower.hasSuffix(".log") || lower.hasPrefix("#")
            || lower.hasSuffix(".sqlite") || lower.hasSuffix(".sqlite-journal") || lower.hasSuffix(".pid") { return false }
        // A file being saved in one go goes through a temporary copy beside it (Job.php.sb-6471a4b5-exJjQw).
        if lower.range(of: #"\.sb-[0-9a-f]+-\w+$"#, options: .regularExpression) != nil { return false }
        return true
    }
}
