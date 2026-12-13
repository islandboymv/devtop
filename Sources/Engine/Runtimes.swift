import Foundation

/// The language versions a project asks for, found among the ones installed through version managers (nvm, fnm,
/// Volta, Herd, pyenv, uv, rbenv, Homebrew). Devtop puts the matching one first on the PATH when it runs the
/// project, so it runs on the version it wants without changing anything global.
public enum Runtimes {
    public struct Found: Sendable, Equatable { public let tool: String, version: String, bin: String }

    static var home: String { NSHomeDirectory() }
    static var shims: String { home + "/Library/Application Support/Devtop/runtimes" }

    /// Every installed version of a tool, with the folder that holds its command.
    public static func installed(_ tool: String) -> [Found] {
        let fm = FileManager.default
        func dirs(_ base: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: base)) ?? []).filter { !$0.hasPrefix(".") }.map { base + "/" + $0 } }
        func version(_ s: String) -> String? {
            s.range(of: #"\d+(\.\d+)*"#, options: .regularExpression).map { String(s[$0]) }
        }
        var out: [Found] = []
        func add(_ dir: String, _ bin: String, exe: String) {
            guard fm.isExecutableFile(atPath: bin + "/" + exe), let v = version((dir as NSString).lastPathComponent) else { return }
            out.append(Found(tool: tool, version: v, bin: bin))
        }
        switch tool {
        case "node":
            for base in [home + "/.nvm/versions/node", home + "/Library/Application Support/Herd/config/nvm/versions/node"] { for d in dirs(base) { add(d, d + "/bin", exe: "node") } }
            for base in [home + "/.local/share/fnm/node-versions", home + "/Library/Application Support/fnm/node-versions"] { for d in dirs(base) { add(d, d + "/installation/bin", exe: "node") } }
            for d in dirs(home + "/.volta/tools/image/node") { add(d, d + "/bin", exe: "node") }
            for d in dirs("/opt/homebrew/opt").filter({ ($0 as NSString).lastPathComponent.hasPrefix("node@") }) { add(d, d + "/bin", exe: "node") }
        case "python":
            for d in dirs(home + "/.pyenv/versions") { add(d, d + "/bin", exe: "python3") }
            for d in dirs(home + "/.local/share/uv/python") where (d as NSString).lastPathComponent.hasPrefix("cpython-") {
                guard let v = version(String((d as NSString).lastPathComponent.dropFirst(8))) else { continue }
                if fm.isExecutableFile(atPath: d + "/bin/python3") { out.append(Found(tool: tool, version: v, bin: d + "/bin")) }
            }
            for d in dirs("/opt/homebrew/opt").filter({ ($0 as NSString).lastPathComponent.hasPrefix("python@") }) { add(d, d + "/libexec/bin", exe: "python3") }
        case "php":
            // Herd keeps php84, php83… side by side; a folder with a plain `php` link stands in for each.
            let herd = home + "/Library/Application Support/Herd/bin"
            for f in ((try? fm.contentsOfDirectory(atPath: herd)) ?? []) where f.range(of: #"^php\d{2}$"#, options: .regularExpression) != nil {
                let digits = f.dropFirst(3), v = "\(digits.first!).\(digits.dropFirst())"
                let dir = shims + "/php-" + v
                if !fm.fileExists(atPath: dir + "/php") {
                    try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
                    try? fm.createSymbolicLink(atPath: dir + "/php", withDestinationPath: herd + "/" + f)
                }
                out.append(Found(tool: tool, version: v, bin: dir))
            }
            for d in dirs("/opt/homebrew/opt").filter({ ($0 as NSString).lastPathComponent.hasPrefix("php@") }) { add(d, d + "/bin", exe: "php") }
        case "ruby":
            for d in dirs(home + "/.rbenv/versions") { add(d, d + "/bin", exe: "ruby") }
        default: break
        }
        return out
    }

    /// The newest installed version that meets the request.
    public static func best(_ tool: String, _ wanted: String) -> Found? {
        installed(tool).filter { EnvCheck.satisfies($0.version, wanted) }.max { EnvCheck.parts($0.version).lexicographicallyPrecedes(EnvCheck.parts($1.version)) }
    }

    /// Folders to put first on the PATH so the project gets the versions it asks for; nil when nothing applies.
    public static func path(for root: String) -> String? {
        let wants = EnvCheck.check(root).versions
        let bins = wants.compactMap { best($0.tool, $0.wanted)?.bin }
        return bins.isEmpty ? nil : bins.joined(separator: ":")
    }
    /// A shell prefix that applies `path(for:)`.
    public static func shellPrefix(for root: String) -> String {
        path(for: root).map { "export PATH=\(Shell.quote($0)):\"$PATH\"; " } ?? ""
    }

    /// The command that installs a version with the manager already on this Mac, or Homebrew.
    public static func installCommand(_ tool: String, _ wanted: String) -> String? {
        let fm = FileManager.default
        let v = wanted.trimmingCharacters(in: CharacterSet(charactersIn: "^~>=< v")).split(whereSeparator: { $0 == " " || $0 == "|" }).first.map(String.init) ?? wanted
        let major = v.split(separator: ".").first.map(String.init) ?? v
        let majorMinor = v.split(separator: ".").prefix(2).joined(separator: ".")
        func has(_ p: String) -> Bool { fm.fileExists(atPath: home + p) || fm.isExecutableFile(atPath: "/opt/homebrew/bin" + p) }
        switch tool {
        case "node":
            if has("/.nvm/nvm.sh") { return "source ~/.nvm/nvm.sh && nvm install \(v)" }
            if fm.isExecutableFile(atPath: "/opt/homebrew/bin/fnm") { return "fnm install \(v)" }
            if fm.fileExists(atPath: home + "/.volta/bin/volta") { return "~/.volta/bin/volta install node@\(v)" }
            if fm.fileExists(atPath: home + "/Library/Application Support/Herd/config/nvm/nvm.sh") { return "source ~/Library/Application\\ Support/Herd/config/nvm/nvm.sh && nvm install \(v)" }
            return "brew install node@\(major)"
        case "python":
            if fm.isExecutableFile(atPath: "/opt/homebrew/bin/uv") || has("/.local/bin/uv") { return "uv python install \(majorMinor)" }
            if fm.isExecutableFile(atPath: "/opt/homebrew/bin/pyenv") { return "pyenv install -s \(majorMinor)" }
            return "brew install python@\(majorMinor)"
        case "php":
            if fm.isExecutableFile(atPath: home + "/Library/Application Support/Herd/bin/herd") { return "herd php:install \(majorMinor)" }
            return "brew install php@\(majorMinor)"
        case "ruby":
            if fm.isExecutableFile(atPath: "/opt/homebrew/bin/rbenv") { return "rbenv install -s \(v)" }
            return "brew install ruby"
        case "go": return "brew install go"
        default: return nil
        }
    }
}
