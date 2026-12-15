import AppKit
import Engine
import SwiftUI

/// A small card at the top of Overview after the welcome: five first things to do, each ticked off from what Devtop
/// sees (a saved project, one of them running, a local domain, a caught email, a connected agent). A tick stays once
/// earned. The card hides itself when everything is done or when it is closed, and only people who went through the
/// welcome ever see it. Items for a feature that is switched off are left out.
/// Demo: `-demoGettingStarted YES` shows it on demo data without reading or saving the real settings.
enum GettingStarted {
    /// Set by the welcome when it ends.
    static let key = "gettingStarted"
    static let doneKey = "gettingStartedDone", hiddenKey = "gettingStartedHidden"
    static var demo: Bool { Demo.on && UserDefaults.standard.bool(forKey: "demoGettingStarted") }
}

struct GettingStartedCard: View {
    let model: Model
    @ObservedObject var stacks: StackStore
    @ObservedObject var digests: DigestStore
    @ObservedObject var domains: LocalDomainsStore
    @ObservedObject var mail: MailStore
    @ObservedObject var links = AgentLinks.shared
    @ObservedObject var modules: ModuleStore
    @AppStorage(GettingStarted.key) private var welcomed = false
    @AppStorage(GettingStarted.doneKey) private var savedDone = ""
    @AppStorage(GettingStarted.hiddenKey) private var savedHidden = false
    // Demo copies keep their ticks to themselves.
    @State private var demoDone: Set<String> = []
    @State private var demoHidden = false

    struct Item: Identifiable { let id: String, symbol: String, title: String, text: String, button: String, screen: Section, done: Bool }

    private var items: [Item] {
        let saved = Set(stacks.stacks.map(\.root))
        let running = digests.digest.servers.contains { $0.proc.projectRoot.map(saved.contains) ?? false }
        var out = [
            Item(id: "add", symbol: "plus", title: "Add a project", text: "Projects › Add Project works out its parts and ports.",
                 button: "Add", screen: .projects, done: !stacks.stacks.isEmpty),
            Item(id: "start", symbol: "play.fill", title: "Start it", text: "Every part comes up on its own port, with one log.",
                 button: "Show", screen: .projects, done: running),
        ]
        if modules.isOn(.domains) {
            out.append(Item(id: "domain", symbol: "lock.fill", title: "Give it a .test address", text: "With HTTPS your browser trusts.",
                            button: "Show", screen: .domains, done: !domains.routes.isEmpty))
        }
        if modules.isOn(.mail) {
            out.append(Item(id: "mail", symbol: "envelope.fill", title: "Catch an email", text: "Point the project's mail settings at Devtop.",
                            button: "Show", screen: .mail, done: !mail.mails.isEmpty))
        }
        out.append(Item(id: "agent", symbol: "terminal.fill", title: "Connect a coding agent", text: "With MCP, so it runs projects the way you set them up.",
                        button: "Show", screen: .agents, done: links.rows.contains { $0.state == .connected }))
        let earned = done
        return out.map { i in Item(id: i.id, symbol: i.symbol, title: i.title, text: i.text, button: i.button, screen: i.screen, done: i.done || earned.contains(i.id)) }
    }
    private var done: Set<String> { GettingStarted.demo ? demoDone : Set(savedDone.split(separator: ",").map(String.init)) }
    private var hidden: Bool { GettingStarted.demo ? demoHidden : savedHidden }
    private var shown: Bool { (GettingStarted.demo || welcomed && !Demo.on) && !hidden }

    var body: some View {
        let list = shown ? items : []
        let count = list.filter(\.done).count
        Group {
            if !list.isEmpty && count < list.count {
                SectionCard(title: "Getting started", detail: "\(count) of \(list.count)") {
                    IconButton("xmark", "Hide Getting Started") { withAnimation(Motion.content) { hide() } }
                } content: {
                    VStack(spacing: 0) {
                        ForEach(list.indices, id: \.self) { i in row(list[i], last: i == list.count - 1) }
                    }
                }
                .transition(.opacity)
            }
        }
        .onAppear { links.refresh() }
        .onChange(of: list.filter(\.done).map(\.id)) { _, ids in remember(ids) }
    }

    private func row(_ item: Item, last: Bool) -> some View {
        HoverRow(last: last) {
            Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16)).foregroundStyle(item.done ? Color(nsColor: Tone.good.color) : Color.secondary.opacity(0.6))
                .accessibilityLabel(item.done ? "Done" : "Not done yet")
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).foregroundStyle(item.done ? .secondary : .primary)
                Text(item.text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if !item.done {
                Button(item.button) { model.show(item.screen) }.secondaryAction().controlSize(.small)
                    .accessibilityLabel("\(item.title): open \(item.screen.rawValue)")
            }
        }
    }

    /// Ticks stay once earned, so stopping the project later doesn't untick "Start it".
    private func remember(_ ids: [String]) {
        let all = done.union(ids)
        guard all != done else { return }
        if GettingStarted.demo { demoDone = all } else { savedDone = all.sorted().joined(separator: ",") }
    }
    private func hide() { if GettingStarted.demo { demoHidden = true } else { savedHidden = true } }
}
