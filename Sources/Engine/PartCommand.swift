import Darwin
import Foundation

/// Whether a saved part's command can start: the program it runs is found the way Devtop starts parts (a login zsh
/// that reads ~/.zshrc, with the versions the project asks for first, in the part's folder).
public enum PartCommand {
    /// The program a command runs: its first word after `VAR=value` settings, `cd folder &&` and `exec`.
    /// Nil for a command that starts with shell syntax Devtop doesn't follow (a subshell, a quote it can't close).
    public static func program(_ command: String) -> String? {
        var words = command.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        while let w = words.first {
            if w.range(of: "^[A-Za-z_][A-Za-z0-9_]*=", options: .regularExpression) != nil, !w.contains(" ") {
                // A quoted value with spaces runs on to the word that closes it.
                let value = w.split(separator: "=", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
                words.removeFirst()
                if let q = value.first, q == "\"" || q == "'", value.count == 1 || value.last != q {
                    guard let end = words.firstIndex(where: { $0.last == q }) else { return nil }
                    words.removeFirst(end + 1)
                }
                continue
            }
            if w == "cd", words.count >= 3, ["&&", ";"].contains(words[2]) { words.removeFirst(3); continue }
            if w == "cd", words.count >= 2, words[1].hasSuffix(";") || words[1].hasSuffix("&&") { words.removeFirst(2); continue }
            if ["exec", "command", "nohup"].contains(w) { words.removeFirst(); continue }
            break
        }
        guard var first = words.first else { return nil }
        if first.hasSuffix(";") { first.removeLast() }
        if let q = first.first, q == "\"" || q == "'" {
            guard first.count > 1, first.last == q else { return nil }
            first = String(first.dropFirst().dropLast())
        }
        guard !first.isEmpty, !"(){}[!$`<>|&".contains(first.first!) else { return nil }
        return first
    }

    /// Whether the shell Devtop starts parts with finds `program` in `dir`. `env` is the environment it starts with
    /// (StackRunner.environment); tests give their own HOME and PATH.
    public static func resolves(_ program: String, in dir: String, root: String, env: [String: String], timeout: TimeInterval = 20) -> Bool {
        if program.contains("/") {
            let path = program.hasPrefix("/") ? program : program.hasPrefix("~/") ? (env["HOME"] ?? NSHomeDirectory()) + program.dropFirst() : dir + "/" + program
            return FileManager.default.isExecutableFile(atPath: path)
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = Shell.checkArgs(Runtimes.shellPrefix(for: root) + "command -v " + Shell.quote(program) + " >/dev/null 2>&1")
        p.environment = env
        p.currentDirectoryURL = URL(fileURLWithPath: FileManager.default.fileExists(atPath: dir) ? dir : root)
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        let end = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning { p.terminate(); return true } // a shell that hangs reading ~/.zshrc says nothing about the program
        return p.terminationStatus == 0
    }

    /// In one of the places installers put programs, whether or not the PATH has it.
    static func installedSomewhere(_ program: String) -> Bool {
        let home = NSHomeDirectory()
        let dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", home + "/.bun/bin", home + "/.deno/bin", home + "/.cargo/bin",
                    home + "/go/bin", "/usr/local/go/bin", home + "/.local/bin", home + "/.volta/bin", home + "/Library/Application Support/Herd/bin", "/Applications/Docker.app/Contents/Resources/bin", home + "/.orbstack/bin"]
        return dirs.contains { FileManager.default.isExecutableFile(atPath: $0 + "/" + program) }
    }
    /// What to do when `program` isn't found.
    public static func fix(_ program: String) -> String {
        switch program {
        case "pnpm", "yarn":
            return "\(program) isn't on Devtop's PATH: run corepack enable (it comes with Node), or use the full path"
        case "node", "npm", "npx":
            return "\(program) isn't on Devtop's PATH: install Node (nvm, Herd or Homebrew) where a login shell finds it, or use the full path"
        case "php", "composer":
            return "\(program) isn't on Devtop's PATH: install it with Herd or Homebrew, or use the full path"
        default:
            if program.contains("/") { return "\(program) doesn't exist or can't be run: check the path and that it is executable" }
            // Not on the PATH and in none of the usual places: it isn't installed at all, which is a different fix.
            if !installedSomewhere(program) {
                let how = ["bun": "brew install oven-sh/bun/bun", "deno": "brew install deno", "go": "brew install go", "uv": "brew install uv",
                           "cargo": "rustup (rustup.rs)", "ruby": "brew install ruby", "python3": "brew install python", "docker": "Docker Desktop or OrbStack"][program]
                return "\(program) isn't installed on this Mac" + (how.map { ": install it with \($0)" } ?? "")
            }
            return "\(program) isn't on Devtop's PATH (a login zsh that reads ~/.zshrc): add its folder to PATH in ~/.zprofile or ~/.zshrc, or use the full path"
        }
    }
}
