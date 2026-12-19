import AppKit
import Engine
import SwiftUI
import WebKit

/// Mail a project sends while it's being built: caught on 127.0.0.1, kept as .eml files, never sent on.
@MainActor final class MailStore: ObservableObject {
    static let port: UInt16 = 8135
    static var folder: String { NSHomeDirectory() + "/Library/Application Support/Devtop/Mail" }
    @Published var mails: [CaughtMail] = []
    @Published var problem: String?
    @Published var unread: Set<String> = []
    private var catcher: MailCatcher?
    var running: Bool { catcher != nil || (Demo.on && !mails.isEmpty) }

    func start() {
        guard catcher == nil else { return }
        if Demo.on { mails = UserDefaults.standard.bool(forKey: "demoMailEmpty") ? [] : Demo.mails; unread = [mails.first?.id ?? ""]; return }
        load()
        let c = MailCatcher(port: Self.port)
        c.received = { [weak self] raw, to, clientPort in
            // Which process sent it: the one holding the client's end of the connection.
            let pid = clientPort.flatMap { Self.sender(port: $0) }
            let folder = pid.flatMap { Self.cwd($0) }
            Task { @MainActor in self?.save(raw, to: to, pid: pid, cwd: folder) }
        }
        c.failed = { [weak self] e in
            // Who has the port, in words, rather than the system's error code.
            Task { @MainActor in
                let who = Delegate.current?.model.live.snapshot?.procs.first { p in p.listeners.contains { $0.port == Self.port } }
                self?.problem = "Port \(Self.port) is in use\(who.map { " by \($0.project ?? $0.label) (PID \($0.key.pid))" } ?? ""), so mail can't be caught here. Quit it and open Mail again."
                self?.catcher = nil
            }
        }
        do { try c.start(); catcher = c; problem = nil } catch { problem = "Mail can't be caught on port \(Self.port): \(error.localizedDescription)" }
    }
    func stop() { catcher?.stop(); catcher = nil }

    /// The process on this Mac whose connection uses this local port.
    nonisolated static func sender(port: UInt16) -> Int32? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        p.arguments = ["-nP", "-iTCP@127.0.0.1:\(port)", "-sTCP:ESTABLISHED", "-Fp"]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        let me = getpid()
        return String(decoding: d, as: UTF8.self).split(separator: "\n").compactMap { $0.hasPrefix("p") ? Int32($0.dropFirst()) : nil }.first { $0 != me }
    }

    nonisolated static func cwd(_ pid: Int32) -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        p.arguments = ["-a", "-p", "\(pid)", "-d", "cwd", "-Fn"]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return String(decoding: d, as: UTF8.self).split(separator: "\n").first { $0.hasPrefix("n") }.map { String($0.dropFirst()) }
    }

    private func save(_ raw: String, to: [String], pid: Int32? = nil, cwd: String? = nil) {
        var raw = raw
        if let pid, let model = Delegate.current?.model {
            // From the live list, or for a short-lived sender (a one-off artisan command) from its folder.
            let root = model.live.snapshot?.procs.first(where: { $0.pid == pid })?.projectRoot
                ?? cwd.flatMap { cwd in model.stacks.stacks.map(\.root).filter { cwd == $0 || cwd.hasPrefix($0 + "/") }.max { $0.count < $1.count } }
            if let root { raw = "X-Devtop-Project: \(root)\r\n" + raw }
        }
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let id = "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(6))"
        try? raw.write(toFile: "\(Self.folder)/\(id).eml", atomically: true, encoding: .utf8)
        let m = MailParser.parse(raw, id: id, received: Date(), envelopeTo: to)
        mails.insert(m, at: 0); unread.insert(id)
        if mails.count > 500 { for old in mails.suffix(from: 500) { delete(old) } }
        Notifier.mailCaught(m)
    }
    func load() {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(atPath: Self.folder)) ?? []).filter { $0.hasSuffix(".eml") }.sorted(by: >)
        mails = files.prefix(500).compactMap { f in
            let path = Self.folder + "/" + f
            guard let raw = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
            let date = (try? fm.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? Date()
            return MailParser.parse(raw, id: String(f.dropLast(4)), received: date)
        }
    }
    func delete(_ m: CaughtMail) {
        mails.removeAll { $0.id == m.id }; unread.remove(m.id)
        try? FileManager.default.removeItem(atPath: "\(Self.folder)/\(m.id).eml")
    }
    func clear() { for m in mails { delete(m) } }
    func fileURL(_ m: CaughtMail) -> URL { URL(fileURLWithPath: "\(Self.folder)/\(m.id).eml") }

    /// The .env lines that send a project's mail here: Laravel's names, and the common SMTP_ ones.
    /// The lines that send a Laravel app's mail here (connect_mail writes the same); other apps get the settings they
    /// already read, through DevtopTools.sendAppMailToDevtop.
    static func envLines(laravel: Bool, folder: String? = nil) -> [String] {
        DevtopTools.mailLines(laravel: laravel, existing: folder.flatMap { try? String(contentsOfFile: $0 + "/.env", encoding: .utf8) } ?? "")
    }
}

