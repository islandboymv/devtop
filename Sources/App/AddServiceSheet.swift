import AppKit
import Engine
import SwiftUI

/// Gives a project Redis, Meilisearch or MinIO: installs it if needed, starts it, and writes its settings into .env.
struct AddServiceSheet: View {
    let model: Model
    let root: String
    @Environment(\.dismiss) private var dismiss
    @State private var chosen = "redis"
    @State private var everything = false
    @State private var status: [String: String] = [:]
    @State private var working = false
    @State private var log = ""
    @State private var done: String?
    @State private var problem: String?

    private var laravel: Bool { FileManager.default.fileExists(atPath: root + "/artisan") }
    private var service: ProjectService { ProjectService.all.first { $0.id == chosen }! }
    private var bucket: String { ProjectService.bucket(for: root) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add a service to \((root as NSString).lastPathComponent)").font(.title3.weight(.semibold))
            VStack(spacing: 8) {
                ForEach(ProjectService.all) { s in
                    Button { chosen = s.id } label: {
                        HStack(spacing: 10) {
                            Image(systemName: s.icon).frame(width: 22).foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.name).font(.callout.weight(.semibold))
                                Text(s.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(status[s.id] ?? "…").font(.caption).foregroundStyle(.secondary)
                            Image(systemName: chosen == s.id ? "largecircle.fill.circle" : "circle").foregroundStyle(chosen == s.id ? Color.accentColor : .secondary)
                        }
                        .padding(10).contentShape(Rectangle())
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(chosen == s.id ? Color.accentColor : Color(nsColor: Theme.controlBorder)))
                    }.buttonStyle(.plain)
                }
            }
            if chosen == "redis" && laravel { Toggle("Also use it for Laravel's cache, queues and sessions", isOn: $everything).toggleStyle(.checkbox) }
            VStack(alignment: .leading, spacing: 4) {
                Text("Written to .env (Devtop keeps a copy of the old file):").help("The last five copies are kept in ~/Library/Application Support/Devtop/env-backups, readable only by you.").font(.caption).foregroundStyle(.secondary)
                Text(service.env(laravel: laravel, bucket: bucket, everything: everything).joined(separator: "\n"))
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8).card()
            }
            if !log.isEmpty { Text(log).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).lineLimit(3) }
            HStack {
                if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color(nsColor: Tone.warning.color)).lineLimit(3) }
                else if let done { Label(done, systemImage: "checkmark.circle.fill").foregroundStyle(Color(nsColor: Tone.good.color)) }
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button(done == nil ? "Cancel" : "Done") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
                if done == nil { Button("Add to Project") { Task { await add() } }.keyboardShortcut(.defaultAction).primaryAction().disabled(working || !Brew.installed) }
            }
            if !Brew.installed { Text("Homebrew is needed to install these.").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(20).frame(width: 520)
        .task { await refresh() }
    }

    private func refresh() async {
        if Demo.on { status = ["redis": "Running on 6379", "meilisearch": "Installed", "minio": "Not installed"]; return }
        let taken = model.takenPorts
        let installed = await Task.detached { Brew.installed ? Set((Brew.services() ?? []).map(\.name)) : [] }.value
        for s in ProjectService.all {
            status[s.id] = taken.contains(s.port) ? "Running on \(s.port)" : installed.contains(s.formula) ? "Installed" : "Not installed"
        }
    }

    private func add() async {
        if Demo.on { done = "Demo mode: nothing was changed."; return }
        let s = service, root = root, laravel = laravel, bucket = bucket, everything = everything
        working = true; problem = nil
        defer { working = false }
        if !model.takenPorts.contains(s.port) {
            log = "Starting \(s.name)…"
            let cmd = "(brew list \(s.formula) >/dev/null 2>&1 || brew install \(s.formula)) && brew services start \(s.formula)"
            if let p = await Task.detached(operation: { HealthCard.shell(cmd, in: NSHomeDirectory()) }).value { problem = "\(s.name) couldn't be started."; log = String(p.suffix(240)); return }
            // Wait for it to listen.
            var up = false
            for _ in 0..<30 where !up {
                try? await Task.sleep(for: .seconds(1))
                up = await Task.detached { ProjectService.listening(s.port) }.value
            }
            if !up { problem = "\(s.name) started but isn't answering on port \(s.port) yet. Try again in a moment."; return }
        }
        if let after = s.afterStart(bucket: bucket) {
            log = "Creating the bucket \(bucket)…"
            if let p = await Task.detached(operation: { HealthCard.shell(after, in: NSHomeDirectory()) }).value { problem = "The bucket couldn't be created."; log = String(p.suffix(240)); return }
        }
        do { try DBTools.applyEnv(root: root, lines: s.env(laravel: laravel, bucket: bucket, everything: everything)) }
        catch { problem = "Couldn't write .env: \(error.localizedDescription)"; return }
        log = ""
        done = "\(s.name) is ready. Restart the project's server to use it."
        model.tick(full: true)
    }
}
