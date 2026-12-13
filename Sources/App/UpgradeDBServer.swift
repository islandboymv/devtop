import AppKit
import Engine
import SwiftUI

/// Moves one of Devtop's own servers to a newer version Homebrew has, on the same port, step by step. The old data is
/// kept so the upgrade can be rolled back; if a step fails the old server comes back as it was.
struct UpgradeDBServerSheet: View {
    let model: Model
    let server: OwnServer
    var users: [String] = [] // projects whose .env names its port
    var done: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var offers: [OwnServers.Offer]?
    @State private var loadFailed = false
    @State private var formula = ""
    @State private var report: DBUpgrade.Report?
    @StateObject private var progress = UpgradeProgress()
    /// Devtop's other servers on the same formula, which `brew upgrade` would move too (the upgrade keeps them on
    /// their version), and whether `brew services` runs that formula itself.
    @State private var sharing: [OwnServer] = []
    @State private var brewService: BrewService?

    private var plan: DBUpgrade.Plan? { offers?.first { $0.formula == formula }.map { DBUpgrade.Plan(server: server, target: $0) } }
    private var blocker: String? { DBUpgrade.blocker(server) }

    var body: some View {
        SheetFrame(title: "Upgrade \(server.name)", symbol: "arrow.up.circle",
                   subtitle: "\(server.type) \(server.version) on port \(server.port). The port stays the same, so projects keep working.") {
            VStack(alignment: .leading, spacing: 12) {
                if let blocker { Notice(symbol: "clock.arrow.circlepath", tone: .warning, title: "Old data still kept", text: blocker) }
                else if let report { outcome(report) }
                else {
                    form
                    if let plan, plan.sameFormula, let note = sameFormulaNote { Notice(symbol: "exclamationmark.triangle", tone: .warning, title: "Homebrew upgrades \(plan.target.formula) for everything using it", text: note) }
                }
                if let plan, blocker == nil { steps(plan) }
            }
        } footer: {
            if let step = progress.step, let plan, report == nil {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(plan.title(step) + "…").foregroundStyle(.secondary).lineLimit(1) }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else { Spacer() }
            if report != nil || blocker != nil { Button("Done") { dismiss(); done() }.primaryAction().keyboardShortcut(.defaultAction) }
            else {
                Button("Cancel") { dismiss() }.secondaryAction().keyboardShortcut(.cancelAction).disabled(progress.working)
                Button(plan?.needsInstall == true ? "Install and Upgrade" : "Upgrade") { upgrade() }
                    .primaryAction().keyboardShortcut(.defaultAction).disabled(plan == nil || progress.working)
            }
        }
        .frame(width: 580)
        .settingsPage()
        .interactiveDismissDisabled(progress.working)
        .task { await load() }
    }

    // MARK: Parts

