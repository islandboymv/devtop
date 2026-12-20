import Foundation
import Security

/// A secret that Devtop's own widgets, command-line tool and MCP server add to the devtop:// links that act
/// (devtop://start, stop, visit), so Devtop can tell them from a link on a web page. Any page can open a devtop:// link;
/// only programs on this Mac can read the key, so a link without it is asked about before anything happens.
public enum LinkKey {
    /// The verbs that do something rather than show a screen.
    public static let acting: Set<String> = ["start", "stop", "visit"]
    public static let item = "key"

    /// Readable by this user only. Beside Devtop's other files, so tests that move those move it too.
    public static var path: String { Paths.support + "/link-key" }

    /// The key, made the first time it is asked for. nil only if Devtop's folder can't be written.
    public static func current() -> String? {
        if let k = read() { return k }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        let key = bytes.map { String(format: "%02x", $0) }.joined()
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        // Made with owner-only permissions from the start, and never replaced once there: two processes asking at
        // once both end up with the first one's key.
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        if fd >= 0 {
            _ = key.withCString { write(fd, $0, strlen($0)) }
            close(fd)
        }
        return read()
    }

    private static func read() -> String? {
        guard let s = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let k = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return k.count == 64 && k.allSatisfy(\.isHexDigit) ? k : nil
    }

    /// The link with the key added, for the verbs that need it.
    public static func signed(_ c: URLComponents) -> URL? {
        var c = c
        if let host = c.host, acting.contains(host), let k = current() {
            c.queryItems = (c.queryItems ?? []).filter { $0.name != item } + [URLQueryItem(name: item, value: k)]
        }
        return c.url
    }

    /// Whether the link carries this Mac's key. Compared in constant time.
    public static func valid(_ url: URL) -> Bool {
        guard let given = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == item })?.value,
              let key = read() else { return false }
        let a = Array(given.utf8), b = Array(key.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    /// Whether a link needs the key, or a yes from the person, before Devtop acts on it.
    public static func needsConsent(_ url: URL) -> Bool {
        url.scheme == "devtop" && acting.contains(url.host ?? "") && !valid(url)
    }
}