struct MailScreen: View {
    let model: Model
    @ObservedObject var store: MailStore
    /// On a project's page: only that project's mail, without the screen's own heading and margins.
    var only: String? = nil
    @State private var selected: String?
    @AppStorage("mailView") private var showing = Shown.html
    @State private var connecting = false
    @State private var note: String?
    @State private var project = ""
    @State private var phone = false
    @State private var dark = false
    @Environment(\.windowSize) private var windowSize
    @AppStorage("mailListWidth") private var savedListWidth = 330.0
    /// The width you chose, kept narrower on a small window so the reader keeps room.
    private var listWidth: CGFloat { windowSize.width > 0 && windowSize.width < 1100 ? min(savedListWidth, 260) : savedListWidth }
    enum Shown: String, CaseIterable { case html = "HTML", text = "Text", headers = "Headers", source = "Source", check = "Check" }

    var body: some View {
        let q = model.query.lowercased()
        let project = only ?? project
        let list = store.mails.filter { (project.isEmpty || $0.project.map { $0 == project || $0.hasPrefix(project + "/") } ?? false) && (only != nil || q.isEmpty || $0.subject.lowercased().contains(q) || $0.from.lowercased().contains(q) || $0.to.joined().lowercased().contains(q)) }
        VStack(alignment: .leading, spacing: Metrics.inner) {
            if only == nil { header(list) } else if !list.isEmpty { projectHeader(list) }
            if let p = store.problem { Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color(nsColor: Tone.warning.color)) }
            if let only, list.isEmpty {
                ProjectTabEmpty(symbol: "envelope", title: "No mail from \(ProjectName.short(only)) yet",
                                text: store.running ? "Point its mail settings at Devtop and every email it sends shows up here instead of in real inboxes. Nothing leaves your Mac."
                                    : "Devtop isn't catching mail right now. Turn it on in Settings › Mail, then point the project's mail settings at it.") {
                    Button("Send Its Mail Here…") { connecting = true }.primaryAction()
                }
            } else if store.mails.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "envelope.badge").font(.title2).foregroundStyle(Color.accentColor).frame(width: 32)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("No mail yet").font(.title3.weight(.semibold))
                                Text("Point a project's mail settings here and everything it sends lands in this inbox instead of real ones. Nothing leaves your Mac.")
                                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Button("Set Up a Project…") { connecting = true }.primaryAction()
                        }
                        MailSettings()
                    }
                    .padding(Metrics.cardPadding).frame(maxWidth: 760, alignment: .leading).card()
                    .frame(maxWidth: .infinity)
                }
            } else if only != nil {
                // Beside the page's side column there is room for one column: the list, then the open email.
                VStack(alignment: .leading, spacing: Metrics.gap) {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(list) { m in row(m); if m.id != list.last?.id { Divider() } }
                        }
                    }
                    .padding(6).contentPanel(cornerRadius: Metrics.radius).frame(height: min(CGFloat(list.count) * 76 + 12, 250))
                    .tableKeys(list.map(\.id), selection: Binding(get: { selected ?? list.first?.id }, set: { selected = $0 }),
                               open: { id in list.first { $0.id == id }.map { NSWorkspace.shared.open(store.fileURL($0)) } },
                               delete: { id in list.first { $0.id == id }.map { store.delete($0) }; selected = nil })
                    reader(list.first { $0.id == selected } ?? list.first).frame(height: 560)
                }
            } else {
                HStack(alignment: .top, spacing: Metrics.gap) {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(list) { m in row(m); if m.id != list.last?.id { Divider() } }
                        }
                    }
                    .padding(6).contentPanel(cornerRadius: Metrics.radius).frame(width: listWidth)
                    // Drag the list's edge to resize it; the width is remembered.
                    .overlay(alignment: .trailing) { ResizeHandle(width: $savedListWidth, range: 220...520).offset(x: (Metrics.gap + 8) / 2) }
                    // ↑ ↓ move through the mail, Return opens it in Mail, ⌫ deletes it.
                    .tableKeys(list.map(\.id), selection: Binding(get: { selected ?? list.first?.id }, set: { selected = $0 }),
                               open: { id in list.first { $0.id == id }.map { NSWorkspace.shared.open(store.fileURL($0)) } },
                               delete: { id in list.first { $0.id == id }.map { store.delete($0) }; selected = nil })
                    reader(list.first { $0.id == selected } ?? list.first)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(only == nil ? Metrics.page : 0)
        .sheet(isPresented: $connecting) { ConnectMailSheet(model: model, note: $note, preset: only) }
        .onAppear { if Demo.on && UserDefaults.standard.bool(forKey: "demoMailConnect") { connecting = true } }
        .onReceive(NotificationCenter.default.publisher(for: Tour.open)) { n in
            if n.object as? String == "mailConnect" { connecting = true } else if n.object as? String == "close" { connecting = false }
        }
    }

    private func readerViews(_ m: CaughtMail) -> some View {
        let options = Shown.allCases.filter { ($0 != .html && $0 != .check) || m.html != nil }
        return Segments(options: options, selection: Binding(get: { options.contains(showing) ? showing : .text }, set: { showing = $0 }), width: 74) { s, on in
            Text(s.rawValue).font(.callout.weight(on ? .semibold : .regular))
        }
    }
    @ViewBuilder private func readerOptions(_ m: CaughtMail) -> some View {
        if showing == .headers {
            Text("\(m.headers.filter { $0.0.lowercased() != "x-devtop-project" }.count) headers").font(.caption).foregroundStyle(.secondary)
            ActionButton("Copy All", symbol: "doc.on.doc") { Format.copy(MailHeaders(mail: m).plain) }
        }
        if m.html != nil && showing == .html {
            Segments(options: [false, true], selection: $phone, width: 70) { p, on in Label(p ? "Phone" : "Desktop", systemImage: p ? "iphone" : "desktopcomputer").font(.caption.weight(on ? .semibold : .regular)) }
            SquareIconButton(dark ? "moon.fill" : "moon", dark ? "Show it in light mode" : "Show how it looks in a mail app's dark mode") { dark.toggle() }
        }
    }
    private func readerActions(_ m: CaughtMail) -> some View {
        HStack(spacing: 6) {
            SquareIconButton("envelope.open", "Open in Mail") { NSWorkspace.shared.open(store.fileURL(m)) }
            SquareIconButton("trash", "Delete this email") { store.delete(m); selected = nil }
        }
    }

    /// The project tab's line above its mail: how many, and where they're caught.
    private func projectHeader(_ list: [CaughtMail]) -> some View {
        HStack(spacing: 10) {
            Text(list.count == 1 ? "1 email" : "\(list.count) emails").font(.headline)
            Label(store.running ? "Caught on 127.0.0.1:\(String(MailStore.port))" : "Not catching", systemImage: "circle.fill")
                .font(.caption).foregroundStyle(store.running ? Color(nsColor: Tone.good.color) : .secondary).labelStyle(DotLabel())
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            ActionButton("All Mail", symbol: "tray.full") { model.show(.mail) }
        }
    }

    private func header(_ list: [CaughtMail]) -> some View {
        HStack(spacing: 10) {
            Heading(title: "Mail", count: store.mails.isEmpty ? nil : list.count).fixedSize()
            Label(store.running ? "Catching on 127.0.0.1:\(String(MailStore.port))" : "Not catching", systemImage: "circle.fill")
                .font(.caption).foregroundStyle(store.running ? Color(nsColor: Tone.good.color) : .secondary)
                .labelStyle(DotLabel())
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            let projects = Array(Set(store.mails.compactMap(\.project))).sorted()
            if !projects.isEmpty {
                MenuPicker(options: [""] + projects, selection: $project) { $0.isEmpty ? "All projects" : ($0 as NSString).lastPathComponent }
                    .smallControls()
            }
            if !store.mails.isEmpty {
                MoreMenu(help: "More") {
                    Button("How to Connect a Project…") { connecting = true }
                    Divider()
                    Button("Delete All Emails…", role: .destructive) {
                        let a = NSAlert(); a.messageText = "Delete all \(store.mails.count) caught emails?"; a.informativeText = "They were never sent anywhere; this only empties Devtop's inbox."
                        a.addButton(withTitle: "Delete"); a.addButton(withTitle: "Cancel")
                        if model.ask(a) { store.clear() }
                    }
                }.smallControls()
            }
        }
    }

    private func row(_ m: CaughtMail) -> some View {
        let on = (selected ?? store.mails.first?.id) == m.id
        return Button { selected = m.id; store.unread.remove(m.id) } label: {
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(store.unread.contains(m.id) ? Color.accentColor : .clear).frame(width: 7, height: 7).padding(.top, 5)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(m.to.first ?? "–").lineLimit(1).font(.callout.weight(.semibold))
                        Spacer()
                        Text(m.received.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Text(m.subject).lineLimit(1).font(.callout)
                    Text(Self.sender(m.from) + (m.project.map { " · " + ($0 as NSString).lastPathComponent } ?? "")).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(on ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open in Mail") { NSWorkspace.shared.open(store.fileURL(m)) }
            Button("Delete") { store.delete(m) }
        }
    }
    static func sender(_ from: String) -> String {
        guard let a = from.firstIndex(of: "<") else { return from }
        let name = from[..<a].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
        return name.isEmpty ? from : name
    }

    @ViewBuilder private func reader(_ m: CaughtMail?) -> some View {
        if let m {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(m.subject).font(.title3.weight(.semibold)).textSelection(.enabled)
                    Text("From \(m.from)").foregroundStyle(.secondary).textSelection(.enabled)
                    Text("To \(m.to.joined(separator: ", "))").foregroundStyle(.secondary).textSelection(.enabled)
                    if !m.attachments.isEmpty { Label(m.attachments.joined(separator: ", "), systemImage: "paperclip").font(.caption).foregroundStyle(.secondary) }
                }
                let problems = MailChecks.check(m)
                if !problems.isEmpty, showing != .check || m.html == nil { // the Check tab lists them itself
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(problems, id: \.self) { p in
                            Label(p, systemImage: "exclamationmark.triangle.fill").font(.caption)
                                .foregroundStyle(Color(nsColor: Tone.warning.color)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .tonedBox(.warning)
                }
                // One row when the reader is wide enough; otherwise the view switch sits above the actions.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { readerViews(m); Spacer(); readerOptions(m); readerActions(m) }
                    VStack(alignment: .leading, spacing: 8) {
                        readerViews(m)
                        HStack(spacing: 6) { readerOptions(m); Spacer(); readerActions(m) }
                    }
                }
                Divider()
                Group {
                    switch m.html != nil || (showing != .html && showing != .check) ? showing : .text {
                    case .html:
                        let page = Later { MailHTML(html: MailHTML.resolvingInline(m.html ?? "", m.inline), dark: dark, phone: phone) }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(dark ? Color(white: 0.12) : Color.white)
                        if phone {
                            // A phone's screen (390 points wide, at most an iPhone's height) in a plain bezel, centred.
                            page.clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                                .padding(9)
                                .background(Color.black, in: RoundedRectangle(cornerRadius: 43, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 43, style: .continuous).strokeBorder(Color(nsColor: Theme.controlBorder), lineWidth: 1))
                                .frame(width: 390 + 18).frame(maxHeight: 844 + 18)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity)
                        } else {
                            page.clipShape(RoundedRectangle(cornerRadius: 6)).frame(maxWidth: .infinity)
                        }
                    case .text: monospace(m.text ?? "This email has no plain-text part.", mono: false)
                    case .headers: MailHeaders(mail: m)
                    case .check: MailCheckView(mail: m)
                    case .source: CodeBlock(styled: MailSource.styled(m.raw), scrolls: true)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .card()
        }
    }
    private func monospace(_ t: String, mono: Bool) -> some View {
        ScrollView { Text(t).font(mono ? .system(.callout, design: .monospaced) : .body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
    }
}

/// A small coloured dot before the text.
struct DotLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon.font(.system(size: 6)); configuration.title.foregroundStyle(.secondary) }
    }
}

/// An email's HTML, shown without running its scripts. Images load, as in a mail app (a project's logo usually comes
/// from its own dev server); nothing else does.
struct MailHTML: NSViewRepresentable {
    /// `cid:` images point at parts of the message; the web view can't follow them, so they're swapped for the parts' data.
    static func resolvingInline(_ html: String, _ inline: [String: String]) -> String {
        guard !inline.isEmpty, html.contains("cid:") else { return html }
        var out = html
        for (cid, data) in inline { out = out.replacingOccurrences(of: "cid:" + cid, with: data) }
        return out
    }
    let html: String
    var dark = false
    /// Shown as a phone's mail app does: at the phone's width, with an email wider than the screen shrunk to fit.
    var phone = false
    func makeNSView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.defaultWebpagePreferences.allowsContentJavaScript = false
        let v = WKWebView(frame: .zero, configuration: c)
        v.setValue(false, forKey: "drawsBackground")
        v.navigationDelegate = context.coordinator
        return v
    }
    func updateNSView(_ v: WKWebView, context: Context) {
        v.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        guard context.coordinator.shown != html + "\(dark)\(phone)" else { return }
        context.coordinator.shown = html + "\(dark)\(phone)"
        context.coordinator.phone = phone
        v.pageZoom = 1
        // Mail apps in dark mode invert light designs that don't bring their own dark colours; this is a close match.
        let darkCSS = dark ? "<meta name=\"color-scheme\" content=\"light dark\"><style>html{background:#1e1e1e}body{filter:invert(.9) hue-rotate(180deg)}img{filter:invert(1) hue-rotate(180deg)}</style>" : ""
        // A phone lays the email out at the device's width.
        let phoneHead = phone ? "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" : ""
        let guardHead = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data: http: https:; style-src 'unsafe-inline'\">" + phoneHead + darkCSS
        v.loadHTMLString(guardHead + html, baseURL: nil)
    }
    func makeCoordinator() -> Coord { Coord() }
    /// The email itself is the only page this view shows: a clicked link opens in the browser, as in a mail app, and
    /// anything else that would leave the email (a form, a meta refresh) is stopped.
    final class Coord: NSObject, WKNavigationDelegate {
        var shown: String?
        var phone = false
        /// Phone mail apps shrink an email laid out wider than the screen (a fixed 600-pixel table) to fit, rather than
        /// cutting it off. The page's own scripts stay off; this measuring runs in Devtop's own script world.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard phone else { return }
            Task { @MainActor in
                guard let wide = try? await webView.callAsyncJavaScript("return document.documentElement.scrollWidth", contentWorld: .defaultClient) as? Double,
                      wide > webView.bounds.width + 1, webView.bounds.width > 0 else { return }
                webView.pageZoom = webView.bounds.width / wide
            }
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url, url.absoluteString != "about:blank" else { return decisionHandler(.allow) }
            if action.navigationType == .linkActivated, ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
            // An in-page anchor (#section) stays put; it's not worth leaving the email for.
            decisionHandler(.cancel)
        }
    }
}

