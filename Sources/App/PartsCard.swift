import AppKit
import Engine
import SwiftUI

/// A project made of several apps, one row each: its framework, the ports it answers on and their domains,
/// the database its settings name and where its mail goes.
struct PartsCard: View {
    let root: String
    let servers: [Server]
    let model: Model
    @State private var parts: [ProjectPart] = []
    @State private var note: String?

    var body: some View {
        // A VStack is there even when empty, so the task below runs and loads the parts.
        // Sits right under the stack with no spacing of its own, so a one-app project leaves no gap.
        VStack(spacing: 0) {
            if parts.count > 1 {
                SectionCard("Parts", detail: "\(parts.count) apps in one project") {
                    VStack(spacing: 0) {
                        ForEach(Array(parts.enumerated()), id: \.element.id) { i, p in
                            row(p).padding(.horizontal, Metrics.cardPadding).padding(.vertical, Metrics.rowPadding + 3)
                            if i < parts.count - 1 { RowDivider() }
                        }
                        if let note { Text(note).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Metrics.cardPadding).padding(.bottom, 10) }
                    }
                }
            }
        }
        .padding(.top, parts.count > 1 ? Metrics.section : 0)
        .task(id: root) { await load() }
    }

    private func load() async {
        let r = root
        parts = Demo.on ? [] : await Task.detached { ProjectPart.read(r) }.value
    }
    private func dir(_ p: ProjectPart) -> String { p.folder.isEmpty ? root : root + "/" + p.folder }

    /// The servers whose process runs inside this part's folder (the deepest part that holds it).
    private func ports(_ p: ProjectPart) -> [UInt16] {
        let d = dir(p)
        return Array(Set(servers.filter { s in
            let cwd = s.proc.cwd
            guard cwd == d || cwd.hasPrefix(d + "/") else { return false }
            return !parts.contains { o in o.folder.count > p.folder.count && (cwd == dir(o) || cwd.hasPrefix(dir(o) + "/")) }
        }.map(\.port))).sorted()
    }

    private func row(_ p: ProjectPart) -> some View {
        let fw = Frameworks.project(dir(p))
        let ports = ports(p)
        let routes = Module.domains.isOn ? model.localDomains.routes(for: root).filter { r in r.enabled && ports.contains { URL(string: r.target)?.port == Int($0) } } : []
        return HStack(alignment: .top, spacing: 12) {
            Group {
                if let l = fw?.logo.flatMap({ Icons.logoTile($0, side: 28) }) { Image(nsImage: l).resizable().interpolation(.high) }
                else { Image(systemName: "folder").foregroundStyle(.secondary) }
            }.frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(p.folder.isEmpty ? "Root" : p.name).fontWeight(.semibold).lineLimit(1)
                    if let fw { Text(fw.name).foregroundStyle(.secondary) }
                    Spacer(minLength: 8)
                    if ports.isEmpty { StatusTag("Not running", .neutral) }
                    ForEach(ports, id: \.self) { PortTag(port: $0) }
                }
                HStack(spacing: 6) {
                    ForEach(routes) { r in Chip(r.secure ? "lock.fill" : "link", r.sampleHost, .info, help: model.localDomains.url(r)) }
                    ForEach(p.databases, id: \.self) { d in
                        Chip(d.engine == "redis" ? "bolt.horizontal" : "cylinder", [Self.engine(d.engine), d.database].compactMap { $0 }.joined(separator: " · "), .neutral)
                    }
                    if let m = p.mail { mailChip(m) }
                }
                if let m = p.mail, !m.sendsTo(port: MailStore.port), m.mailer == "smtp" || m.mailer == "log" {
                    Button("Send Its Mail to Devtop") { sendMail(p) }.buttonStyle(.link).font(.caption)
                        .help("Writes MAIL_HOST=127.0.0.1 and MAIL_PORT=\(MailStore.port) into \(p.folder.isEmpty ? "" : p.folder + "/").env, keeping a copy of the old file")
                }
            }
        }
    }

    private func mailChip(_ m: MailSetting) -> some View {
        let devtop = m.sendsTo(port: MailStore.port)
        let text = devtop ? "Mail to Devtop" : m.mailer == "smtp" ? "Mail to \(m.host ?? "localhost"):\(m.port.map(String.init) ?? "25")"
            : m.mailer == "log" ? "Mail written to the log" : m.mailer == "array" ? "Mail kept in memory" : "Mail via \(m.mailer)"
        return Chip("envelope", text, devtop ? .good : .neutral)
    }
    static func engine(_ e: String) -> String {
        ["postgresql": "PostgreSQL", "mysql": "MySQL", "mariadb": "MariaDB", "redis": "Redis", "mongodb": "MongoDB"][e] ?? e.capitalized
    }
    private func sendMail(_ p: ProjectPart) {
        let d = dir(p)
        // Other apps: the settings they already read, in the env file that wins (.env.local before .env…).
        guard FileManager.default.fileExists(atPath: d + "/artisan") else {
            note = DevtopTools.sendAppMailToDevtop(root: root, folder: d, name: p.name).message
            Task { await load() }
            return
        }
        do {
            try DBTools.applyEnv(root: root, lines: MailStore.envLines(laravel: true, folder: d), folder: d)
            note = "\(p.name) now sends its mail to Devtop's inbox. Restart it to pick that up; Devtop kept a copy of the old .env."
            Task { await load() }
        } catch { note = "Couldn't write \(p.name)'s .env: \(error.localizedDescription)" }
    }
}
