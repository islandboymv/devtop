import AppKit
import Engine
import SwiftUI

/// "Share Secrets…": chosen .env settings into one passphrase-encrypted file (.env.devtop.enc) a teammate can import.
/// Values never appear on screen, only their last characters.
struct ShareSecretsSheet: View {
    let root: String
    @State private var entries: [EnvSecrets.Entry] = []
    @State private var chosen = Set<String>()
    @State private var loaded = false
    @State private var passphrase = ""
    @State private var again = ""
    @State private var working = false
    @State private var saved: String?
    @State private var problem: String?
    @State private var suggestion: String?
    @Environment(\.dismiss) private var dismiss

    private var mismatch: Bool { !again.isEmpty && again != passphrase }
    /// Why the passphrase won't do yet (shown once something is typed).
    private var weakness: String? { passphrase.isEmpty ? nil : EnvSecrets.passphraseProblem(passphrase) }
    private var ready: Bool { !chosen.isEmpty && EnvSecrets.passphraseProblem(passphrase) == nil && passphrase == again && !working }

    var body: some View {
        SheetFrame(title: "Share Secrets", symbol: "lock.doc",
                   subtitle: "Encrypts the settings you tick into \(EnvSecrets.teamFile). Send the passphrase separately.") {
            VStack(alignment: .leading, spacing: 14) {
                if !loaded { ProgressView().controlSize(.small) }
                else if entries.isEmpty {
                    Empty(title: "No .env yet", icon: "doc.badge.ellipsis", text: "There are no settings in this project's .env files to share.").frame(height: 160)
                } else {
                    VStack(spacing: 0) {
                        HStack {
                            Text("\(chosen.count) of \(entries.count) ticked").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button(chosen.count == entries.count ? "Untick All" : "Tick All") {
                                chosen = chosen.count == entries.count ? [] : Set(entries.map(\.id))
                            }.buttonStyle(.link).font(.caption)
                        }
                        .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 8)
                        RowDivider()
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(entries.enumerated()), id: \.element.id) { i, e in
                                    HoverRow(selected: chosen.contains(e.id), last: i == entries.count - 1, action: { toggle(e.id) }) {
                                        Toggle("", isOn: Binding(get: { chosen.contains(e.id) }, set: { _ in toggle(e.id) })).toggleStyle(.checkbox).labelsHidden()
                                        Text(e.key).font(.callout.monospaced()).lineLimit(1)
                                        if !e.folder.isEmpty { Text(e.folder).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                        Spacer(minLength: 8)
                                        Text(EnvSecrets.mask(e.value)).font(.callout.monospaced()).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .frame(height: 240)
                    }
                    .contentPanel(cornerRadius: 10)
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                        GridRow {
                            Text("Passphrase").foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                SecureInput("\(EnvSecrets.minimumPassphrase) characters or more", text: $passphrase).frame(width: 300)
                                    .help("Anyone with the file and this passphrase can read the values. Share it another way than the file, such as in person or a password manager.")
                                Button("Suggest") { suggest() }.secondaryAction().controlSize(.small).fixedSize()
                                    .help("Make up a strong random passphrase and fill it in")
                            }
                        }
                        if let suggestion {
                            GridRow {
                                Text("Suggested").foregroundStyle(.secondary)
                                HStack(spacing: 8) {
                                    Text(suggestion).font(.callout.monospaced()).textSelection(.enabled)
                                    Button("Copy") {
                                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(suggestion, forType: .string)
                                    }.secondaryAction().controlSize(.small).fixedSize().help("Copy it, to keep in your password manager and send to your teammate another way than the file")
                                }
                            }
                        }
                        GridRow {
                            Text("Again").foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                SecureInput("Type it again", text: $again, onSubmit: { if ready { save(to: nil) } }).frame(width: 300)
                                if mismatch { Text("Doesn't match").font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)) }
                            }
                        }
                        if let weakness {
                            GridRow {
                                Color.clear.frame(width: 1, height: 1)
                                Text(weakness).font(.caption).foregroundStyle(Color(nsColor: Tone.warning.color))
                            }
                        }
                    }
                    .disabled(working)
                }
                if let saved {
                    Notice(symbol: "checkmark.circle.fill", tone: .good, title: "Saved \((saved as NSString).lastPathComponent)",
                           text: "\(chosen.count) \(chosen.count == 1 ? "setting" : "settings"), encrypted. Safe to commit or send.") {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: saved)]) }
                    }
                }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Color(nsColor: Tone.critical.color)) }
            }
        } footer: {
            Button(saved == nil ? "Cancel" : "Done") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction().disabled(working)
            Button("Save As…") { chooseAndSave() }.secondaryAction().disabled(!ready)
                .help("Save the encrypted file somewhere else, to send it")
            Button(working ? "Encrypting…" : "Save") { save(to: nil) }.primaryAction().keyboardShortcut(.defaultAction).disabled(!ready)
                .help("Save as \(EnvSecrets.teamFile) in the project folder, ready to commit")
        }
        .frame(width: 620)
        .interactiveDismissDisabled(working)
        .task {
            let r = root
            let list = Demo.on ? Self.demo : await Task.detached { EnvSecrets.shareable(r) }.value
            entries = list.map(\.entry); chosen = Set(list.filter(\.suggested).map(\.entry.id)); loaded = true
        }
    }

    static let demo: [(entry: EnvSecrets.Entry, suggested: Bool)] = [
        (.init(key: "APP_NAME", value: "shop"), false),
        (.init(key: "STRIPE_SECRET", value: "sk_test_made_up_value_1a2b"), true),
        (.init(key: "MAIL_PASSWORD", value: "made-up-pass"), true),
        (.init(folder: "apps/api", key: "JWT_SECRET", value: "made_up_jwt_secret_9f3c"), true),
    ]

    private func toggle(_ id: String) { if chosen.contains(id) { chosen.remove(id) } else { chosen.insert(id) } }

    private func suggest() {
        let s = EnvSecrets.suggestPassphrase()
        suggestion = s; passphrase = s; again = s
    }

    private func chooseAndSave() {
        let p = NSSavePanel()
        p.nameFieldStringValue = EnvSecrets.teamFile
        p.showsHiddenFiles = true
        p.directoryURL = URL(fileURLWithPath: root)
        p.canCreateDirectories = true
        guard p.runModal() == .OK, let url = p.url else { return } // the panel itself asks before replacing a file
        save(to: url.path)
    }

    private func save(to path: String?) {
        guard ready else { return }
        guard !Demo.on else { problem = "Demo mode: nothing is changed."; return }
        let target = path ?? root + "/" + EnvSecrets.teamFile
        if path == nil, FileManager.default.fileExists(atPath: target) {
            let a = NSAlert()
            a.messageText = "Replace \(EnvSecrets.teamFile)?"
            a.informativeText = "The project already has one. Its settings are replaced by the \(chosen.count) ticked here, and anyone importing it needs the new passphrase."
            a.addButton(withTitle: "Replace"); a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        let pick = entries.filter { chosen.contains($0.id) }, pass = passphrase
        working = true; problem = nil; saved = nil
        Task {
            let err = await Task.detached { () -> String? in
                do { try EnvSecrets.seal(pick, passphrase: pass).write(toFile: target, atomically: true, encoding: .utf8); return nil }
                catch { return error.localizedDescription }
            }.value
            working = false
            if let err { problem = "Couldn't save: \(err)" } else { saved = target; passphrase = ""; again = ""; suggestion = nil }
        }
    }
}