    private var form: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                Text("Upgrade to").foregroundStyle(.secondary)
                if let list = offers, !list.isEmpty {
                    MenuPicker(options: list.map(\.formula), selection: $formula) { f in
                        let o = list.first { $0.formula == f }!
                        return "\(server.type) \(o.version)" + (o.installed && o.formula != server.formula ? " · installed" : "") + (o.deprecated ? " · old" : "")
                    }.fixedSize()
                } else if offers == nil && !loadFailed {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Asking Homebrew…").foregroundStyle(.secondary) }
                } else { Text(loadFailed ? "Homebrew didn't answer." : "Homebrew has nothing newer than \(server.version).").foregroundStyle(.secondary) }
            }
            if let plan, plan.needsInstall {
                GridRow {
                    Text("First").foregroundStyle(.secondary)
                    Text(plan.command).font(.callout.monospaced()).foregroundStyle(.secondary)
                        .help(plan.sameFormula ? "Homebrew replaces the program; a copy of the version in use now is kept in the server's folder for rolling back" : "Homebrew downloads the program once; this can take a few minutes")
                }
            }
            GridRow {
                Text("Keeps").foregroundStyle(.secondary)
                Text(server.engine == "redis" ? "Its data, copied to a new folder" : "Every database with its users, backed up first").foregroundStyle(.secondary)
                    .help(server.engine == "redis"
                          ? "The data folder is copied while Redis is stopped; the old folder stays as it is"
                          : "Backed up with \(server.version) into Devtop's Backups, restored into a new data folder with owners and grants, and checked table by table and row by row. The old data folder stays as it is"
                            + (server.engine == "postgresql" ? "" : ". While each database is backed up, apps can read it but their writes wait until it's done"))
            }
        }
        .font(.callout)
        .card()
        .disabled(progress.working)
    }

    /// What `brew upgrade` touches besides this server.
    private var sameFormulaNote: String? {
        var parts: [String] = []
        if !sharing.isEmpty {
            parts.append("\(sharing.map(\.name).joined(separator: ", ")) \(sharing.count == 1 ? "uses" : "use") it too: \(sharing.count == 1 ? "it's" : "they're") kept on \(sharing.count == 1 ? "its" : "their") version with a copy of the programs, in \(sharing.count == 1 ? "its" : "their") own folder.")
        }
        if let b = brewService {
            parts.append("Homebrew's own \(b.name) service\(b.running ? ", running now," : "") moves to the new version at its next start, on Homebrew's data folder.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// What will happen, then what is happening: one line per step.
    private func steps(_ plan: DBUpgrade.Plan) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(plan.steps) { step in
                HStack(spacing: 8) {
                    icon(state(step, plan)).frame(width: 16)
                    Text(plan.title(step)).font(.callout)
                    if let d = progress.details[step] { Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                    Spacer(minLength: 0)
                }
                .help(help(step, plan))
            }
        }.card()
    }

    private enum StepState { case waiting, running, done, failed }
    private func state(_ step: DBUpgrade.Step, _ plan: DBUpgrade.Plan) -> StepState {
        if let r = report {
            if r.ok { return .done }
            guard let f = r.failed, let fi = plan.steps.firstIndex(of: f), let i = plan.steps.firstIndex(of: step) else { return .waiting }
            return i < fi ? .done : i == fi ? .failed : .waiting
        }
        guard let now = progress.step, let ni = plan.steps.firstIndex(of: now), let i = plan.steps.firstIndex(of: step) else { return .waiting }
        return i < ni ? .done : i == ni ? .running : .waiting
    }
    @ViewBuilder private func icon(_ s: StepState) -> some View {
        switch s {
        case .waiting: Image(systemName: "circle").foregroundStyle(.tertiary)
        case .running: ProgressView().controlSize(.mini)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: Tone.good.color))
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(Color(nsColor: Tone.critical.color))
        }
    }
    private func help(_ step: DBUpgrade.Step, _ plan: DBUpgrade.Plan) -> String {
        switch step {
        case .install: return plan.command
        case .backup: return "pg_dump or mysqldump of each database, from the version running now"
        case .stop: return "Projects lose their connection until the new version is up"
        case .initialize: return "A new folder beside the old one; the old data isn't touched"
        case .copy: return "The RDB and AOF files, copied while Redis is stopped"
        case .start: return "Same port, so every .env keeps working"
        case .restore: return "Each backup into the new version, roles first"
        case .verify: return plan.redis ? "The key count before and after" : "Every database is there with as many tables, and as many rows in each, as before"
        case .switchOver: return "The server's record and LaunchAgent now use the new version. The old data folder is renamed with its version and kept"
        }
    }

    @ViewBuilder private func outcome(_ r: DBUpgrade.Report) -> some View {
        if r.ok {
            Notice(symbol: "checkmark.circle", tone: .good, title: "\(r.server.type) \(r.server.version) runs on port \(r.server.port)",
                   text: "The \(server.version) data is kept. Roll back or delete it from the card's More menu."
                    + (r.keptOthers.isEmpty ? "" : " \(r.keptOthers.joined(separator: ", ")) stayed on \(server.version) with \(r.keptOthers.count == 1 ? "its" : "their") own copy of the programs."))
                .help(r.server.previous.map { OwnServers.dir(r.server) + "/" + $0.dataFolder } ?? "")
        } else {
            let step = r.failed.flatMap { s in plan.map { $0.title(s) } } ?? "A step"
            let back = r.rollbackProblems.isEmpty ? "\(server.type) \(server.version) is back as it was."
                : "Putting \(server.version) back also had problems:\n" + r.rollbackProblems.joined(separator: "\n")
            Notice(symbol: "exclamationmark.triangle", tone: .critical, title: "\(step) failed", text: (r.error ?? "") + "\n" + back)
                .textSelection(.enabled)
        }
        if !r.checks.isEmpty {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                GridRow {
                    Text(r.server.engine == "redis" ? "" : "Database"); Text(r.server.engine == "redis" ? "Before" : "Tables"); Text(r.server.engine == "redis" ? "" : "Rows"); Text("After")
                }.font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(r.checks) { c in
                    GridRow {
                        Text(c.name).lineLimit(1).truncationMode(.middle)
                        Text("\(c.before)").monospacedDigit()
                        Text(c.rowsBefore.isEmpty ? "" : "\(c.rows)").monospacedDigit()
                        HStack(spacing: 4) {
                            Text(c.after.map(String.init) ?? "–").monospacedDigit()
                            if let a = c.rowsAfter { Text("· \(a.values.reduce(0, +)) rows").monospacedDigit().foregroundStyle(.secondary) }
                            if c.after != nil { Image(systemName: c.matches ? "checkmark" : "exclamationmark.triangle").foregroundStyle(Color(nsColor: (c.matches ? Tone.good : Tone.warning).color)) }
                        }
                    }.font(.callout)
                }
            }
            .help(r.server.engine == "redis" ? "Keys" : "Tables and rows in each database")
            .card()
        }
    }

    // MARK: Logic

    private func load() async {
        guard blocker == nil else { return }
        let s = server
        let (o, others, brew) = await Task.detached { () -> ([String: [OwnServers.Offer]]?, [OwnServer], BrewService?) in
            (OwnServers.offers(), DBUpgrade.sharing(s, among: OwnServers.load()), Brew.installed ? Brew.services()?.first { $0.name == s.formula && $0.status != "none" } : nil)
        }.value
        sharing = others; brewService = brew
        loadFailed = o == nil
        offers = DBUpgrade.newer(o ?? [:], than: server)
        let list = offers ?? []
        formula = (list.first { $0.installed && !$0.deprecated && $0.formula != server.formula } ?? list.first { !$0.deprecated } ?? list.first)?.formula ?? ""
    }

    private func upgrade() {
        guard let plan else { return }
        if Demo.on { report = DBUpgrade.Report(server: server, failed: plan.steps.first, error: "Demo mode: database servers can't be changed."); return }
        let users = DatabaseAnalysis.list(self.users)
        let a = NSAlert()
        a.messageText = "Upgrade \(server.name) to \(plan.target.version)?"
        a.informativeText = "It stops while its data moves to the new version" + (users.isEmpty ? "." : ": \(users) lose their connection until it's back.")
            + (plan.redis ? "" : "\n\nStop anything that writes to it first: changes made after its databases are backed up aren't carried over.")
            + (plan.needsInstall ? "\n\nFirst: \(plan.command)" : "")
            + (plan.sameFormula ? (sameFormulaNote.map { "\n\n" + $0 } ?? "") : "")
            + "\n\nDevtop can't quit until it's done."
        a.addButton(withTitle: plan.needsInstall ? "Install and Upgrade" : "Upgrade"); a.addButton(withTitle: "Cancel")
        guard model.ask(a) else { return }
        progress.start()
        let p = progress
        Task {
            let r = await Task.detached { DBUpgrade.run(plan, runner: LiveUpgradeRunner()) { step, detail in p.update(step, detail) } }.value
            report = r; progress.working = false
            done(); model.tick(full: true)
        }
    }
}

/// The step an upgrade is on, told from the background thread doing it.
final class UpgradeProgress: ObservableObject, @unchecked Sendable {
    @Published var step: DBUpgrade.Step?
    @Published var details: [DBUpgrade.Step: String] = [:]
    @Published var working = false
    func start() { step = nil; details = [:]; working = true }
    func update(_ step: DBUpgrade.Step, _ detail: String?) {
        DispatchQueue.main.async {
            self.step = step
            if let detail { self.details[step] = detail }
        }
    }
}
