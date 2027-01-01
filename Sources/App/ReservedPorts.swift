import AppKit
import Engine
import SwiftUI

/// Devtop's own port list: taking one over from a PORTS.md, and changing what is reserved.
@MainActor enum PortListFlow {
    /// What an import would bring, to say before it happens.
    static func read(_ path: String, stacks: [Stack]) -> PortBook? {
        (try? String(contentsOfFile: path, encoding: .utf8)).map { PortBook(importing: PortRegistry(markdown: $0), stacks: stacks) }
    }
    /// Puts the file's ports into Devtop's list and keeps the list here from now on. The file itself isn't changed.
    static func takeOver(_ book: PortBook, model: Model) -> [PortBook.Conflict] {
        guard !Demo.on else { return [] }
        let result = PortBookFile.merge(book)
        UserDefaults.standard.set(PortBookFile.own, forKey: "portsRegistry")
        model.portsChanged()
        return result.conflicts
    }
    static func save(_ p: ReservedPort, replacing old: ReservedPort?, model: Model) {
        guard !Demo.on else { return }
        PortBookFile.update { b in
            if let old { b.reserved.removeAll { $0 == old } }
            b.reserved.append(p)
        }
        model.portsChanged()
    }
    static func release(_ p: ReservedPort, model: Model) {
        guard !Demo.on else { return }
        PortBookFile.update { $0.reserved.removeAll { $0 == p } }
        model.portsChanged()
    }
}

/// Keep Devtop's list in place of a PORTS.md: what comes across, then one button.
struct TakeOverPortsSheet: View {
    let path: String, model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var book: PortBook?
    @State private var conflicts: [PortBook.Conflict] = []
    @State private var showingConflicts = false
    var body: some View {
        SheetFrame(title: "Keep the Port List in Devtop", symbol: "checklist",
                   subtitle: "One list for your projects and everything else that has a port. Devtop gives out new ports from it, and so do the agents you connected.") {
            VStack(spacing: 0) {
                let b = book ?? PortBook(), saved = Set(model.stacks.stacks.flatMap { $0.parts.flatMap(\.ports) })
                line("folder", "Ports of your projects", saved.count, "already here")
                RowDivider()
                line("checklist", "Other ports in the file", b.reserved.filter { !saved.contains($0.port) }.count, "databases, tools, test servers")
                RowDivider()
                line("lock", "Never to be moved", b.reserved.filter(\.isLocked).count, "under headings that say frozen or fixed")
                RowDivider()
                line("arrow.left.and.right", "Ranges for new ports", b.ranges.count, b.ranges.isEmpty ? "Devtop's own are used" : "")
            }.contentPanel(cornerRadius: 10)
            Text("\((path as NSString).abbreviatingWithTildeInPath) isn't changed. Devtop stops reading it, so you can keep it as a copy or remove it.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } footer: {
            Button("Cancel") { dismiss() }.secondaryAction().keyboardShortcut(.cancelAction)
            Button("Keep It in Devtop") {
                guard let book else { return }
                conflicts = PortListFlow.takeOver(book, model: model)
                if conflicts.isEmpty { dismiss() } else { showingConflicts = true }
            }
            .primaryAction().keyboardShortcut(.defaultAction).disabled(book == nil)
        }
        .frame(width: 480)
        .onAppear { book = PortListFlow.read(path, stacks: model.stacks.stacks) }
        .alert("Existing port reservations kept", isPresented: $showingConflicts) {
            Button("OK") { dismiss() }
        } message: {
            Text(conflicts.map(\.message).joined(separator: "\n"))
        }
    }
    private func line(_ symbol: String, _ title: String, _ n: Int, _ note: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18)
            Text(title)
            Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 8)
            Text("\(n)").monospacedDigit().fontWeight(.medium)
        }.padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding - 2)
    }
}

/// Reserve a port, or change one that is.
struct ReservedPortSheet: View {
    let entry: ReservedPort?
    /// What a new reservation starts from.
    var start: ReservedPort? = nil
    let model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var port = ""
    @State private var owner = ""
    @State private var note = ""
    @State private var locked = false
    @State private var shared = false
    private var number: UInt16? { UInt16(port.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil } }
    private var clash: String? {
        guard let n = number, n != entry?.port else { return nil }
        return model.registry?.owner(n)
    }
    var body: some View {
        SheetFrame(title: entry == nil ? "Reserve a Port" : "Port \(entry!.port)", symbol: "tag",
                   subtitle: "For something Devtop doesn't start itself: a database, a container, a test server. It is never given to another project.") {
            VStack(alignment: .leading, spacing: 10) {
                field("Port") { TextField("8150", text: $port).inputField().frame(width: 110) }
                field("Belongs to") { TextField("shop, or MySQL", text: $owner).inputField() }
                field("What runs there") { TextField("Optional, such as test server", text: $note).inputField() }
                field("") {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Shared by every project", isOn: $shared).help("No project is warned for using it, and none can have it as its own")
                        Toggle("Never move it", isOn: $locked).help("The port is written down somewhere else, such as a sign-in provider's redirect address")
                    }
                }
                if let clash { Text(verbatim: ":\(port) is \(clash)'s already.").font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)) }
            }
        } footer: {
            if let entry {
                Button("Release") { PortListFlow.release(entry, model: model); dismiss() }.destructiveAction().help("Give the port back, so it can be used for something new")
                Spacer()
            }
            Button("Cancel") { dismiss() }.secondaryAction().keyboardShortcut(.cancelAction)
            Button("Save") {
                guard let n = number else { return }
                let who = owner.trimmingCharacters(in: .whitespaces)
                let names = shared ? [] : who == entry?.owner && !(entry?.projects ?? []).isEmpty ? entry!.projects : [who]
                PortListFlow.save(ReservedPort(port: n, owner: who, projects: names, note: note.trimmingCharacters(in: .whitespaces), group: entry?.group, locked: locked), replacing: entry, model: model)
                dismiss()
            }.primaryAction().keyboardShortcut(.defaultAction).disabled(number == nil || clash != nil || owner.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .frame(width: 460)
        .onAppear {
            guard let e = entry ?? start else { return }
            port = String(e.port); owner = e.owner; note = e.note; locked = e.isLocked; shared = e.projects.isEmpty
        }
    }
    private func field<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).foregroundStyle(.secondary).frame(width: 110, alignment: .trailing)
            c()
            Spacer(minLength: 0)
        }
    }
}
