import Engine
import SwiftUI

/// The Check tab of a caught email: how much of its HTML and CSS mail apps support, and what they leave out.
struct MailCheckView: View {
    let mail: CaughtMail
    @State private var found: [String: [Int]]?
    @State private var all = false
    /// Platforms left out, by name, remembered.
    @AppStorage("mailCheckOff") private var off = ""
    private var chosen: Set<MailSupport.Platform> {
        let gone = Set(off.split(separator: ",").map(String.init))
        return Set(MailSupport.Platform.allCases.filter { !gone.contains($0.rawValue) })
    }

    var body: some View {
        ScrollView {
            if let found {
                let r = MailSupport.report(found, chosen)
                VStack(alignment: .leading, spacing: Metrics.gap) {
                    summary(r)
                    general
                    problems(r)
                }
                .padding(.bottom, 4)
            }
        }
        .task(id: mail.id) {
            all = false
            let html = mail.html ?? ""
            found = await Task.detached { MailSupport.scan(html) }.value
        }
    }

    private func summary(_ r: MailSupport.Report) -> some View {
        let tone: Tone = r.supported >= 90 ? .good : r.supported >= 70 ? .warning : .critical
        return VStack(alignment: .leading, spacing: 12) {
            // One row when there's room; otherwise the platforms go under the score.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) { score(r, tone); Spacer(minLength: 16); platforms }
                VStack(alignment: .leading, spacing: 10) { score(r, tone); platforms }
            }
            GeometryReader { g in
                HStack(spacing: 2) {
                    bar(r.supported, .good, g.size.width); bar(r.partly, .warning, g.size.width); bar(r.unsupported, .critical, g.size.width)
                }
            }.frame(height: 8).accessibilityHidden(true)
            HStack(spacing: 16) {
                key("Supported", r.supported, .good); key("Partly", r.partly, .warning); key("Not supported", r.unsupported, .critical)
                Spacer(minLength: 8)
                Button { NSWorkspace.shared.open(URL(string: "https://www.caniemail.com")!) } label: { Text("Tests by caniemail.com").font(.caption) }
                    .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                    .help("Each HTML and CSS feature in this email against each mail app: \(r.tests) tests. The results are built into Devtop (\(MailSupport.updated)), so the email never leaves this Mac.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).card()
    }
    private func score(_ r: MailSupport.Report, _ tone: Tone) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(Self.percent(r.supported)).font(.system(size: 30, weight: .semibold)).monospacedDigit().foregroundStyle(Color(nsColor: tone.color))
            Text("supported").foregroundStyle(.secondary)
        }.fixedSize()
    }
    private var platforms: some View {
        HStack(spacing: 6) { ForEach(MailSupport.Platform.allCases, id: \.self) { p in platform(p) } }.fixedSize()
    }
    /// Never "100%" or "0%" unless it is: 99.7 shows as 99.7%.
    static func percent(_ v: Double) -> String {
        v > 0 && v < 100 && (v < 10 || v > 99) ? String(format: "%.1f%%", min(v, 99.9)) : "\(Int(v.rounded()))%"
    }
    private func platform(_ p: MailSupport.Platform) -> some View {
        let on = chosen.contains(p)
        return Button {
            var now = chosen
            if on { now.remove(p) } else { now.insert(p) }
            guard !now.isEmpty else { return } // one always stays, or there'd be nothing to check
            off = MailSupport.Platform.allCases.filter { !now.contains($0) }.map(\.rawValue).joined(separator: ",")
        } label: { Chip(on ? "checkmark" : "", p.rawValue, on ? .info : .neutral) }
            .buttonStyle(.plain).help(on ? "Leave out mail apps on \(p.rawValue)" : "Include mail apps on \(p.rawValue)")
            .accessibilityLabel(p.rawValue).accessibilityAddTraits(on ? .isSelected : [])
    }
    @ViewBuilder private func bar(_ share: Double, _ tone: Tone, _ width: CGFloat) -> some View {
        if share > 0 { Capsule().fill(Color(nsColor: tone.color)).frame(width: max(4, (width - 4) * share / 100)) }
    }
    private func key(_ name: String, _ share: Double, _ tone: Tone) -> some View {
        HStack(spacing: 5) {
            Circle().fill(Color(nsColor: tone.color)).frame(width: 7, height: 7)
            Text("\(name) \(Self.percent(share))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    /// What goes wrong in any mail app: links to this Mac, missing alt text, no plain-text version.
    @ViewBuilder private var general: some View {
        let list = MailChecks.check(mail)
        if !list.isEmpty {
            SectionCard("In every mail app", detail: "\(list.count)") {
                VStack(spacing: 0) {
                    ForEach(list, id: \.self) { p in
                        HoverRow(last: p == list.last) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(nsColor: Tone.warning.color)).frame(width: 18)
                            Text(p).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }

    private func problems(_ r: MailSupport.Report) -> some View {
        let list = r.problems, shown = Array(list.prefix(all ? list.count : 8))
        return SectionCard("Not supported everywhere", detail: list.isEmpty ? nil : "\(list.count) of \(r.findings.count) features") {
            if list.isEmpty {
                Label("Every mail app tested shows all of it", systemImage: "checkmark.circle").foregroundStyle(Color(nsColor: Tone.good.color)).padding(Metrics.cardPadding)
            } else {
                VStack(spacing: 0) {
                    ForEach(shown) { f in row(f, last: f.id == shown.last?.id && list.count <= 8) }
                    if list.count > 8 { ShowAllButton(count: list.count, expanded: all) { all.toggle() } }
                }
            }
        }
        .help("The most widely broken first. Not all of it needs fixing: a feature an app ignores is fine when the email still reads well without it.")
    }
    private func row(_ f: MailSupport.Finding, last: Bool) -> some View {
        HoverRow(last: last) {
            Image(systemName: f.none > 0 ? "xmark.circle.fill" : "circle.lefthalf.filled").foregroundStyle(Color(nsColor: (f.none > 0 ? Tone.critical : .warning).color)).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(f.title).fontWeight(.medium).lineLimit(1)
                if f.none > 0 { Text("Not in \(f.missingIn)").font(.caption).foregroundStyle(.secondary).lineLimit(1).help("Not in \(f.missingIn)") }
                if f.partial > 0 { Text("Partly in \(f.partialIn)").font(.caption).foregroundStyle(.secondary).lineLimit(1).help("Partly in \(f.partialIn)") }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text((f.lines.count == 1 ? "Line " : "Lines ") + f.lines.prefix(3).map(String.init).joined(separator: ", ") + (f.lines.count > 3 ? " +\(f.lines.count - 3)" : ""))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit().help("Lines of the email's HTML: " + f.lines.map(String.init).joined(separator: ", "))
            SquareIconButton("arrow.up.right", "Details and workarounds on caniemail.com") { NSWorkspace.shared.open(f.url) }.controlSize(.small)
        }
    }
}
