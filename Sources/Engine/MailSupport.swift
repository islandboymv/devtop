import Foundation

/// Which of an email's HTML and CSS each mail app can show, from caniemail.com's tests (built in, so nothing is sent
/// or fetched). Finds the features an email uses, where, and which apps leave them out.
public enum MailSupport {
    /// Where mail is read, for leaving out the ones that don't matter.
    public enum Platform: String, CaseIterable, Sendable, Codable {
        case windows = "Windows", macOS = "macOS", iOS = "iOS", android = "Android", webmail = "Webmail"
        init?(_ key: String) {
            switch key {
            case "windows", "windows-mail": self = .windows
            case "macos": self = .macOS
            case "ios": self = .iOS
            case "android": self = .android
            case "desktop-webmail", "mobile-webmail", "webmail", "outlook-com": self = .webmail
            default: return nil
            }
        }
    }
    struct Client: Sendable {
        let family: String, key: String, name: String, platform: Platform
        /// The apps most people read mail in weigh more when problems are put in order.
        var weight: Double { ["gmail", "outlook", "apple-mail", "yahoo", "samsung-email"].contains(family) ? 3 : 1 }
        var place: String {
            switch key {
            case "windows-mail": "Windows Mail"
            case "outlook-com": "Outlook.com"
            case "desktop-webmail": "web"
            case "mobile-webmail": "mobile web"
            default: platform.rawValue
            }
        }
    }
    struct Feature: Sendable { let slug: String, title: String, support: [Character] }

    static let clients: [Client] = clientTable.split(separator: "\n").compactMap {
        let f = $0.split(separator: "|").map(String.init)
        guard f.count == 3, let p = Platform(f[1]) else { return nil }
        return Client(family: f[0], key: f[1], name: f[2], platform: p)
    }
    static let features: [String: Feature] = Dictionary(uniqueKeysWithValues: featureTable.split(separator: "\n").compactMap {
        let f = $0.split(separator: "|").map(String.init)
        return f.count == 3 ? (f[0], Feature(slug: f[0], title: f[1], support: Array(f[2]))) : nil
    })

    /// One feature the email uses.
    public struct Finding: Sendable, Identifiable, Equatable {
        public let id: String, title: String
        /// Lines of the email's HTML that use it, first to last.
        public let lines: [Int]
        /// How many apps show it, show part of it, and don't.
        public let full: Int, partial: Int, none: Int
        /// The apps, by name: "Gmail, Outlook (Windows, macOS)".
        public let partialIn: String, missingIn: String
        let rank: Double
        public var url: URL { URL(string: "https://www.caniemail.com/features/\(id)/")! }
        public var fine: Bool { partial == 0 && none == 0 }
    }
    public struct Report: Sendable, Equatable {
        /// Every feature found, the most widely broken first.
        public let findings: [Finding]
        public var problems: [Finding] { findings.filter { !$0.fine } }
        private func sum(_ k: KeyPath<Finding, Int>) -> Int { findings.reduce(0) { $0 + $1[keyPath: k] } }
        /// Feature and app pairs looked at.
        public var tests: Int { sum(\.full) + sum(\.partial) + sum(\.none) }
        private func share(_ n: Int) -> Double { tests == 0 ? 0 : Double(n) / Double(tests) * 100 }
        public var supported: Double { share(sum(\.full)) }
        public var partly: Double { share(sum(\.partial)) }
        public var unsupported: Double { share(sum(\.none)) }
    }

