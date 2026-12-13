import Foundation

/// Moving a project to another port means more than changing the command Devtop runs: its .env (PORT, APP_URL,
/// FRONTEND_URL…) and its dev scripts name the port too. `plan` finds those lines; `apply` changes exactly them.
public enum PortMove {
    public struct Change: Sendable, Equatable, Identifiable {
        public let file: String      // path relative to the folder
        public let line: Int         // 1-based
        public let before: String, after: String
        public var id: String { "\(file):\(line)" }
        public init(file: String, line: Int, before: String, after: String) { self.file = file; self.line = line; self.before = before; self.after = after }
    }

    static let envFiles = [".env", ".env.local", ".env.development", ".env.development.local"]
    static let scriptFiles = ["package.json", "composer.json"]
    /// Ports of other servers live under these keys; they never move with the app.
    static let otherServices = ["DB_", "DATABASE_", "REDIS_", "MYSQL_", "POSTGRES_", "MONGO", "MAIL_", "SMTP_", "MEMCACHED_", "MEILI", "ELASTIC"]

    public static func plan(folder: String, from old: UInt16, to new: UInt16) -> [Change] {
        var out: [Change] = []
        for name in envFiles + scriptFiles {
            guard let text = try? String(contentsOfFile: folder + "/" + name, encoding: .utf8) else { continue }
            out += plan(text: text, file: name, from: old, to: new)
        }
        return out
    }

    public static func plan(text: String, file: String, from old: UInt16, to new: UInt16) -> [Change] {
        let number = "(?<![0-9])\(old)(?![0-9])"
        let env = envFiles.contains(file)
        var out: [Change] = []
        for (i, line) in text.components(separatedBy: "\n").enumerated() {
            guard line.range(of: number, options: .regularExpression) != nil else { continue }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if env {
                guard !trimmed.hasPrefix("#"), let eq = trimmed.firstIndex(of: "=") else { continue }
                let key = trimmed[..<eq].replacingOccurrences(of: "export ", with: "").uppercased()
                if otherServices.contains(where: { key.hasPrefix($0) }) { continue }
                let value = String(trimmed[trimmed.index(after: eq)...])
                let portKey = key.hasSuffix("PORT")
                let urlLike = value.range(of: "(localhost|127\\.0\\.0\\.1|0\\.0\\.0\\.0|\\[::1\\]):\(old)(?![0-9])", options: .regularExpression) != nil
                guard portKey || urlLike else { continue }
            } else {
                // A dev script: `next dev -p 4000`, `--port=8100`, `PORT=4000 …`, or a localhost URL.
                let flag = "(-p|--port|PORT=|--port=|localhost:|127\\.0\\.0\\.1:)\\s*=?\\s*\(old)(?![0-9])"
                guard line.range(of: flag, options: .regularExpression) != nil else { continue }
            }
            let after = line.replacingOccurrences(of: number, with: "\(new)", options: .regularExpression)
            out.append(Change(file: file, line: i + 1, before: line, after: after))
        }
        return out
    }

    public enum Failure: Error, Equatable { case changedMeanwhile(String) }

    /// Writes the changes, file by file. A file whose line no longer reads as planned is left alone.
    public static func apply(_ changes: [Change], folder: String) throws {
        for (file, list) in Dictionary(grouping: changes, by: \.file) {
            let path = folder + "/" + file
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            var lines = text.components(separatedBy: "\n")
            for c in list {
                guard c.line - 1 < lines.count, lines[c.line - 1] == c.before else { throw Failure.changedMeanwhile(file) }
                lines[c.line - 1] = c.after
            }
            try lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
}