/// "Import Secrets…": opens a team secrets file with its passphrase and shows what it would add or change before
/// anything is written. Settings .env already has a value for stay as they are unless ticked.
struct ImportSecretsSheet: View {
    let root: String
    @State var file: String?
    @State private var passphrase = ""
    @State private var plan: [EnvSecrets.Change]?
    @State private var chosen = Set<String>()
    @State private var working = false
    @State private var written = false
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    private var writable: [EnvSecrets.Change] { (plan ?? []).filter { $0.writable && chosen.contains($0.id) } }

    var body: some View {
        SheetFrame(title: "Import Secrets", symbol: "lock.open",
                   subtitle: plan == nil ? "Fills missing .env settings from a team secrets file." : nil) {
            VStack(alignment: .leading, spacing: 14) {
                if let plan {
                    list(plan)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                        GridRow {
                            Text("File").foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                Text(file.map { ($0 as NSString).lastPathComponent } ?? "None chosen").font(.callout.monospaced())
                                    .foregroundStyle(file == nil ? .secondary : .primary).lineLimit(1).truncationMode(.middle).help(file ?? "")
                                Button("Choose…") { choose() }.secondaryAction().controlSize(.small)
                            }
                        }
                        GridRow {
                            Text("Passphrase").foregroundStyle(.secondary)
                            SecureInput("From whoever shared it", text: $passphrase, onSubmit: unlock).frame(width: 300)
                        }
                    }
                }
                if written {
                    Notice(symbol: "checkmark.circle.fill", tone: .good, title: "Written to .env",
                           text: "A copy of the old file is kept in Devtop's folder, not in the project.") {
                        Button("Show Copies") { NSWorkspace.shared.open(URL(fileURLWithPath: EnvSecrets.backupFolder)) }
                    }
                }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Color(nsColor: Tone.critical.color)) }
            }
        } footer: {
            Button(written ? "Done" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction().disabled(working)
            if plan == nil {
                Button(working ? "Opening…" : "Open") { unlock() }.primaryAction().keyboardShortcut(.defaultAction)
                    .disabled(working || file == nil || passphrase.isEmpty)
            } else if !written {
                Button("Write \(writable.count) to .env") { write() }.primaryAction().keyboardShortcut(.defaultAction)
                    .disabled(writable.isEmpty || working)
                    .help("Adds the ticked settings; every other line of .env stays as it is")
            }
        }
        .frame(width: 620)
        .interactiveDismissDisabled(working)
    }

    private func list(_ plan: [EnvSecrets.Change]) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(plan.filter { $0.kind == .add }.count) new · \(plan.filter { $0.kind == .replace }.count) different · \(plan.filter { $0.kind == .same }.count) the same")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 8)
            RowDivider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(plan.enumerated()), id: \.element.id) { i, c in
                        HoverRow(selected: chosen.contains(c.id), last: i == plan.count - 1, action: c.writable && !written ? { toggle(c.id) } : nil) {
                            Toggle("", isOn: Binding(get: { chosen.contains(c.id) }, set: { _ in toggle(c.id) })).toggleStyle(.checkbox).labelsHidden()
                                .disabled(!c.writable || written)
                            Text(c.entry.key).font(.callout.monospaced()).lineLimit(1)
                            if !c.entry.folder.isEmpty { Text(c.entry.folder).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            Spacer(minLength: 8)
                            Text(EnvSecrets.mask(c.entry.value)).font(.callout.monospaced()).foregroundStyle(.secondary)
                                .help(c.current.map { "Now: \(EnvSecrets.mask($0)) · From the file: \(EnvSecrets.mask(c.entry.value))" } ?? "Not in .env yet")
                            tag(c.kind)
                        }
                    }
                }
            }
            .frame(height: 260)
        }
        .contentPanel(cornerRadius: 10)
    }

    @ViewBuilder private func tag(_ k: EnvSecrets.Change.Kind) -> some View {
        switch k {
        case .add: StatusTag("New", .good).help("Missing or empty in .env")
        case .replace: StatusTag("Different", .warning).help(".env has another value. Tick it to replace yours")
        case .same: StatusTag("Same", .neutral).help(".env already has this value")
        case .noFolder: StatusTag("No folder", .neutral).help("This project has no such folder, so it's skipped")
        case .unwritable: StatusTag("Can't write", .warning).help("Its value holds a line or page separator a .env line can't hold, so it's skipped")
        }
    }

    private func toggle(_ id: String) { if chosen.contains(id) { chosen.remove(id) } else { chosen.insert(id) } }

    private func choose() {
        let p = NSOpenPanel(); p.canChooseDirectories = false; p.allowsMultipleSelection = false; p.showsHiddenFiles = true
        p.directoryURL = URL(fileURLWithPath: root)
        if p.runModal() == .OK, let url = p.url { file = url.path; problem = nil }
    }

    private func unlock() {
        guard let file, !passphrase.isEmpty, !working else { return }
        if Demo.on { problem = "Demo mode: nothing is changed."; return }
        working = true; problem = nil
        let pass = passphrase, r = root
        Task {
            let result = await Task.detached { () -> Result<[EnvSecrets.Change], Error> in
                do {
                    let text = try String(contentsOfFile: file, encoding: .utf8)
                    return .success(EnvSecrets.plan(r, try EnvSecrets.open(text, passphrase: pass)))
                } catch { return .failure(error) }
            }.value
            working = false
            switch result {
            case .success(let p): plan = p; chosen = Set(p.filter(\.preselected).map(\.id)); passphrase = ""
            case .failure(let e): problem = e.localizedDescription
            }
        }
    }

    private func write() {
        let pick = writable, r = root
        working = true; problem = nil
        Task {
            let err = await Task.detached { () -> String? in
                do { try EnvSecrets.apply(r, pick); return nil } catch { return error.localizedDescription }
            }.value
            working = false
            if let err { problem = "Couldn't write .env: \(err)" } else { written = true }
        }
    }
}
