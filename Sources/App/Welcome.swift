import AppKit
import Engine
import SwiftUI

/// The first screen of the welcome: what Devtop found this Mac is used for, as cards already ticked from the evidence
/// (projects by language, Docker, database servers, coding agents, local models). Each card says why it is ticked and
/// switches on the parts of Devtop that serve it, so nobody has to know what a "module" is on day one.
struct LineupKind: Identifiable, Equatable {
    let id: String, title: String, logo: String?, symbol: String
    var evidence: String?              // why Devtop thinks so; nil = nothing found
    var hint: String? = nil            // shown instead when nothing was found but Devtop can help anyway
    let modules: [Module]
    let frameworks: Set<String>        // Frameworks names that count as this kind
}

enum Lineup {
    static func kinds(used: [String: Int], folder: String) -> [LineupKind] {
        let where_ = (folder as NSString).abbreviatingWithTildeInPath
        func count(_ names: Set<String>) -> Int { used.filter { names.contains($0.key) }.values.reduce(0, +) }
        func projects(_ n: Int) -> String? { n == 0 ? nil : "\(n) \(n == 1 ? "project" : "projects") in \(where_)" }
        let php: Set<String> = ["Laravel", "Symfony", "WordPress", "Drupal", "PHP", "Statamic"]
        let js: Set<String> = ["Next.js", "Vite", "Nuxt", "React", "Svelte", "SvelteKit", "Astro", "Remix", "React Router", "Express", "NestJS",
                               "Fastify", "Hono", "Koa", "AdonisJS", "Angular", "Gatsby", "Solid", "Qwik", "Node.js", "Bun", "Deno", "Payload", "Strapi"]
        let py: Set<String> = ["Django", "Flask", "FastAPI", "Python", "Streamlit", "Gunicorn"]
        let mobile: Set<String> = ["Expo", "Flutter", "React Native"]
        let other: Set<String> = ["Rails", "Ruby on Rails", "Go", "Gin", "Rust", "Elixir", "Phoenix", "Spring", ".NET"]
        let fm = FileManager.default
        let docker = ["/Applications/Docker.app", "/Applications/OrbStack.app"].first(where: fm.fileExists).map { ($0 as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "") }
        // Servers from anywhere: Devtop's own, DBngin, and Homebrew's builds of any version (postgresql@16 included).
        let opt = (try? fm.contentsOfDirectory(atPath: Brew.prefix + "/opt")) ?? []
        let brewDBs = OwnServers.engines.filter { e in opt.contains { $0 == e.id || $0.hasPrefix(e.id + "@") } }.map(\.type)
        let dbs = (OwnServers.load().isEmpty ? [] : ["Devtop's servers"]) + (fm.fileExists(atPath: "/Applications/DBngin.app") ? ["DBngin"] : []) + brewDBs
        let agents = AgentCLI.installed.map(\.0.name)
        return [
            LineupKind(id: "php", title: "PHP and Laravel", logo: "laravel", symbol: "chevron.left.forwardslash.chevron.right",
                       evidence: projects(count(php)) ?? (Herd.installed ? "Laravel Herd installed" : nil),
                       modules: [.databases, .mail] + (Herd.installed ? [.herd] : []), frameworks: php),
            LineupKind(id: "js", title: "JavaScript and TypeScript", logo: "nodedotjs", symbol: "curlybraces", evidence: projects(count(js)), modules: [], frameworks: js),
            LineupKind(id: "python", title: "Python", logo: "python", symbol: "curlybraces", evidence: projects(count(py)), modules: [], frameworks: py),
            LineupKind(id: "mobile", title: "Mobile apps", logo: "expo", symbol: "iphone", evidence: projects(count(mobile)), modules: [], frameworks: mobile),
            LineupKind(id: "other", title: "Ruby, Go, Rust and more", logo: nil, symbol: "hammer", evidence: projects(count(other)), modules: [], frameworks: other),
            LineupKind(id: "docker", title: "Containers", logo: "docker", symbol: "shippingbox", evidence: docker.map { "\($0) installed" }, modules: [.docker], frameworks: []),
            LineupKind(id: "db", title: "Database servers", logo: "postgresql", symbol: "cylinder.split.1x2",
                       evidence: dbs.isEmpty ? nil : dbs.prefix(3).joined(separator: ", "),
                       hint: Brew.installed ? "None yet: Devtop can set up PostgreSQL, MySQL or Redis" : nil, modules: [.databases, .brew], frameworks: []),
            LineupKind(id: "agents", title: "Coding agents", logo: nil, symbol: "terminal", evidence: agents.isEmpty ? nil : agents.joined(separator: ", "),
                       modules: [.agents], frameworks: []),
            LineupKind(id: "models", title: "Local models", logo: "ollama", symbol: "cpu", evidence: Ollama.installed ? "Ollama installed" : nil, modules: [.models], frameworks: []),
        ]
    }

    /// Projects other tools already know about (Herd's and Valet's linked sites), so moving to Devtop keeps them.
    static func elsewhere() -> [(root: String, from: String)] {
        var out: [(String, String)] = []
        if Herd.installed { out += Herd.sites().filter(\.linked).map { ($0.path, "Herd") } }
        let valet = NSHomeDirectory() + "/.config/valet/Sites"
        for name in (try? FileManager.default.contentsOfDirectory(atPath: valet)) ?? [] {
            if let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: valet + "/" + name) { out.append((dest, "Valet")) }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.0).inserted && FileManager.default.fileExists(atPath: $0.0) }
    }
}

/// One card on the first screen.
struct LineupCard: View {
    let kind: LineupKind
    @Binding var on: Bool
    @State private var hovering = false
    var body: some View {
        Button { on.toggle() } label: {
            HStack(alignment: .top, spacing: 10) {
                Group {
                    if let slug = kind.logo, let img = Icons.logoTile(slug, side: 30) { Image(nsImage: img) }
                    else {
                        Image(systemName: kind.symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                            .frame(width: 30, height: 30).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(.callout.weight(.semibold)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
                    Text(kind.evidence ?? kind.hint ?? "Nothing found yet").font(.caption).foregroundStyle(kind.evidence == nil ? .tertiary : .secondary).lineLimit(2)
                }
                Spacer(minLength: 4)
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 16))
                    .foregroundStyle(on ? Color.accentColor : Color.secondary.opacity(0.5))
            }
            .padding(10).frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
            .background(Color.primary.opacity(on ? 0.06 : hovering ? 0.035 : 0.015), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? Color.accentColor.opacity(0.7) : Color(nsColor: Theme.controlBorder), lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
        .help(kind.modules.isEmpty ? "" : "Turns on: " + kind.modules.map(\.title).joined(separator: ", "))
    }
}
