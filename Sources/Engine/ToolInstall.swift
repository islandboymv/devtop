import Foundation

/// Putting a framework's tools on this Mac, so a new project can be made without a trip to the terminal.
public struct ToolInstall: Sendable, Equatable {
    /// What is being installed, as a person would say it: "Rails", "PHP and Composer".
    public let title: String
    /// One line for a login shell.
    public let command: String
    /// It needs Homebrew, which this Mac doesn't have.
    public let needsHomebrew: Bool

    static let names = ["node": "Node.js", "php": "PHP", "composer": "Composer", "python3": "Python", "go": "Go", "rails": "Rails"]
    public static func name(_ tool: String) -> String { names[tool] ?? tool }

    /// How to get the missing tools; nil when nothing is missing or one isn't known. `has` is what the Mac has, as
    /// `ToolCheck` found it: "ruby" there means one new enough for Rails.
    public static func plan(_ missing: [String], has: Set<String>, brew: Bool = Brew.installed, nvm: String? = nvmScript) -> ToolInstall? {
        guard !missing.isEmpty, missing.allSatisfy({ names[$0] != nil }) else { return nil }
        var formulas: [String] = [], after: [String] = []
        for t in missing {
            switch t {
            // A version manager that is already here keeps Node; a second one beside it would only confuse it.
            case "node": if let nvm { after.append("source \(Shell.quote(nvm)) && nvm install --lts && nvm alias default 'lts/*'") } else { formulas.append("node") }
            case "python3": formulas.append("python")
            case "rails":
                // macOS's own Ruby is too old for Rails and its gem folder belongs to the system.
                if !has.contains("ruby") { formulas.append("ruby") }
                after.append("gem install rails --no-document")
            default: formulas.append(t)
            }
        }
        let all = missing.map(name)
        let commands = (formulas.isEmpty ? [] : ["brew install " + formulas.joined(separator: " ")]) + after
        return ToolInstall(title: all.count < 2 ? all[0] : all.dropLast().joined(separator: ", ") + " and " + all.last!,
                           command: commands.joined(separator: " && "), needsHomebrew: !formulas.isEmpty && !brew)
    }
    public static var nvmScript: String? {
        [NSHomeDirectory() + "/.nvm/nvm.sh", NSHomeDirectory() + "/Library/Application Support/Herd/config/nvm/nvm.sh"].first { FileManager.default.fileExists(atPath: $0) }
    }
}
