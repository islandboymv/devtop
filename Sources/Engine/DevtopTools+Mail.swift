import Foundation

extension DevtopTools {
    static let mailFilters: [String: [String: any Sendable]] = [
        "to": ["type": "string", "description": "Only mail to an address containing this."],
        "from": ["type": "string", "description": "Only mail from an address or name containing this."],
        "subject": ["type": "string", "description": "Only mail whose subject contains this (any case)."],
    ]

    /// One caught message on disk: its file and when it arrived. The app names each file after the millisecond it
    /// caught it (1765700000000-ab12cd.eml); a file named otherwise counts from when it was written.
    struct MailFile { let path: String; let millis: Int64 }

    static func mailFiles(_ folder: String) -> [MailFile] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".eml") }.map { name in
            let path = folder + "/" + name
            if let ms = name.split(separator: "-").first.flatMap({ Int64($0) }), ms > 1_000_000_000_000 { return MailFile(path: path, millis: ms) }
            let date = (try? fm.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? .distantPast
            return MailFile(path: path, millis: Int64(date.timeIntervalSince1970 * 1000))
        }.sorted { $0.millis > $1.millis }
    }

    /// The to, from and subject filters, lowercased; nil for one not given.
    struct MailFilter {
        var to: String?, from: String?, subject: String?
        init(_ a: [String: Any]) {
            func f(_ k: String) -> String? { a.string(k).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.flatMap { $0.isEmpty ? nil : $0 } }
            to = f("to"); from = f("from"); subject = f("subject")
        }
        func matches(_ m: CaughtMail) -> Bool {
            if let to, !m.to.contains(where: { $0.lowercased().contains(to) }) { return false }
            if let from, !m.from.lowercased().contains(from) { return false }
            if let subject, !m.subject.lowercased().contains(subject) { return false }
            return true
        }
        /// " to ana with “Reset” in the subject"
        var words: String {
            (to.map { " to \($0)" } ?? "") + (from.map { " from \($0)" } ?? "") + (subject.map { " with “\($0)” in the subject" } ?? "")
        }
    }

    static func mailCursor(_ millis: Int64) -> String { "mail-\(millis)" }
    static func mailCursor(_ s: String) -> Int64? {
        let t = s.trimmingCharacters(in: .whitespaces)
        return Int64(t.hasPrefix("mail-") ? String(t.dropFirst(5)) : t)
    }

    static func readMail(_ a: [String: Any], _ env: Env) -> String {
        let filter = MailFilter(a), n = min(max(a.int("count") ?? 5, 1), 20)
        let files = mailFiles(env.mail)
        var out: [String] = []
        for f in files {
            guard out.count < n, let m = loadMail(f) else { continue }
            if filter.matches(m) { out.append(formatMail(m)) }
        }
        let cursor = "\n\ncursor: \(mailCursor(files.first?.millis ?? 0)) (pass it as since to wait_for_mail to hear about mail from this point on)"
        if out.isEmpty { return "No mail\(filter.words) yet. Projects send to Devtop with MAIL_HOST=127.0.0.1 and MAIL_PORT=8135 (connect_mail sets that up)." + cursor }
        return out.joined(separator: "\n\n────────\n\n") + cursor
    }

    static func checkMail(_ a: [String: Any], _ env: Env) throws -> String {
        let filter = MailFilter(a)
        var platforms = Set(MailSupport.Platform.allCases)
        if let names = a["platforms"] as? [String], !names.isEmpty {
            platforms = Set(try names.map { n in
                guard let p = MailSupport.Platform.allCases.first(where: { $0.rawValue.lowercased() == n.lowercased() }) else {
                    throw ToolFailure("“\(n)” isn't one of the platforms: \(MailSupport.Platform.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                return p
            })
        }
        guard let m = mailFiles(env.mail).lazy.compactMap({ loadMail($0) }).first(where: { filter.matches($0) }) else { return "No mail\(filter.words) yet to check." }
        var out = ["\(m.subject)\nTo: \(m.to.joined(separator: ", "))\nReceived: \(ISO8601DateFormatter().string(from: m.received))"]
        let warnings = MailChecks.check(m)
        if !warnings.isEmpty { out.append("To fix:\n" + warnings.map { "- " + $0 }.joined(separator: "\n")) }
        guard let html = m.html else { return (out + ["It's plain text only, so there's no HTML to check."]).joined(separator: "\n\n") }
        let r = MailSupport.check(html, platforms: platforms)
        out.append("HTML and CSS: \(String(format: "%.1f", r.supported))% supported, \(String(format: "%.1f", r.partly))% partly, \(String(format: "%.1f", r.unsupported))% not (\(r.findings.count) features used, \(r.tests) tests)")
        let shown = r.problems.prefix(25)
        if !shown.isEmpty {
            out.append("Most widely broken first:\n" + shown.map { f in
                "- \(f.title) (line \(f.lines.prefix(6).map(String.init).joined(separator: ", "))\(f.lines.count > 6 ? " and \(f.lines.count - 6) more" : ""))"
                    + (f.none > 0 ? "\n  not in \(f.missingIn)" : "") + (f.partial > 0 ? "\n  partly in \(f.partialIn)" : "") + "\n  \(f.url.absoluteString)"
            }.joined(separator: "\n"))
            if r.problems.count > shown.count { out.append("\(r.problems.count - shown.count) smaller ones not shown.") }
            out.append("Not everything here needs fixing: a feature an app ignores is fine when the email still reads well without it, such as rounded corners in Outlook.")
        }
        return out.joined(separator: "\n\n")
    }

    static func loadMail(_ f: MailFile) -> CaughtMail? {
        guard let raw = try? String(contentsOfFile: f.path, encoding: .utf8) else { return nil }
        return MailParser.parse(raw, id: (f.path as NSString).lastPathComponent, received: Date(timeIntervalSince1970: Double(f.millis) / 1000))
    }

    /// A message as read_mail and wait_for_mail show it: headers, links, a verification code when there is one, and the text.
    static func formatMail(_ m: CaughtMail) -> String {
        let body = m.text ?? m.html.map(stripTags) ?? ""
        let found = links(in: (m.html ?? "") + "\n" + (m.text ?? ""))
        var s = "From: \(m.from)\nTo: \(m.to.joined(separator: ", "))\nSubject: \(m.subject)\nReceived: \(ISO8601DateFormatter().string(from: m.received))"
        if let c = verificationCode(m.subject + "\n" + body) { s += "\nCode: \(c)" }
        if !found.isEmpty { s += "\nLinks:\n" + found.map { "  \($0)" }.joined(separator: "\n") }
        s += "\n\n" + String(body.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
        return s
    }

    /// A one-time code in a message: 4 to 8 digits (or a 6 to 8 character code of capitals and digits) on a line
    /// that speaks of a code, or on the line after it.
    static func verificationCode(_ text: String) -> String? {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard let word = try? NSRegularExpression(pattern: #"(?i)\b(code|otp|one[- ]time|passcode|verification|verify|pin)\b"#),
              let digits = try? NSRegularExpression(pattern: #"(?<![\w/.:#-])(\d{4,8}|(?=[A-Z0-9]*\d)(?=[A-Z0-9]*[A-Z])[A-Z0-9]{6,8})(?![\w/.:-])"#) else { return nil }
        func first(_ l: String) -> String? {
            digits.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)).flatMap { Range($0.range(at: 1), in: l) }.map { String(l[$0]) }
        }
        for (i, l) in lines.enumerated() where word.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) != nil {
            if let c = first(l) { return c }
            if i + 1 < lines.count, let c = first(lines[i + 1].trimmingCharacters(in: .whitespaces)) { return c }
        }
        return nil
    }

    /// Waits until a message matching the filters arrives after `since` (or the call's start), then shows it.
    static func waitForMail(_ a: [String: Any], _ env: Env, _ call: MCPCall, poll: TimeInterval = 0.25) throws -> String {
        let filter = MailFilter(a)
        let timeout = min(max(a.double("timeout_seconds") ?? 30, 0), 120)
        var note = ""
        // Mail already in the folder when the call started doesn't count, unless a cursor says it came after it.
        var after: Int64? = nil, seen = Set<String>()
        if let s = a.string("since") {
            if let n = mailCursor(s) { after = n } else { note = "That isn't a mail cursor (read_mail and wait_for_mail end with one), so this waited for mail from now on.\n" }
        }
        if after == nil { seen = Set(mailFiles(env.mail).map(\.path)) }
        var newest = after ?? mailFiles(env.mail).first?.millis ?? 0
        let end = Date().addingTimeInterval(timeout)
        let wake = DispatchSemaphore(value: 0)
        call.whenCancelled { wake.signal() }
        while true {
            if call.isCancelled { throw ToolFailure("Cancelled.") }
            let fresh = mailFiles(env.mail).filter { f in after.map { f.millis > $0 } ?? !seen.contains(f.path) }
            var matched: [CaughtMail] = []
            for f in fresh.reversed() {
                newest = max(newest, f.millis)
                seen.insert(f.path)
                if let m = loadMail(f), filter.matches(m) { matched.append(m) }
            }
            if after != nil { after = newest }
            if !matched.isEmpty {
                let shown = matched.suffix(5)
                let more = matched.count > shown.count ? "\(matched.count - shown.count) earlier matching messages not shown.\n\n" : ""
                return note + more + shown.reversed().map(formatMail).joined(separator: "\n\n────────\n\n")
                    + "\n\ncursor: \(mailCursor(newest)) (pass it as since to the next wait_for_mail)"
            }
            if Date() >= end { break }
            _ = wake.wait(timeout: .now() + min(poll, max(end.timeIntervalSinceNow, 0)))
        }
        let secs = timeout == timeout.rounded() ? "\(Int(timeout))" : String(format: "%.1f", timeout)
        return note + "No new mail\(filter.words) in \(secs) seconds." + "\n\ncursor: \(mailCursor(newest)) (pass it as since to the next wait_for_mail)"
    }
}