    public static func check(_ html: String, platforms: Set<Platform> = Set(Platform.allCases)) -> Report {
        report(MailScan(html).found, platforms)
    }
    /// The scan apart from the report, so choosing platforms doesn't read the email again.
    public static func scan(_ html: String) -> [String: [Int]] { MailScan(html).found }
    public static func report(_ found: [String: [Int]], _ platforms: Set<Platform>) -> Report {
        let list = found.compactMap { slug, lines -> Finding? in
            guard let f = features[slug] else { return nil }
            var full = 0, partly: [Client] = [], none: [Client] = [], rank = 0.0
            for (c, s) in zip(clients, f.support) where platforms.contains(c.platform) {
                switch s {
                case "y": full += 1
                case "a": partly.append(c); rank += c.weight * 0.35
                case "n": none.append(c); rank += c.weight
                default: break // not tested there
                }
            }
            guard full + partly.count + none.count > 0 else { return nil }
            return Finding(id: slug, title: f.title, lines: lines, full: full, partial: partly.count, none: none.count,
                           partialIn: names(partly, platforms), missingIn: names(none, platforms), rank: rank)
        }
        return Report(findings: list.sorted { ($1.rank, $0.id) < ($0.rank, $1.id) })
    }
    /// "Gmail" when every chosen Gmail is meant, else "Gmail (iOS, web)". The most used apps come first.
    static func names(_ list: [Client], _ platforms: Set<Platform>) -> String {
        var order: [String] = []
        for c in list.sorted(by: { $0.weight > $1.weight }) where !order.contains(c.family) { order.append(c.family) }
        return order.map { fam in
            let mine = list.filter { $0.family == fam }
            let all = clients.filter { $0.family == fam && platforms.contains($0.platform) }
            return mine[0].name + (mine.count == all.count ? "" : " (" + mine.map(\.place).joined(separator: ", ") + ")")
        }.joined(separator: ", ")
    }
}

/// Reads an email's HTML for the features it uses: tags, attributes, style attributes, <style> blocks and image types.
struct MailScan {
    private(set) var found: [String: [Int]] = [:]
    private var starts: [Int] = [0] // where each line begins
    private static let quote = UInt16(34), apostrophe = UInt16(39)

    init(_ html: String) {
        var text = Array(html.utf16)
        for (i, c) in text.enumerated() where c == 10 { starts.append(i + 1) }
        Self.blank(&text, from: "<!--", to: "-->") // also Outlook's conditional blocks, which only Outlook reads
        scanTags(&text)
    }

    private mutating func use(_ slug: String, _ at: Int) {
        guard MailSupport.features[slug] != nil else { return }
        var lo = 0, hi = starts.count
        while hi - lo > 1 { let m = (lo + hi) / 2; if starts[m] <= at { lo = m } else { hi = m } }
        if found[slug]?.last != lo + 1 { found[slug, default: []].append(lo + 1) }
        if let l = found[slug], l.count > 1, l[l.count - 2] > l[l.count - 1] { found[slug] = Array(Set(l)).sorted() }
    }

