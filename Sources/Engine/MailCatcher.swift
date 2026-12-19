import Foundation
import Network

/// One caught email, parsed for showing: who, what, and its text and HTML.
public struct CaughtMail: Sendable, Identifiable, Equatable {
    public let id: String
    public let received: Date
    public var from: String, to: [String], subject: String
    public var text: String?, html: String?
    public var attachments: [String]
    public var headers: [(String, String)]
    public let raw: String
    /// Images sent inside the message (`<img src="cid:…">`), by Content-ID, as data: URLs ready to show.
    public var inline: [String: String] = [:]
    public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}

/// Reads a raw message (RFC 5322 with MIME parts).
public enum MailParser {
    public static func parse(_ raw: String, id: String = UUID().uuidString, received: Date = Date(), envelopeTo: [String] = []) -> CaughtMail {
        let (headers, body) = split(raw)
        func h(_ n: String) -> String? { headers.first { $0.0.lowercased() == n }?.1 }
        var mail = CaughtMail(id: id, received: received, from: decodeWords(h("from") ?? ""),
                              to: (h("to").map { decodeWords($0).components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) } } ?? envelopeTo).filter { !$0.isEmpty },
                              subject: decodeWords(h("subject") ?? "(no subject)"), text: nil, html: nil, attachments: [], headers: headers, raw: raw)
        walk(headers: headers, body: body, into: &mail)
        return mail
    }

    /// Headers (unfolded) and the body after the first blank line.
    static func split(_ raw: String) -> ([(String, String)], String) {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let parts = text.components(separatedBy: "\n\n")
        let head = parts.first ?? "", body = parts.dropFirst().joined(separator: "\n\n")
        var headers: [(String, String)] = []
        for line in head.components(separatedBy: "\n") {
            if let f = line.first, f == " " || f == "\t", !headers.isEmpty {
                headers[headers.count - 1].1 += " " + line.trimmingCharacters(in: .whitespaces)
            } else if let c = line.firstIndex(of: ":") {
                headers.append((String(line[..<c]), line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)))
            }
        }
        return (headers, body)
    }

    static func param(_ value: String, _ name: String) -> String? {
        for p in value.components(separatedBy: ";").dropFirst() {
            let kv = p.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if kv.count == 2, kv[0].lowercased() == name { return kv[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
        }
        return nil
    }

    static func walk(headers: [(String, String)], body: String, into mail: inout CaughtMail) {
        func h(_ n: String) -> String? { headers.first { $0.0.lowercased() == n }?.1 }
        let type = h("content-type") ?? "text/plain"
        let kind = type.components(separatedBy: ";").first!.trimmingCharacters(in: .whitespaces).lowercased()
        let disposition = h("content-disposition") ?? ""
        if kind.hasPrefix("multipart/"), let boundary = param(type, "boundary") {
            for part in body.components(separatedBy: "--" + boundary).dropFirst() {
                if part.hasPrefix("--") { break }
                let p = part.hasPrefix("\n") ? String(part.dropFirst()) : part
                let (ph, pb) = split(p)
                walk(headers: ph, body: pb, into: &mail)
            }
            return
        }
        let name = param(disposition, "filename") ?? param(type, "name")
        // An image the HTML shows by Content-ID: kept as a data: URL so the viewer can show it in place.
        if kind.hasPrefix("image/"), let cid = h("content-id")?.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")), !cid.isEmpty {
            let enc = (h("content-transfer-encoding") ?? "").lowercased()
            let b64 = enc == "base64" ? body.filter { !$0.isWhitespace } : Data(body.utf8).base64EncodedString()
            mail.inline[cid] = "data:\(kind);base64,\(b64)"
            if !disposition.lowercased().hasPrefix("attachment") { return }
        }
        if disposition.lowercased().hasPrefix("attachment") || (name != nil && !kind.hasPrefix("text/")) {
            mail.attachments.append(decodeWords(name ?? "attachment"))
            return
        }
        let decoded = decode(body, encoding: h("content-transfer-encoding") ?? "", charset: param(type, "charset"))
        if kind == "text/html", mail.html == nil { mail.html = decoded }
        else if kind == "text/plain", mail.text == nil { mail.text = decoded }
    }

    static func decode(_ body: String, encoding: String, charset: String?) -> String {
        let enc: String.Encoding = (charset?.lowercased().contains("8859") ?? false) ? .isoLatin1 : .utf8
        switch encoding.lowercased() {
        case "base64":
            let d = Data(base64Encoded: body.filter { !$0.isWhitespace }) ?? Data()
            return String(data: d, encoding: enc) ?? String(decoding: d, as: UTF8.self)
        case "quoted-printable":
            return quotedPrintable(body, enc)
        default: return body
        }
    }
    static func quotedPrintable(_ s: String, _ enc: String.Encoding, underscores: Bool = false) -> String {
        var bytes: [UInt8] = []
        let u = Array(s.replacingOccurrences(of: "=\n", with: "").replacingOccurrences(of: "=\r\n", with: "").utf8)
        var i = 0
        while i < u.count {
            if u[i] == UInt8(ascii: "="), i + 2 < u.count, let b = UInt8(String(bytes: u[(i + 1)...(i + 2)], encoding: .ascii) ?? "", radix: 16) { bytes.append(b); i += 3 }
            else if underscores && u[i] == UInt8(ascii: "_") { bytes.append(32); i += 1 }
            else { bytes.append(u[i]); i += 1 }
        }
        return String(data: Data(bytes), encoding: enc) ?? String(decoding: bytes, as: UTF8.self)
    }
    /// `=?UTF-8?B?…?=` and `=?UTF-8?Q?…?=` words in headers.
    public static func decodeWords(_ s: String) -> String {
        guard s.contains("=?") else { return s }
        let pattern = #"=\?([^?]+)\?([bBqQ])\?([^?]*)\?="#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        var out = s
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            guard let all = Range(m.range, in: s), let cs = Range(m.range(at: 1), in: s), let mode = Range(m.range(at: 2), in: s), let txt = Range(m.range(at: 3), in: s) else { continue }
            let enc: String.Encoding = s[cs].lowercased().contains("8859") ? .isoLatin1 : .utf8
            let word = s[mode].lowercased() == "b"
                ? (Data(base64Encoded: String(s[txt])).flatMap { String(data: $0, encoding: enc) } ?? String(s[txt]))
                : quotedPrintable(String(s[txt]), enc, underscores: true)
            out.replaceSubrange(Range(m.range, in: out) ?? all, with: word)
        }
        return out.replacingOccurrences(of: "?= =?", with: "?==?")
    }
}