/// Writes a project's mail settings so it sends here.
struct ConnectMailSheet: View {
    let model: Model
    @Binding var note: String?
    /// The project to set up, when opened from its page.
    var preset: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var root: String?
    var body: some View {
        let roots = Array(Set(model.stacks.stacks.map(\.root))).sorted { ($0 as NSString).lastPathComponent.lowercased() < ($1 as NSString).lastPathComponent.lowercased() }
        SheetFrame(title: "Send a project's mail here", symbol: "envelope.badge") {
            VStack(alignment: .leading, spacing: 14) {
                MailSettings()
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Or let Devtop set it up").font(.headline)
                    HStack(spacing: 8) {
                        Text("Project").foregroundStyle(.secondary)
                        MenuPicker(options: [String?.none] + roots.map { String?.some($0) }, selection: $root) { $0.map { ProjectName.short($0) } ?? "Choose…" }
                    }
                    Text("Writes the mail settings into its .env and keeps a copy of the old file. Restart its server afterwards.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        } footer: {
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
            Button("Write to .env") {
                guard let r = root else { return }
                let name = (r as NSString).lastPathComponent
                if Demo.on { note = "Demo mode: nothing was written."; dismiss(); return }
                // The Laravel app itself, which may sit in a folder beside its front end.
                if let app = LaravelJobs.folders(r).first.map({ LaravelJobs.path(r, $0) }) {
                    do { try DBTools.applyEnv(root: r, lines: MailStore.envLines(laravel: true, folder: app), folder: app); note = "\(name) now sends its mail here." }
                    catch { note = "Couldn't write \(name)'s .env: \(error.localizedDescription)" }
                } else { note = DevtopTools.sendAppMailToDevtop(root: r, folder: r, name: name).message }
                dismiss()
            }.keyboardShortcut(.defaultAction).primaryAction().disabled(root == nil)
        }
        .frame(width: 560)
        .onAppear { if root == nil { root = preset } }
    }
}

/// Where to send mail, and the same settings written the way common frameworks want them.
struct MailSettings: View {
    @AppStorage("mailSnippet") private var kind = Kind.laravel
    enum Kind: String, CaseIterable { case laravel = "Laravel", node = "Node", rails = "Rails", django = "Django", other = ".env" }
    private var port: String { String(MailStore.port) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The four facts any mail library asks for.
            HStack(spacing: 0) {
                fact("Host", "127.0.0.1", copy: true)
                fact("Port", port, copy: true)
                fact("Sign-in", "None")
                fact("Encryption", "None")
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .outlinedBox(fill: Color(nsColor: Theme.background))
            HStack {
                Segments(options: Kind.allCases, selection: $kind, width: 72) { k, on in Text(k.rawValue).font(.callout.weight(on ? .semibold : .regular)) }
                Spacer()
                Text(file).font(.caption).foregroundStyle(.secondary)
            }
            CodeBlock(text: snippet)
        }
    }

    private func fact(_ key: String, _ value: String, copy: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(key).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                Text(value).font(.system(.body, design: .monospaced).weight(.medium)).textSelection(.enabled)
                if copy { IconButton("doc.on.doc", "Copy \(key.lowercased())") { Format.copy(value) }.smallControls() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var file: String {
        switch kind {
        case .laravel, .other: ".env"
        case .node: "where you create the transport"
        case .rails: "config/environments/development.rb"
        case .django: "settings.py"
        }
    }
    private var snippet: String {
        switch kind {
        case .laravel: MailStore.envLines(laravel: true).joined(separator: "\n")
        case .other: MailStore.envLines(laravel: false).joined(separator: "\n")
        case .node: "nodemailer.createTransport({\n  host: \"127.0.0.1\",\n  port: \(port),\n  secure: false,\n})"
        case .rails: "config.action_mailer.delivery_method = :smtp\nconfig.action_mailer.smtp_settings = { address: \"127.0.0.1\", port: \(port) }"
        case .django: "EMAIL_BACKEND = \"django.core.mail.backends.smtp.EmailBackend\"\nEMAIL_HOST = \"127.0.0.1\"\nEMAIL_PORT = \(port)\nEMAIL_USE_TLS = False"
        }
    }
}

/// Monospaced text on a quiet panel, with a copy button. For snippets, headers and message source.
struct CodeBlock: View {
    var text: String = ""
    var styled: AttributedString? = nil
    var scrolls = false
    @State private var copied = false
    var body: some View {
        let content = Group { if let styled { Text(styled) } else { Text(text) } }
            .font(.system(.callout, design: .monospaced)).lineSpacing(3).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .topLeading).padding(12).padding(.trailing, 28)
        Group {
            if scrolls { ScrollView { content } } else { content }
        }
        .outlinedBox(fill: Color(nsColor: Theme.background))
        .overlay(alignment: .topTrailing) {
            IconButton(copied ? "checkmark" : "doc.on.doc", copied ? "Copied" : "Copy") {
                Format.copy(styled.map { String($0.characters) } ?? text); copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            }
            .padding(8)
        }
    }
}

/// A message's headers as a table: decoded, wrapped, each one copyable.
struct MailHeaders: View {
    let mail: CaughtMail
    @State private var hovered: Int?
    /// The ones people look for first, in this order; the rest follow as sent.
    private static let first = ["from", "to", "cc", "bcc", "reply-to", "subject", "date", "message-id"]
    private var rows: [(String, String)] {
        let all = mail.headers.filter { $0.0.lowercased() != "x-devtop-project" }.map { ($0.0, MailParser.decodeWords($0.1)) }
        let top = Self.first.flatMap { n in all.filter { $0.0.lowercased() == n } }
        return top + all.filter { !Self.first.contains($0.0.lowercased()) }
    }
    var body: some View {
        let rows = rows
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, h in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(h.0).font(.callout.weight(.medium)).foregroundStyle(.secondary).frame(width: 170, alignment: .leading).lineLimit(1).help(h.0)
                        Text(h.1).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        IconButton("doc.on.doc", "Copy \(h.0)") { Format.copy(h.1) }.opacity(hovered == i ? 1 : 0)
                    }
                    .padding(.vertical, 7).padding(.horizontal, 8)
                    .background(hovered == i ? Color.primary.opacity(0.04) : .clear, in: RoundedRectangle(cornerRadius: 5))
                    .onHover { hovered = $0 ? i : (hovered == i ? nil : hovered) }
                    if i < rows.count - 1 { Divider().padding(.horizontal, 8) }
                }
            }
        }
    }
    var plain: String { rows.map { "\($0.0): \($0.1)" }.joined(separator: "\n") }
}

