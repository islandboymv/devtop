import AppKit
import Engine
import SwiftUI

/// Saving Devtop's settings to a file and restoring them, on Settings › Data.
@MainActor enum BackupFlow {
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
    static var preferences: [String: Any] {
        Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) } ?? [:]
    }
    static func current(_ model: Model) -> SettingsBackup {
        SettingsBackup(version: version, stacks: model.stacks.stacks, routes: model.localDomains.routes, tasks: TaskStore.shared.tasks, ports: PortBookFile.load(), preferences: preferences)
    }

    /// Asks where, then writes the file. Nil when it worked or was cancelled.
    static func export(_ model: Model) -> String? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = SettingsBackup.fileName()
        panel.message = "Projects' stacks, local domains, scheduled tasks and preferences. No logs, mail, keys or .env values."
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do { try current(model).encoded().write(to: url, options: .atomic); return nil } catch { return error.localizedDescription }
    }

    static func choose() -> Result<SettingsBackup, Error>? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .data]; panel.allowsOtherFileTypes = true
        panel.directoryURL = URL(fileURLWithPath: FileManager.default.fileExists(atPath: SettingsBackup.folder) ? SettingsBackup.folder : NSHomeDirectory() + "/Downloads")
        panel.message = "Choose a Devtop settings file"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return Result { try SettingsBackup.decode(try Data(contentsOf: url)) }
    }

    /// Keeps a copy of what is here now and reports ports kept during restore.
    static func restore(_ b: SettingsBackup, _ plan: SettingsBackup.Plan, model: Model) throws -> (copy: String, conflicts: [PortBook.Conflict]) {
        try FileManager.default.createDirectory(atPath: SettingsBackup.folder, withIntermediateDirectories: true)
        let copy = SettingsBackup.folder + "/" + SettingsBackup.fileName().replacingOccurrences(of: ".devtop", with: " (before restore).devtop")
        try current(model).encoded().write(to: URL(fileURLWithPath: copy), options: .atomic)

        for s in plan.newStacks + plan.changedStacks { model.stacks.save(s) }
        if model.localDomains.installed {
            for r in plan.newRoutes { model.localDomains.add(r) }
            for r in plan.changedRoutes {
                guard let here = model.localDomains.routes.first(where: { $0.domain == r.domain }) else { continue }
                var x = r; x.id = here.id; model.localDomains.update(x)
            }
        }
        for t in plan.newTasks { TaskStore.shared.save(t) }
        var conflicts: [PortBook.Conflict] = []
        if let p = b.ports, !p.reserved.isEmpty || !p.ranges.isEmpty {
            conflicts = PortBookFile.merge(p).conflicts
        }
        for (k, v) in b.preferenceValues { UserDefaults.standard.set(v, forKey: k) }
        return (copy, conflicts)
    }
}

/// The Backup section of Settings › Data.
struct BackupSection: View {
    let model: Model
    @State private var restoring: SettingsBackup?
    @State private var note: String?
    var body: some View {
        SwiftUI.Section {
            LabeledContent {
                HStack(spacing: 8) {
                    Button("Save to File…") { note = BackupFlow.export(model) }
                    Button("Restore…") {
                        switch BackupFlow.choose() {
                        case .success(let b): restoring = b
                        case .failure(let e): note = "That file couldn't be read: \(e.localizedDescription)"
                        case nil: break
                        }
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Settings backup")
                    Text("Stacks, domains, scheduled tasks and preferences, to keep or to move to another Mac").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        } header: { Text("Backup") }
        .sheet(item: Binding(get: { restoring.map(Pending.init) }, set: { restoring = $0?.backup })) { p in
            RestoreSheet(backup: p.backup, model: model) { note = $0 }
        }
    }
    struct Pending: Identifiable { let backup: SettingsBackup; var id: Date { backup.made } }
}

/// What a restore will change, before it does.
struct RestoreSheet: View {
    let backup: SettingsBackup
    let model: Model
    let done: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var failed: String?
    var body: some View {
        let plan = backup.plan(stacks: model.stacks.stacks, routes: model.localDomains.routes, tasks: TaskStore.shared.tasks)
        SheetFrame(title: "Restore Settings", symbol: "arrow.counterclockwise",
                   subtitle: "From Devtop \(backup.version), saved \(backup.made.formatted(date: .abbreviated, time: .shortened)). What is here and not in the file stays.") {
            VStack(spacing: 0) {
                line("folder", "Projects", plan.newStacks.count, plan.changedStacks.count, names: (plan.newStacks + plan.changedStacks).map(\.name))
                RowDivider()
                line("link", "Local domains", plan.newRoutes.count, plan.changedRoutes.count, names: (plan.newRoutes + plan.changedRoutes).map(\.domain),
                     note: model.localDomains.installed || (plan.newRoutes.isEmpty && plan.changedRoutes.isEmpty) ? nil : "Set up local domains first; these are skipped")
                RowDivider()
                line("clock", "Scheduled tasks", plan.newTasks.count, 0, names: plan.newTasks.map(\.name))
                RowDivider()
                line("gearshape", "Preferences", 0, plan.preferences, names: [])
                if !plan.missingFolders.isEmpty {
                    RowDivider()
                    Label("\(plan.missingFolders.count == 1 ? "1 project folder isn't" : "\(plan.missingFolders.count) project folders aren't") on this Mac yet: \(plan.missingFolders.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")). Clone them to the same place and they show up.",
                          systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color)).padding(Metrics.cardPadding).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .contentPanel(cornerRadius: 10)
            if let failed { Text(failed).font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)) }
            Text("A copy of your current settings is saved first, in Devtop's Backups folder, so you can go back.").font(.caption).foregroundStyle(.secondary)
        } footer: {
            Button("Cancel") { dismiss() }.secondaryAction().keyboardShortcut(.cancelAction)
            Button("Restore") {
                do {
                    let (copy, conflicts) = try BackupFlow.restore(backup, plan, model: model)
                    let summary = "Restored. Your previous settings are in \((copy as NSString).abbreviatingWithTildeInPath). Some preferences apply the next time Devtop opens."
                    done(([summary] + conflicts.map(\.message)).joined(separator: "\n"))
                    dismiss()
                } catch { failed = "Nothing was changed: \(error.localizedDescription)" }
            }
            .primaryAction().keyboardShortcut(.defaultAction).disabled(plan.isEmpty)
        }
        .frame(width: 540)
    }

    private func line(_ symbol: String, _ title: String, _ new: Int, _ changed: Int, names: [String], note: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let note { Text(note).font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color)) }
                else if !names.isEmpty { Text(names.prefix(5).joined(separator: ", ") + (names.count > 5 ? " and \(names.count - 5) more" : "")).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer()
            Text(new == 0 && changed == 0 ? "Nothing to change" : [new > 0 ? "\(new) new" : nil, changed > 0 ? (title == "Preferences" ? "\(changed) set" : "\(changed) updated") : nil].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(new + changed == 0 ? .tertiary : .primary).monospacedDigit()
        }
        .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 10)
    }
}