extension CaughtMail {
    /// The project that sent it, when Devtop could tell (a header it adds when saving).
    public var project: String? { headers.first { $0.0 == "X-Devtop-Project" }?.1 }
    public var size: Int { raw.utf8.count }
}

/// Things in an email that will go wrong for real recipients.
public enum MailChecks {
    public static func check(_ m: CaughtMail) -> [String] {
        var out: [String] = []
        if m.text == nil, m.html != nil { out.append("No plain-text version; some mail apps and spam filters mark that down.") }
        let html = m.html ?? ""
        let links = matches(html, #"href\s*=\s*["']([^"']+)["']"#)
        let local = links.filter { $0.range(of: #"^https?://(localhost|127\.0\.0\.1|0\.0\.0\.0|[^/]+\.(test|local|localhost))(:\d+)?(/|$)"#, options: .regularExpression) != nil }
        if let l = local.first { out.append("\(local.count == 1 ? "A link goes" : "\(local.count) links go") to this Mac (\(l.prefix(60))). Right while you develop; when it goes live, APP_URL must be the real address or recipients can't open \(local.count == 1 ? "it" : "them").") }
        let plain = links.filter { $0.hasPrefix("http://") && !local.contains($0) }
        if !plain.isEmpty { out.append("\(plain.count) \(plain.count == 1 ? "link uses" : "links use") http:// instead of https://.") }
        if links.contains(where: { $0 == "#" || $0.isEmpty }) { out.append("A link has no address (href=\"#\").") }
        let imgs = matches(html, #"<img\b[^>]*>"#, group: 0)
        let noAlt = imgs.filter { !$0.lowercased().contains("alt=") }
        if !noAlt.isEmpty { out.append("\(noAlt.count) \(noAlt.count == 1 ? "image has" : "images have") no alt text, shown when images are blocked.") }
        let srcs = imgs.flatMap { matches($0, #"src\s*=\s*["']([^"']+)["']"#) }
        if srcs.contains(where: { $0.range(of: #"^https?://(localhost|127\.0\.0\.1|[^/]+\.test)"#, options: .regularExpression) != nil }) { out.append("Images load from this Mac, so recipients won't see them.") }
        if m.size > 1_000_000 { out.append("It's \(m.size / 1000) KB; Gmail clips messages over about 100 KB of HTML and large mail is slow on phones.") }
        else if html.utf8.count > 102_000 { out.append("Its HTML is over 102 KB, so Gmail will cut it off with “View entire message”.") }
        if m.subject.isEmpty || m.subject == "(no subject)" { out.append("It has no subject.") }
        if !m.from.contains("@") { out.append("The From address is missing or invalid.") }
        return out
    }
    static func matches(_ s: String, _ p: String, group: Int = 1) -> [String] {
        guard let re = try? NSRegularExpression(pattern: p, options: .caseInsensitive) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range(at: group), in: s).map { String(s[$0]) } }
    }
}

/// The conversation with one SMTP client, without the network: lines in, replies out. Accepts any login and every
/// recipient; nothing is ever sent on.
public struct SMTPSession: Sendable {
    public private(set) var finished: [(raw: String, to: [String])] = []
    private var to: [String] = []
    private var data: [String]? = nil
    private var authStep = 0 // AUTH LOGIN asks twice
    public var closed = false
    public init() {}

    public static let greeting = "220 devtop mail catcher ready\r\n"

    /// One line from the client (without its line ending). The reply to send, if any.
    public mutating func handle(_ line: String) -> String? {
        if var d = data {
            if line == "." {
                data = nil
                finished.append((d.joined(separator: "\r\n") + "\r\n", to)); to = []
                return "250 OK: caught by Devtop\r\n"
            }
            d.append(line.hasPrefix("..") ? String(line.dropFirst()) : line)
            data = d
            return nil
        }
        if authStep > 0 { authStep -= 1; return authStep > 0 ? "334 UGFzc3dvcmQ6\r\n" : "235 2.7.0 Accepted\r\n" }
        let verb = line.split(separator: " ").first.map { $0.uppercased() } ?? ""
        switch verb {
        case "EHLO": return "250-devtop\r\n250-SIZE 52428800\r\n250-8BITMIME\r\n250-AUTH PLAIN LOGIN\r\n250 SMTPUTF8\r\n"
        case "HELO": return "250 devtop\r\n"
        case "AUTH":
            let parts = line.split(separator: " ")
            if parts.count >= 2, parts[1].uppercased() == "LOGIN" { authStep = parts.count == 3 ? 1 : 2; return parts.count == 3 ? "334 UGFzc3dvcmQ6\r\n" : "334 VXNlcm5hbWU6\r\n" }
            if parts.count == 2 { authStep = 1; return "334 \r\n" }
            return "235 2.7.0 Accepted\r\n"
        case "MAIL": to = []; return "250 OK\r\n"
        case "RCPT":
            if let a = line.firstIndex(of: "<"), let b = line.lastIndex(of: ">"), a < b { to.append(String(line[line.index(after: a)..<b])) }
            return "250 OK\r\n"
        case "DATA": data = []; return "354 End data with <CR><LF>.<CR><LF>\r\n"
        case "RSET": to = []; data = nil; return "250 OK\r\n"
        case "NOOP": return "250 OK\r\n"
        case "QUIT": closed = true; return "221 Bye\r\n"
        case "STARTTLS": return "454 TLS not available\r\n"
        default: return "502 Command not implemented\r\n"
        }
    }
    public mutating func takeFinished() -> [(raw: String, to: [String])] { defer { finished = [] }; return finished }
}

/// Listens on 127.0.0.1 and hands every caught message to `received`.
public final class MailCatcher: @unchecked Sendable {
    public let port: UInt16
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "devtop.mail")
    /// The message, its recipients, and the client's own port (to find which process sent it).
    public var received: ((String, [String], UInt16?) -> Void)?
    public var failed: ((String) -> Void)?
    public init(port: UInt16) { self.port = port }

    public func start() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        params.allowLocalEndpointReuse = true
        let l = try NWListener(using: params)
        l.newConnectionHandler = { [weak self] c in self?.serve(c) }
        l.stateUpdateHandler = { [weak self] s in
            if case .failed(let e) = s { self?.failed?(e.debugDescription) }
        }
        l.start(queue: queue)
        listener = l
    }
    public func stop() { listener?.cancel(); listener = nil }

    private func serve(_ c: NWConnection) {
        var session = SMTPSession()
        var buffer = Data()
        var clientPort: UInt16?
        if case .hostPort(_, let p) = c.endpoint { clientPort = p.rawValue }
        c.start(queue: queue)
        c.send(content: Data(SMTPSession.greeting.utf8), completion: .contentProcessed { _ in })
        func receive() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
                if let data { buffer.append(data) }
                var replies = ""
                while let r = buffer.range(of: Data("\n".utf8)) {
                    var line = String(decoding: buffer[buffer.startIndex..<r.lowerBound], as: UTF8.self)
                    if line.hasSuffix("\r") { line.removeLast() }
                    buffer.removeSubrange(buffer.startIndex..<r.upperBound)
                    if let reply = session.handle(line) { replies += reply }
                }
                for m in session.takeFinished() { self?.received?(m.raw, m.to, clientPort) }
                if !replies.isEmpty { c.send(content: Data(replies.utf8), completion: .contentProcessed { _ in }) }
                if session.closed || done || error != nil || buffer.count > 60 << 20 {
                    c.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
                    return
                }
                receive()
            }
        }
        receive()
    }
}
