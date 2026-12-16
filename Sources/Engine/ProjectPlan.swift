import Foundation

/// A new project before it is made: its apps, and everything that follows from them (folders, ports, addresses, what
/// starts first, how they find each other). One app sits in the project's folder; several each get their own.
public struct ProjectPlan: Equatable, Sendable {
    public struct App: Equatable, Sendable, Identifiable {
        public let id: UUID
        /// The part's name and, in a project of several, its folder: web, api, admin.
        public var name: String
        public var template: ProjectTemplate
        public var port: UInt16?
        public init(name: String, template: ProjectTemplate, port: UInt16? = nil) { id = UUID(); self.name = name; self.template = template; self.port = port }
    }
    public var name: String
    /// The folder the project is made in.
    public var parent: String
    public var apps: [App]
    /// Give each app an https://….test address.
    public var domains: Bool
    public init(name: String, parent: String, apps: [App], domains: Bool) { self.name = name; self.parent = parent; self.apps = apps; self.domains = domains }

    public var several: Bool { apps.count > 1 }
    public var root: String { parent + "/" + name }
    public func root(_ a: App) -> String { several ? root + "/" + a.name : root }
    /// What opens when the project opens: the first website, else the first app.
    public var front: App? { apps.first { $0.template.kind == .web } ?? apps.first }
    /// The API the others talk to.
    public var api: App? { several ? apps.first { $0.template.kind == .api } : nil }
    /// Phone apps open on a phone or a simulator, so they get no address.
    public func domain(_ a: App) -> String? {
        guard domains, a.template.kind != .mobile, !name.isEmpty else { return nil }
        return a.id == front?.id ? name + ".test" : a.name + "." + name + ".test"
    }
    public func url(_ a: App) -> String { domain(a).map { "https://" + $0 } ?? "http://localhost:\(a.port ?? 0)" }

    /// What each app is told about the others, in its .env: pages where their API is, Laravel its own address.
    public func env(_ a: App) -> [String] {
        var lines: [String] = []
        if let port = a.port, a.template.laravel { lines += ["APP_URL=" + url(a), "SERVER_PORT=\(port)"] }
        if let api, api.id != a.id, let key = a.template.apiKey { lines.append(key + "=" + url(api)) }
        return lines
    }
    /// The parts Devtop starts. Whatever uses the API starts after it; the API is told which websites may call it.
    public var parts: [StackPart] {
        apps.map { a in
            var p = StackPart(name: several ? a.name : "web", folder: several ? a.name : "", command: a.template.runCommand(a.port ?? 0), port: a.port)
            if let api {
                if a.id != api.id { p.after = [api.name] }
                else {
                    let sites = apps.filter { $0.template.kind == .web }.map(url)
                    if !sites.isEmpty { p.env = ["FRONTEND_URL": sites.joined(separator: ",")] }
                }
            }
            return p
        }
    }
    /// The project's `.devtop.yaml`, so a teammate who clones it gets the same commands, ports and addresses.
    public var config: String {
        var y = "name: \(name)\n"
        if several {
            if domains { y += "https: true\n" }
            y += "parts:\n"
        }
        for (a, p) in zip(apps, parts) {
            let pad = several ? "    " : ""
            if several { y += "  \(a.name):\n\(pad)folder: \(a.name)\n" }
            y += "\(pad)command: \(p.command)\n"
            if let port = a.port { y += "\(pad)port: \(port)\n" }
            if let d = domain(a) { y += "\(pad)domain: \(d)\n" + (several ? "" : "https: true\n") }
            if let after = p.after { y += "\(pad)after: [\(after.joined(separator: ", "))]\n" }
            if let env = p.env { y += "\(pad)env:\n" + env.sorted { $0.key < $1.key }.map { "\(pad)  \($0.key): \($0.value)\n" }.joined() }
        }
        return y
    }
    /// What the repository leaves out, for the files the generators don't cover themselves.
    static let ignore = ".DS_Store\nnode_modules/\nvendor/\n.venv/\n.env\n.env.*\n!.env.example\n"

    /// The folder for several apps: one git repository around them, which the generators see and leave alone.
    public func prepare() throws {
        let fm = FileManager.default
        try fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
        guard several else { return }
        try fm.createDirectory(atPath: root, withIntermediateDirectories: false)
        try Self.ignore.write(toFile: root + "/.gitignore", atomically: true, encoding: .utf8)
        try? GitWork.start(root)
    }
    /// Where an app's generator runs, and what it runs.
    public func command(_ a: App) -> String {
        "cd \(Shell.quote(several ? root : parent)) && " + a.template.command(several ? a.name : name)
    }
    /// After the generator: the port it keeps and what it knows of the others.
    public func finish(_ a: App) {
        let dir = root(a)
        if let port = a.port { _ = a.template.pinPort(root: dir, port: port) }
        // A repository of its own inside the project's would keep the app out of it.
        if several, (try? FileManager.default.contentsOfDirectory(atPath: root + "/.git"))?.isEmpty == false { try? FileManager.default.removeItem(atPath: dir + "/.git") }
        let lines = env(a)
        if !lines.isEmpty { try? DBTools.applyEnv(root: root, lines: lines, folder: dir) }
    }
    /// One app whose generator made no repository gets one, as several do. Nothing is committed.
    public func startRepository() {
        var dir = root
        while dir.count > 1 { // not inside another repository
            if FileManager.default.fileExists(atPath: dir + "/.git") { return }
            dir = (dir as NSString).deletingLastPathComponent
        }
        try? GitWork.start(root)
    }
    public func writeConfig() throws { try config.write(toFile: root + "/.devtop.yaml", atomically: true, encoding: .utf8) }

    /// A problem with the apps' names, in words for the person naming them.
    public func problem(_ a: App) -> String? {
        if !ProjectTemplate.validName(a.name) { return "Use lowercase letters, digits and hyphens." }
        return apps.contains { $0.id != a.id && $0.name == a.name } ? "Two apps can't share a name." : nil
    }

    /// A free port for each kind of app: the registry's own "Next free" first, then its range for that kind, then Devtop's.
    public static func port(_ kind: ProjectTemplate.Kind, registry r: PortRegistry?, taken: Set<UInt16>) -> UInt16? {
        let api = kind == .api, avoid = taken.union(DevtopPorts.own).union([5000, 7000])
        func free(_ p: UInt16) -> Bool { !avoid.contains(p) && r?.owner(p) == nil }
        let range = api ? StackSuggest.apiRange : StackSuggest.webRange, near: ClosedRange<UInt16> = api ? 8000...8999 : 4000...4999
        let words: Set<String> = api ? ["be", "api", "backend", "backends"] : ["fe", "web", "frontend", "frontends"]
        let declared = r?.declaredNext.filter { !words.isDisjoint(with: $0.label.lowercased().split { !$0.isLetter }.map(String.init)) } ?? []
        // The general line before one kept for a family of projects.
        let next = declared.first { l in ["other", "everything", "general"].contains { l.label.lowercased().contains($0) } } ?? declared.first { near.contains($0.port) } ?? declared.first
        if let start = next?.port, let p = (start..<min(start &+ 200, 65000)).first(where: free) { return p }
        return range.first(where: free)
    }
}