/// The raw message with header names and MIME boundaries picked out, so the parts are easy to tell apart.
enum MailSource {
    static func styled(_ raw: String) -> AttributedString {
        let text = String(raw.prefix(200_000)).replacingOccurrences(of: "\r\n", with: "\n")
        let lines = text.components(separatedBy: "\n").filter { !$0.hasPrefix("X-Devtop-Project:") }
        guard lines.count <= 4000 else { return AttributedString(lines.joined(separator: "\n")) }
        var out = AttributedString()
        var inHeaders = true
        for (i, line) in lines.enumerated() {
            var a = AttributedString(line)
            if line.hasPrefix("--") && line.count > 8 && !line.contains(" ") {
                a.foregroundColor = Color(nsColor: Theme.network); inHeaders = true    // a part begins: its headers follow
            } else if line.isEmpty {
                inHeaders = false
            } else if inHeaders, let colon = line.firstIndex(of: ":"), line.first != " ", line.first != "\t" {
                let n = line.distance(from: line.startIndex, to: colon) + 1
                let r = a.index(a.startIndex, offsetByCharacters: n)
                a[a.startIndex..<r].foregroundColor = Color(nsColor: Theme.cpu)
            } else if !inHeaders {
                a.foregroundColor = .primary
            }
            out += a
            if i < lines.count - 1 { out += AttributedString("\n") }
        }
        return out
    }
}
