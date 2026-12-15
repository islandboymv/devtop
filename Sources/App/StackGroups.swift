import AppKit
import Engine
import SwiftUI

/// Projects that run together, such as a shop's frontend, API and worker in separate folders: one Start and Stop for all.
struct StackGroup: Codable, Hashable, Identifiable {
    var name: String
    var roots: [String]
    var id: String { name }
}

@MainActor final class GroupStore: ObservableObject {
    @Published var groups: [StackGroup] = []
    init() {
        if Demo.on { groups = [StackGroup(name: "Shop", roots: [Demo.shop, Demo.api])]; return }
        if let d = UserDefaults.standard.data(forKey: "stackGroups"), let g = try? JSONDecoder().decode([StackGroup].self, from: d) { groups = g }
    }
    func save(_ g: StackGroup, replacing old: String? = nil) {
        groups.removeAll { $0.name == (old ?? g.name) || $0.name == g.name }
        if !g.roots.isEmpty { groups.append(g) }
        groups.sort { $0.name.lowercased() < $1.name.lowercased() }
        persist()
    }
    func delete(_ g: StackGroup) { groups.removeAll { $0.name == g.name }; persist() }
    private func persist() { if !Demo.on, let d = try? JSONEncoder().encode(groups) { UserDefaults.standard.set(d, forKey: "stackGroups") } }
}

/// The groups as one row of chips on Projects: each with how much of it runs and one Start or Stop.
struct GroupsBar: View {
    let model: Model
    @ObservedObject var groups: GroupStore
    @ObservedObject var stacks: StackStore
    @ObservedObject var live: Live
    @State private var editing: StackGroup?
    var body: some View {
        if !groups.groups.isEmpty {
            HStack(alignment: .center, spacing: 8) {
                Text("Groups").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                FlowChips {
                    ForEach(groups.groups) { g in chip(g) }
                    Button { editing = StackGroup(name: "", roots: []) } label: { Image(systemName: "plus").font(.caption.weight(.semibold)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .frame(width: Metrics.smallControl, height: Metrics.smallControl).modifier(ControlBox(radius: 6))
                        .help("New group: projects that start and stop together")
                }
            }
            .controlSize(.small)
            .sheet(item: $editing) { g in GroupSheet(model: model, groups: groups, stacks: stacks, group: g) }
        }
    }
    private func chip(_ g: StackGroup) -> some View {
        let procs = live.snapshot?.procs ?? []
        let members = g.roots.compactMap { r in stacks.stacks.first { $0.root == r } }
        let parts = members.flatMap { s in s.parts.map { (s, $0) } }
        let up = parts.filter { s, p in if case .stopped = stacks.state(p, s.root, procs: procs) { false } else { true } }.count
        return HStack(spacing: 6) {
            Dot(tone: up == 0 ? .neutral : up == parts.count ? .good : .warning)
            Text(g.name).font(.callout.weight(.medium)).lineLimit(1)
            Text("\(up)/\(parts.count)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            if up > 0 {
                Button { for s in members { stacks.stop(s, model: model) } } label: { Image(systemName: "stop.fill").font(.system(size: 9)) }
                    .buttonStyle(.plain).foregroundStyle(Color(nsColor: Tone.critical.color)).help("Stop everything in \(g.name)")
            } else {
                Button { for s in members { stacks.start(s, procs: procs) }; refresh() } label: { Image(systemName: "play.fill").font(.system(size: 9)) }
                    .buttonStyle(.plain).foregroundStyle(Color(nsColor: Tone.good.color)).help("Start everything in \(g.name)")
            }
            Menu { menu(g, up: up, parts: parts.count, members: members, procs: procs) } label: {
                Image(systemName: "ellipsis").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize().help("More for \(g.name)")
        }
        .padding(.leading, 9).padding(.trailing, 6)
        .frame(height: Metrics.smallControl)
        .modifier(ControlBox(radius: 6))
        .help(members.map(\.name).joined(separator: " · "))
        .contextMenu { menu(g, up: up, parts: parts.count, members: members, procs: procs) }
    }
    @ViewBuilder private func menu(_ g: StackGroup, up: Int, parts: Int, members: [Stack], procs: [Proc]) -> some View {
        if up > 0 && up < parts { Button("Start the Rest") { for s in members { stacks.start(s, procs: procs) }; refresh() } }
        Button("Edit Group…") { editing = g }
        Button("Delete Group") { groups.delete(g) }
    }
    private func refresh() { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { model.tick(full: true) } }
}

struct GroupSheet: View {
    let model: Model
    @ObservedObject var groups: GroupStore
    @ObservedObject var stacks: StackStore
    let group: StackGroup
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var roots: Set<String> = []
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(group.name.isEmpty ? "New group" : "Edit \(group.name)").font(.title3.weight(.semibold))
            Text("Projects in a group start and stop together, from Projects or the menu bar.").foregroundStyle(.secondary)
            TextField("Name, such as Shop", text: $name).inputField()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(stacks.stacks) { s in
                        let on = roots.contains(s.root), flip = { if on { roots.remove(s.root) } else { roots.insert(s.root) } }
                        HoverRow(selected: on, last: s.root == stacks.stacks.last?.root, action: { flip() }) {
                            Toggle(s.name, isOn: Binding(get: { on }, set: { _ in flip() })).toggleStyle(.checkbox).labelsHidden()
                            Text(s.name)
                            Text(s.parts.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                }
            }.frame(maxHeight: 260).contentPanel(cornerRadius: 10)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
                Button("Save") {
                    groups.save(StackGroup(name: name.trimmingCharacters(in: .whitespaces), roots: stacks.stacks.map(\.root).filter(roots.contains)), replacing: group.name.isEmpty ? nil : group.name)
                    dismiss()
                }.keyboardShortcut(.defaultAction).primaryAction().disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || roots.count < 1)
            }
        }
        .padding(20).frame(width: 440)
        .onAppear { name = group.name; roots = Set(group.roots) }
    }
}

/// How many setup problems each project has, checked in the background and kept for ten minutes, for the badge on
/// its card.
@MainActor final class HealthSummaryStore: ObservableObject {
    @Published var issues: [String: Int] = [:]
    private var checked: [String: Date] = [:]
    func check(_ root: String) {
        if Demo.on { issues[root] = root == Demo.admin || root == Demo.api ? 2 : 0; return }
        guard Date().timeIntervalSince(checked[root] ?? .distantPast) > 600 else { return }
        checked[root] = Date()
        Task {
            let n = await Task.detached { () -> Int in
                let env = EnvCheck.check(root) { EnvCheck.installed($0, in: root) }
                return ProjectHealth.files(root, env: env).filter { !$0.ok }.count
            }.value
            issues[root] = n + (HealthCard.audits[root]?.audit?.serious ?? 0 > 0 ? 1 : 0)
        }
    }
    func forget(_ root: String) { checked[root] = nil }
    /// The full count from a project's Health card, which also checks its databases, ports and packages.
    func record(_ root: String, _ n: Int) { checked[root] = Date(); if issues[root] != n { issues[root] = n } }
}
