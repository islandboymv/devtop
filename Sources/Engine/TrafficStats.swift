import Foundation

/// Response times per page, from the requests Devtop's proxy saw.
public enum TrafficStats {
    /// One page of one domain: "/" on shop.test and "/" on admin.shop.test are different pages, often different apps.
    public struct Page: Sendable, Equatable, Identifiable {
        public let domain: String, method: String, path: String
        public let count: Int, p50: Int, p95: Int, errors: Int
        /// Median before and after the last commit, when it got clearly slower.
        public var slower: (before: Int, after: Int)?
        public var id: String { domain + " " + method + " " + path }
        public static func == (a: Page, b: Page) -> Bool { a.id == b.id && a.count == b.count && a.p50 == b.p50 && a.p95 == b.p95 && a.errors == b.errors }
    }

    /// "/orders/1042/items?x=1" → "/orders/:id/items": numbers, UUIDs and long hex or random-looking segments become :id.
    public static func pattern(_ path: String) -> String {
        let p = path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path
        let parts = p.split(separator: "/", omittingEmptySubsequences: false).map { seg -> String in
            let s = String(seg)
            if s.isEmpty { return s }
            if s.allSatisfy(\.isNumber) { return ":id" }
            if s.range(of: #"^[0-9a-fA-F-]{16,}$"#, options: .regularExpression) != nil { return ":id" }
            if s.count >= 20, s.contains(where: \.isNumber), s.contains(where: \.isLetter), !s.contains(".") { return ":id" }
            return s
        }
        return parts.joined(separator: "/").isEmpty ? "/" : parts.joined(separator: "/")
    }
    /// Asset and dev-server noise that would crowd out real pages.
    public static func isNoise(_ path: String) -> Bool {
        let p = path.lowercased()
        if p.hasPrefix("/_next/") || p.hasPrefix("/@vite") || p.hasPrefix("/@fs/") || p.hasPrefix("/node_modules/") || p.hasPrefix("/__") || p.contains("hot-update") { return true }
        let ext = (p.split(separator: "?").first.map(String.init) ?? p).split(separator: ".").last.map(String.init) ?? ""
        return ["js", "mjs", "css", "map", "png", "jpg", "jpeg", "gif", "svg", "ico", "webp", "woff", "woff2", "ttf", "avif"].contains(ext) && p.contains(".")
    }

    /// The domain a request came in on, without a port and in lower case, so one site is never counted as two.
    public static func domain(_ e: AccessEntry) -> String {
        (e.domain.split(separator: ":").first.map(String.init) ?? e.domain).lowercased()
    }
    /// The domains that had requests, by name.
    public static func domains(_ entries: [AccessEntry]) -> [String] { Set(entries.map(domain)).sorted() }

    public static func pages(_ entries: [AccessEntry], since: Date? = nil) -> [Page] {
        var groups: [String: [AccessEntry]] = [:]
        for e in entries where e.error == nil && !isNoise(e.path) && (since.map { e.time >= $0 } ?? true) {
            groups[domain(e) + " " + e.method + " " + pattern(e.path), default: []].append(e)
        }
        return groups.map { key, list in
            let ms = list.map(\.millis).sorted()
            let sp = key.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
            return Page(domain: String(sp[0]), method: String(sp[1]), path: String(sp[2]), count: list.count, p50: pct(ms, 0.5), p95: pct(ms, 0.95), errors: list.filter { $0.status >= 500 }.count)
        }
        .sorted { ($0.p95, $0.count, $1.id) > ($1.p95, $1.count, $0.id) }
    }

    /// Pages clearly slower after `change` (such as the last commit) than before it: at least five requests each side,
    /// a median 50% higher and over 100 ms.
    public static func slowdowns(_ entries: [AccessEntry], after change: Date) -> [Page] {
        let before = Dictionary(pages(entries.filter { $0.time < change }).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return pages(entries.filter { $0.time >= change }).compactMap { p in
            guard let b = before[p.id], b.count >= 5, p.count >= 5, p.p50 > 100, Double(p.p50) >= Double(b.p50) * 1.5 else { return nil }
            var x = p; x.slower = (b.p50, p.p50); return x
        }
    }

    static func pct(_ sorted: [Int], _ q: Double) -> Int {
        guard !sorted.isEmpty else { return 0 }
        return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * q).rounded()))]
    }
}