    /// Replaces each stretch with spaces, so offsets (and line numbers) stay as they were.
    private static func blank(_ t: inout [UInt16], from a: String, to b: String) {
        let a = Array(a.utf16), b = Array(b.utf16)
        var i = 0
        while i + a.count <= t.count {
            guard t[i] == a[0], Array(t[i..<i + a.count]) == a else { i += 1; continue }
            var j = i + a.count
            while j < t.count, !(t[j] == b[0] && j + b.count <= t.count && Array(t[j..<j + b.count]) == b) { j += 1 }
            let end = min(t.count, j + b.count)
            for k in i..<end where t[k] != 10 { t[k] = 32 }
            i = end
        }
    }
    private static func string(_ t: ArraySlice<UInt16>) -> String { String(decoding: t, as: UTF16.self) }
    private static func space(_ c: UInt16) -> Bool { c == 32 || (c >= 9 && c <= 13) }
    private static func letter(_ c: UInt16) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) }

    // MARK: HTML

    private static let sameName: Set<String> = ["abbr", "acronym", "address", "audio", "base", "bdi", "blockquote", "code", "del", "dfn", "dialog", "div",
        "form", "hr", "img", "link", "marquee", "meter", "object", "p", "picture", "pre", "progress", "rp", "rt", "ruby", "select", "small", "span",
        "strike", "strong", "style", "svg", "table", "textarea", "video", "wbr"]
    private static let tagSlugs: [String: String] = {
        var m = Dictionary(uniqueKeysWithValues: sameName.map { ($0, "html-" + $0) })
        for t in ["h1", "h2", "h3", "h4", "h5", "h6"] { m[t] = "html-h1-h6" }
        for t in ["ul", "ol", "dl"] { m[t] = "html-lists" }
        for t in ["article", "aside", "details", "figcaption", "figure", "footer", "header", "main", "mark", "nav", "section", "summary", "time"] { m[t] = "html-semantics" }
        for t in ["map", "area"] { m[t] = "html-image-maps" }
        return m
    }()
    private static let attributeSlugs: [String: String] = {
        var m: [String: String] = [:]
        for a in ["align", "aria-describedby", "aria-hidden", "aria-label", "aria-labelledby", "aria-live", "background", "cellpadding", "cellspacing", "dir",
                  "height", "hidden", "lang", "popover", "required", "role", "srcset", "target", "valign", "width"] { m[a] = "html-" + a }
        m["loading"] = "html-loading-attribute"; m["command"] = "html-command-attribute"; m["commandfor"] = "html-command-attribute"
        m["inert"] = "css-inert-attribute"; m["sizes"] = "html-srcset"
        return m
    }()

    private mutating func scanTags(_ t: inout [UInt16]) {
        var i = 0
        while i < t.count {
            guard t[i] == 60, i + 1 < t.count, Self.letter(t[i + 1]) else { i += 1; continue }
            let tagAt = i
            i += 1
            let nameAt = i
            while i < t.count, !Self.space(t[i]), t[i] != 62, t[i] != 47 { i += 1 }
            let tag = Self.string(t[nameAt..<i]).lowercased()
            var attributes: [String: (value: String, at: Int)] = [:]
            while i < t.count, t[i] != 62 {
                if Self.space(t[i]) || t[i] == 47 { i += 1; continue }
                let a = i
                while i < t.count, !Self.space(t[i]), t[i] != 61, t[i] != 62, t[i] != 47 || i == a { i += 1 }
                let name = Self.string(t[a..<i]).lowercased()
                while i < t.count, Self.space(t[i]) { i += 1 }
                var from = i, to = i
                if i < t.count, t[i] == 61 {
                    i += 1
                    while i < t.count, Self.space(t[i]) { i += 1 }
                    if i < t.count, t[i] == Self.quote || t[i] == Self.apostrophe {
                        let q = t[i]; i += 1; from = i
                        while i < t.count, t[i] != q { i += 1 }
                        to = i; i = min(t.count, i + 1)
                    } else {
                        from = i
                        while i < t.count, !Self.space(t[i]), t[i] != 62 { i += 1 }
                        to = i
                    }
                } else if i == a { i += 1 }
                if attributes[name] == nil { attributes[name] = (Self.string(t[from..<to]), from) }
                if name == "style" { scanCSS(Self.entities(Array(t[from..<to])), at: from, inStyle: true) }
            }
            i = min(t.count, i + 1)
            element(tag, attributes, tagAt)
            // What's inside <style> is CSS, and inside <script> nothing to check.
            if tag == "style" || tag == "script" {
                let close = Array("</\(tag)".utf16)
                var j = i
                while j < t.count, !(t[j] == 60 && j + close.count <= t.count && Self.string(t[j..<j + close.count]).lowercased() == "</\(tag)") { j += 1 }
                if tag == "style" { scanCSS(Array(t[i..<j]), at: i, inStyle: false) }
                i = j
            }
        }
    }
    private mutating func element(_ tag: String, _ a: [String: (value: String, at: Int)], _ at: Int) {
        if let s = Self.tagSlugs[tag] { use(s, at) }
        for name in a.keys.sorted() { if let s = Self.attributeSlugs[name] { use(s, at) } }
        let type = a["type"]?.value.lowercased() ?? ""
        switch tag {
        case "input": use("html-input-" + (["checkbox", "hidden", "radio", "reset", "submit"].contains(type) ? type : "text"), at)
        case "button": use(type == "reset" ? "html-button-reset" : "html-button-submit", at)
        case "meta": if a["name"]?.value.lowercased() == "color-scheme" { use("html-meta-color-scheme", at) }
        case "a", "area":
            let href = a["href"]?.value.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
            if href.hasPrefix("mailto:") { use("html-mailto-links", at) } else if href.hasPrefix("#"), href.count > 1 { use("html-anchor-links", at) }
        default: break
        }
        if tag == "img" || tag == "source", let src = a["src"] ?? a["srcset"] { image(src.value, at) }
        if let b = a["background"] { image(b.value, at) }
    }
    /// The image's format, from its data: type or its file extension. An address with neither says nothing.
    private mutating func image(_ address: String, _ at: Int) {
        let s = address.trimmingCharacters(in: .whitespaces)
        var kind = ""
        if s.lowercased().hasPrefix("data:image/") {
            use("image-base64", at)
            kind = String(s.dropFirst(11).prefix { $0 != ";" && $0 != "," })
        } else if !s.lowercased().hasPrefix("cid:") {
            let path = s.prefix { $0 != "?" && $0 != "#" && $0 != " " }
            let file = path.split(separator: "/").last ?? ""
            if file.contains("."), path.contains("/") || !path.contains("://") { kind = String(file.split(separator: ".").last ?? "") }
        }
        let names = ["jpg": "jpg", "jpeg": "jpg", "svg+xml": "svg", "x-icon": "ico", "heic": "heif", "tif": "tiff"]
        let k = kind.lowercased()
        use("image-" + (names[k] ?? k), at)
    }
    /// `&quot;` in a style attribute holds a semicolon that isn't the end of a declaration. Lengths stay the same.
    private static func entities(_ t: [UInt16]) -> [UInt16] {
        guard t.contains(38) else { return t }
        var out = t, i = 0
        while i < t.count {
            guard t[i] == 38, let end = t[i..<min(t.count, i + 10)].firstIndex(of: 59) else { i += 1; continue }
            let name = string(t[(i + 1)..<end]).lowercased()
            for k in i...end { out[k] = 32 }
            out[i] = ["quot", "#34", "#x22"].contains(name) ? quote : ["apos", "#39", "#x27"].contains(name) ? apostrophe : 95
            i = end + 1
        }
        return out
    }

    // MARK: CSS

    private mutating func scanCSS(_ css: [UInt16], at base: Int, inStyle: Bool) {
        var t = css
        Self.blank(&t, from: "/*", to: "*/")
        var i = 0
        block(t, &i, base, inStyle: inStyle)
    }
    /// One block: declarations when it belongs to a rule, rules otherwise. Ends after its closing brace.
    private mutating func block(_ t: [UInt16], _ i: inout Int, _ base: Int, inStyle: Bool, recording: Bool = true) {
        var from = i, depth = 0
        func text(_ end: Int) -> (String, Int) {
            var a = from
            while a < end, Self.space(t[a]) { a += 1 }
            return (Self.string(t[a..<end]).trimmingCharacters(in: .whitespacesAndNewlines), base + a)
        }
        while i < t.count {
            let c = t[i]
            if c == Self.quote || c == Self.apostrophe {
                i += 1
                while i < t.count, t[i] != c { i += t[i] == 92 ? 2 : 1 }
                i += 1; continue
            }
            if c == 40 { depth += 1 } else if c == 41 { depth = max(0, depth - 1) }
            if c == 123 {
                let (prelude, at) = text(i)
                i += 1; depth = 0
                if prelude.hasPrefix("@") {
                    let name = String(prelude.dropFirst().prefix { $0.isLetter || $0 == "-" }).lowercased()
                    if recording { atRule(name, prelude.lowercased(), at) }
                    // Conditions and layers hold rules; @font-face and @page hold descriptors, which aren't properties.
                    let rules = ["media", "supports", "layer", "container", "scope", "keyframes", "-webkit-keyframes"].contains(name)
                    block(t, &i, base, inStyle: !rules || inStyle, recording: rules && recording)
                } else {
                    if recording {
                        if inStyle { use("css-nesting", at) }
                        selector(prelude, at)
                    }
                    block(t, &i, base, inStyle: true, recording: recording)
                }
                from = i; continue
            }
            if c == 125 || (c == 59 && depth == 0) {
                let (s, at) = text(min(i, t.count))
                if recording, !s.isEmpty { inStyle && !s.hasPrefix("@") ? declaration(s, at) : s.lowercased().hasPrefix("@import") ? use("css-at-import", at) : () }
                i += 1; from = i
                if c == 125 { return }
                continue
            }
            i += 1
        }
        i = min(i, t.count)
        let (s, at) = text(min(i, t.count))
        if recording, inStyle, !s.isEmpty { declaration(s, at) }
    }
    private mutating func atRule(_ name: String, _ prelude: String, _ at: Int) {
        switch name {
        case "font-face", "supports", "media": use("css-at-" + name, at)
        case "keyframes", "-webkit-keyframes": use("css-at-keyframes", at)
        default: break
        }
        guard name == "media" else { return }
        for (word, slug) in [("device-pixel-ratio", "device-pixel-ratio"), ("hover", "hover"), ("orientation", "orientation"),
                             ("prefers-color-scheme", "prefers-color-scheme"), ("prefers-reduced-motion", "prefers-reduced-motion")] where prelude.contains(word) {
            use("css-at-media-" + slug, at)
        }
    }
    private mutating func selector(_ text: String, _ at: Int) {
        // A keyframe's "from", "to" and "50%" aren't selectors.
        if text.range(of: #"^(from|to|[\d.]+%)(\s*,\s*(from|to|[\d.]+%))*$"#, options: [.regularExpression, .caseInsensitive]) != nil { return }
        var s = text
        func has(_ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
        if has(#"\[[^\]]*\]"#) { use("css-selector-attribute", at); s = s.replacingOccurrences(of: #"\[[^\]]*\]"#, with: "[]", options: .regularExpression) }
        for m in Self.matches(#"::?([a-zA-Z-]+)"#, s) {
            let n = m.lowercased().replacingOccurrences(of: "-webkit-input-", with: "")
            use("css-pseudo-class-" + n, at); use("css-pseudo-element-" + n, at)
        }
        s = s.replacingOccurrences(of: #"::?[a-zA-Z-]+(\([^)]*\))?"#, with: "", options: .regularExpression)
        if s.contains(",") { use("css-selector-grouping", at) }
        for part in s.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !part.isEmpty {
            func p(_ x: String) -> Bool { part.range(of: x, options: .regularExpression) != nil }
            if part.contains(">") { use("css-selector-child", at) }
            if part.contains("+") { use("css-selector-adjacent-sibling", at) }
            if part.contains("~") { use("css-selector-general-sibling", at) }
            if p(#"[^\s>+~]\s+[^\s>+~]"#) { use("css-selector-descendant", at) }
            if p(#"#[\w-]"#) { use("css-selector-id", at) }
            if p(#"\.[\w-]"#) { use("css-selector-class", at) }
            if part.contains("*") { use("css-selector-universal", at) }
            if p(#"(^|[\s>+~])[a-zA-Z]"#) { use("css-selector-type", at) }
            if p(#"[\w-]*([.#][\w-]+){2,}"#) { use("css-selector-chaining", at) }
        }
    }

    private static let properties: [String: String] = {
        var m: [String: String] = ["block-size": "css-block-inline-size", "-webkit-text-size-adjust": ""]
        for p in ["left", "right", "top", "bottom"] { m[p] = "css-left-right-top-bottom" }
        for p in ["columns", "column-width", "column-rule", "column-rule-color", "column-rule-style", "column-rule-width", "column-span", "column-fill"] { m[p] = "css-column-layout-properties" }
        for b in ["margin", "padding"] {
            for s in ["inline", "block"] { m["\(b)-\(s)"] = "css-\(b)-inline-block"; for e in ["start", "end"] { m["\(b)-\(s)-\(e)"] = "css-\(b)-\(s)-start-end" } }
        }
        for s in ["inline", "block"] {
            m["border-\(s)"] = "css-border-inline-block"
            for x in ["color", "style", "width"] {
                m["border-\(s)-\(x)"] = "css-border-inline-block-longhand"
                for e in ["start", "end"] { m["border-\(s)-\(e)-\(x)"] = "css-border-inline-block-individual" }
            }
            for e in ["start", "end"] { m["border-\(s)-\(e)"] = "css-border-inline-block-individual" }
            for e in ["start", "end"] { m["border-\(s)-\(e)-radius"] = "css-border-radius-logical"; m["border-\(s == "inline" ? "start" : "end")-\(e)-radius"] = "css-border-radius-logical" }
        }
        for p in ["top-left", "top-right", "bottom-left", "bottom-right"] { m["border-\(p)-radius"] = "css-border-radius" }
        for p in ["grid-template-columns", "grid-template-rows", "grid-template-areas"] { m[p] = "css-grid-template" }
        for p in ["scroll-snap-type", "scroll-snap-align", "scroll-snap-stop"] { m[p] = "css-scroll-snap" }
        return m
    }()
    /// The slug for a property: its own, a group's, or a shorthand's for its longhands ("padding-top" is padding).
    static func slug(property p: String) -> String? {
        if p.hasPrefix("--") { return "css-variables" }
        if let s = properties[p] { return s.isEmpty ? nil : s }
        if p.hasPrefix("-") || p.hasPrefix("mso-") { return nil } // meant for one app only
        if MailSupport.features["css-" + p] != nil { return "css-" + p }
        for b in ["border-image", "border", "margin", "padding", "animation", "transition", "outline", "overflow", "text-emphasis"] where p.hasPrefix(b + "-") { return "css-" + b }
        return nil
    }
    private mutating func declaration(_ s: String, _ at: Int) {
        guard let colon = s.firstIndex(of: ":") else { return }
        let property = s[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let raw = s[s.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard property.range(of: #"^[a-z-][a-z0-9-]*$"#, options: .regularExpression) != nil else { return }
        guard !property.hasPrefix("mso-") else { return }
        if let slug = Self.slug(property: property) { use(slug, at) }
        let lower = raw.lowercased()
        for u in Self.matches(#"url\(\s*["']?([^"')]+)"#, raw) { image(u, at) }
        // Words inside quotes and addresses aren't CSS.
        let v = lower.replacingOccurrences(of: #""[^"]*"|'[^']*'|url\([^)]*\)"#, with: " ", options: .regularExpression)
        if v.contains("!important") { use("css-important", at) }
        if property == "display" {
            let d = v.replacingOccurrences(of: "!important", with: "").trimmingCharacters(in: .whitespaces)
            if ["flex", "inline-flex"].contains(d) { use("css-display-flex", at) }
            if ["grid", "inline-grid"].contains(d) { use("css-display-grid", at) }
            if d == "none" { use("css-display-none", at) }
        }
        for f in Self.matches(#"([a-z-]+)\("#, v) {
            switch f {
            case "clamp", "light-dark", "max", "min": use("css-function-" + f, at)
            case "calc": use("css-unit-calc", at)
            case "var": use("css-variables", at)
            case "linear-gradient", "radial-gradient", "conic-gradient": use("css-" + f, at)
            case "repeating-linear-gradient", "repeating-radial-gradient", "repeating-conic-gradient": use("css-" + f.dropFirst(10), at)
            case "rgb", "rgba": use("css-" + f, at)
            case "lch", "oklch", "lab", "oklab": use("css-modern-color", at)
            case "fit-content": use("css-intrinsic-size", at)
            default: break
            }
        }
        for u in Self.matches(#"(?<![\w#.-])[+-]?(?:\d+\.?\d*|\.\d+)(px|em|rem|ex|ch|cm|mm|in|pc|pt|vh|vw|vmin|vmax|%)(?!\w)"#, v) { use("css-unit-" + (u == "%" ? "percent" : u), at) }
        for w in Self.matches(#"(?<![\w-])([a-z][a-z-]*)(?![\w(-])"#, v) {
            switch w {
            case "initial": use("css-unit-initial", at)
            case "min-content", "max-content", "fit-content": use("css-intrinsic-size", at)
            case "system-ui", "ui-serif", "ui-sans-serif", "ui-rounded", "ui-monospace": use("css-sytem-ui", at) // their spelling
            default: break
            }
        }
    }

    private static let cache = Cache()
    private final class Cache: @unchecked Sendable {
        private let lock = NSLock(); private var made: [String: NSRegularExpression] = [:]
        func get(_ p: String) -> NSRegularExpression? {
            lock.lock(); defer { lock.unlock() }
            if let r = made[p] { return r }
            let r = try? NSRegularExpression(pattern: p); made[p] = r; return r
        }
    }
    /// Each match's first group.
    private static func matches(_ p: String, _ s: String) -> [String] {
        guard let re = cache.get(p) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range(at: 1), in: s).map { String(s[$0]) } }
    }
}
