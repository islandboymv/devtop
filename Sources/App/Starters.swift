import Engine
import SwiftUI

/// The starters a developer builds with: chosen when Devtop is set up or in Settings, otherwise read from their own
/// projects. New Project shows these first.
@MainActor enum Starters {
    static let key = "starters"
    /// The chosen ids, or nil before the developer has chosen.
    static func parse(_ raw: String) -> [String]? {
        let ids = raw.split(separator: ",").map(String.init).filter { id in ProjectTemplate.all.contains { $0.id == id } }
        return raw.isEmpty ? nil : ids
    }
    static func save(_ ids: Set<String>) {
        UserDefaults.standard.set(ProjectTemplate.all.map(\.id).filter(ids.contains).joined(separator: ","), forKey: key)
    }

    /// The folders that hold the developer's projects: the projects folder's children and every saved stack.
    static func roots(_ model: Model, folder: String? = nil) -> [String] {
        let scope = folder ?? model.registry?.scope ?? WelcomeSheet.guessFolder()
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: scope)) ?? []).filter { !$0.hasPrefix(".") }
        return Array(Set(names.map { scope + "/" + $0 } + model.stacks.stacks.map(\.root)))
    }
    /// How many projects use each framework. A monorepo counts once for each framework in its top-level folders
    /// (web/, api/, frontend/…).
    static func used(roots: [String]) -> [String: Int] {
        if Demo.on { return ["Next.js": 3, "Laravel": 2, "Vite": 1] }
        var count: [String: Int] = [:]
        let skip: Set<String> = ["node_modules", "vendor", "public", "src", "dist", "build", "storage", "resources", "tests"]
        for root in roots {
            var names = Set<String>()
            if let f = Frameworks.project(root) { names.insert(f.name) }
            let subs = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).filter { !$0.hasPrefix(".") && !skip.contains($0) }
            for s in subs.prefix(30) {
                var dir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: root + "/" + s, isDirectory: &dir), dir.boolValue else { continue }
                if let f = Frameworks.project(root + "/" + s) { names.insert(f.name) }
            }
            for n in names { count[n, default: 0] += 1 }
        }
        return count
    }
    /// How many of the developer's projects a starter matches.
    static func uses(_ t: ProjectTemplate, _ used: [String: Int]) -> Int { t.detects.reduce(0) { $0 + (used[$1] ?? 0) } }

    /// The tools every starter needs that this Mac has. Kept for the session; nil until first checked.
    private(set) static var tools: Set<String>?
    static func checkTools() async -> Set<String> {
        if Demo.on { return Set(ProjectTemplate.all.flatMap(\.needs)) }
        let needs = Set(ProjectTemplate.all.flatMap(\.needs))
        let found = await Task.detached { ToolCheck.available(needs) }.value
        tools = found
        return found
    }
    /// What a starter needs that this Mac doesn't have; empty while still checking.
    static func missing(_ t: ProjectTemplate, _ tools: Set<String>?) -> [String] {
        guard let tools else { return [] }
        return t.needs.filter { !tools.contains($0) }
    }
}

/// One starter: its name and a line under it, outlined, with the accent when picked.
struct StarterTile: View {
    let template: ProjectTemplate
    let on: Bool
    var caption: String? = nil
    var warning = false
    var checkbox = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Label(template.name, systemImage: template.icon).fontWeight(.semibold)
                    Spacer(minLength: 4)
                    if checkbox { Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(on ? Color.accentColor : .secondary) }
                }
                Text(caption ?? template.detail).font(.caption)
                    .foregroundStyle(warning ? Color(nsColor: Tone.warning.color) : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10).frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading).contentShape(Rectangle())
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(on ? Color.accentColor : Color.secondary.opacity(0.35), lineWidth: on ? 2 : 1))
            .opacity(warning && !on ? 0.7 : 1)
        }
        .buttonStyle(.plain)
    }
}

/// Every starter, by language, to tick the ones New Project shows first.
struct StarterPicker: View {
    @Binding var selection: Set<String>
    let used: [String: Int]
    let tools: Set<String>?
    private static let languages = ["JavaScript", "PHP", "Python", "Ruby", "Go"]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Self.languages, id: \.self) { lang in
                let list = ProjectTemplate.all.filter { $0.language == lang }
                if !list.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(lang).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                            ForEach(list) { t in
                                let missing = Starters.missing(t, tools), n = Starters.uses(t, used)
                                StarterTile(template: t, on: selection.contains(t.id),
                                            caption: !missing.isEmpty ? "Needs \(missing.joined(separator: " and "))"
                                                : n > 0 ? "In \(n) of your projects" : nil,
                                            warning: !missing.isEmpty, checkbox: true) {
                                    if selection.contains(t.id) { selection.remove(t.id) } else { selection.insert(t.id) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Settings and New Project: change which starters come first.
struct StarterChooserSheet: View {
    let model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<String> = []
    @State private var used: [String: Int] = [:]
    @State private var tools: Set<String>? = Starters.tools
    var body: some View {
        SheetFrame(title: "Your Starters", symbol: "square.grid.3x2",
                   subtitle: "New Project shows these first; the rest stay one click away under All Starters.") {
            ScrollView { StarterPicker(selection: $selection, used: used, tools: tools).padding(.trailing, 4) }.frame(height: 420)
        } footer: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
            Button("Save") { Starters.save(selection); dismiss() }.keyboardShortcut(.defaultAction).primaryAction()
        }
        .frame(width: 640)
        .task {
            used = Starters.used(roots: Starters.roots(model))
            let current = UserDefaults.standard.string(forKey: Starters.key) ?? ""
            selection = Set(ProjectTemplate.preferred(chosen: Starters.parse(current), used: used).map(\.id))
            tools = await Starters.checkTools()
        }
    }
}
