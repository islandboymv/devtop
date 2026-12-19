import Engine
import SwiftUI
import CoreImage.CIFilterBuiltins

/// Sharing started from a menu item opens the share sheet. Held by the view the menu belongs to, since a menu
/// closes before a sheet could open from it.
struct ShareFlow: ViewModifier {
    let port: UInt16?, what: String
    @ObservedObject var shares: ShareStore
    @Binding var request: Bool
    @State private var showing: Shown?
    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, on in
                guard on else { return }
                request = false
                // The port and the name are taken together, when it opens, so they can't come from two projects.
                showing = port.map { Shown(port: $0, name: what.components(separatedBy: " · ").first ?? what) }
            }
            // Another project on the page: the sheet belonged to the last one.
            .onChange(of: what) { _, _ in showing = nil }
            .sheet(item: $showing) { s in ShareSheet(port: s.port, name: s.name, shares: shares) }
    }
    struct Shown: Identifiable { let port: UInt16, name: String; var id: UInt16 { port } }
}

/// A part's public addresses, temporary and permanent, each with Copy and its own off button.
struct ShareLine: View {
    let port: UInt16
    @ObservedObject var shares: ShareStore
    var body: some View {
        let links = PublicLinks.links([], shares).filter { $0.port == port && !$0.off }
        if !links.isEmpty {
            VStack(spacing: 8) { ForEach(links) { line($0) } }
                .smallControls()
                .font(.caption)
                .padding(8).tonedBox(.info)
        }
    }
    private func line(_ l: PublicLinks.Link) -> some View {
        HStack(spacing: 8) {
            Image(systemName: l.permanent ? "pin.fill" : "globe").foregroundStyle(Color(nsColor: Tone.info.color)).frame(width: 14)
            if let u = l.url {
                StatusTag("Public", .critical)
                Button(u.host ?? u.absoluteString) { NSWorkspace.shared.open(u) }.linkAction().lineLimit(1).truncationMode(.middle)
                SquareIconButton("doc.on.doc", "Copy link") { Format.copy(u.absoluteString) }
            } else if let p = l.problem {
                Text(p).foregroundStyle(Color(nsColor: Tone.critical.color)).fixedSize(horizontal: false, vertical: true)
            } else {
                LinkWaiting(started: l.started, named: l.pending != nil)
                if let u = l.pending { Text(u.host ?? u.absoluteString).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle) }
            }
            Spacer(minLength: 6)
            if let h = l.hostname { Button("Turn Off") { shares.setOn(h, false) }.destructiveAction().help("Stop serving it; the address stays saved") }
            else if let id = l.share {
                if l.problem != nil { Button("Try Again") { shares.retry(id) }.secondaryAction() }
                Button(l.problem == nil ? "Stop Sharing" : "Dismiss") { shares.stop(id) }.destructiveAction()
            }
        }
    }
}

/// A link on its way: opening the tunnel, then waiting for its name. Says so when that takes longer than it should.
struct LinkWaiting: View {
    let started: Date?, named: Bool
    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { t in
            let slow = named && (started.map { t.date.timeIntervalSince($0) > 45 } ?? false)
            HStack(spacing: 6) {
                Spinner(.mini)
                StatusTag(!named ? "Starting" : slow ? "Waiting for Cloudflare" : "Publishing", .warning)
            }
            .help(!named ? "Opening the tunnel" : slow ? "The tunnel is open, but Cloudflare hasn't published its name yet. This usually takes seconds; Devtop keeps checking for three minutes."
                  : "The tunnel is open. It can be opened and copied once Cloudflare publishes its name.")
        }
    }
}

/// cloudflared is missing: install it with Homebrew in one click.
struct InstallCloudflared: View {
    @ObservedObject var shares: ShareStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SheetFrame(title: "Sharing needs cloudflared", symbol: "globe") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Devtop shares through cloudflared, Cloudflare's free tunnel tool. It isn't on this Mac yet.")
                if Brew.installed {
                    Text("brew install cloudflared").font(.system(.callout, design: .monospaced)).textSelection(.enabled).padding(8).frame(maxWidth: .infinity, alignment: .leading).well()
                }
                NeedsHomebrew(tool: .cloudflared)
                if let p = shares.installProblem { Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(Color(nsColor: Tone.critical.color)) }
                if shares.available { Label("Installed. Press Share again.", systemImage: "checkmark.circle.fill").foregroundStyle(Color(nsColor: Tone.good.color)) }
            }.font(.callout)
        } footer: {
            Button(shares.available ? "Done" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
            if !shares.available {
                Button(shares.installing ? "Installing…" : "Install with Homebrew") { shares.install() }.primaryAction().disabled(shares.installing || !Brew.installed)
            }
        }.frame(width: 480)
    }
}

/// Everything on this Mac that the internet can reach: links Devtop shared, and tunnels started elsewhere
/// (ngrok, cloudflared, Expose, localtunnel). Each with where it leads, Copy, and Stop.
struct PublicLinks: View {
    let model: Model
    let tunnels: [Tunnel]
    let servers: [Server]
    @ObservedObject var shares: ShareStore
    @ObservedObject var live: Live
    /// On a project's page: only the links to its ports, and no card at all while it has none.
    var only: [UInt16]? = nil
    @State private var sharePort: UInt16?
    @State private var request = false
    @State private var removing: String?
    @State private var pointing: Pointing?
    struct Pointing: Identifiable { let hostname: String, port: UInt16, targets: [(name: String, port: UInt16)]; var id: String { hostname } }

    struct Link: Identifiable {
        func with(url: URL?) -> Link { Link(id: id, kind: kind, url: url, port: port, ours: ours, key: key, pending: nil, problem: problem, permanent: permanent, off: off, hostname: hostname, recorded: recorded, share: share, started: started) }
        let id: String, kind: String, url: URL?, port: UInt16?, ours: Bool, key: ProcKey?
        var pending: URL? = nil, problem: String? = nil
        /// A permanent link (saved, on the user's domain); `off` when saved but not served.
        var permanent = false, off = false, hostname: String? = nil
        /// The local domain its requests are recorded under, in Domains › Activity.
        var recorded: String? = nil
        /// The temporary link it is in `ShareStore.shares`, and when it was started.
        var share: UUID? = nil, started: Date? = nil
    }

    var body: some View {
        let links = Self.links(tunnels, shares).filter { l in only.map { o in l.port.map(o.contains) ?? false } ?? true }
        let shareable = servers.filter { !DevServer.isService($0.proc) }
        let live = links.filter { !$0.off && ($0.url != nil || !$0.ours) }.count
        if only == nil || !links.isEmpty { card(links, shareable: shareable, live: live) }
    }

    private func card(_ links: [Link], shareable: [Server], live: Int) -> some View {
        SectionCard(title: "Public links", detail: links.isEmpty ? nil : live == links.count ? "\(live) public" : "\(live) of \(links.count) public") {
            Menu {
                ForEach(shareable) { s in
                    Button(only == nil ? "\(s.proc.project ?? s.proc.label) · :\(String(s.port))…" : "\(s.proc.label) · :\(String(s.port))…") { sharePort = s.port; request = true }
                }
            } label: { Label("Share a Server", systemImage: "globe") }
                .menuButton().disabled(shareable.isEmpty)
                .help("Get an https link anyone can open, for webhooks, OAuth callbacks or showing a client")
        } content: {
            if let n = shares.removalNote {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Color(nsColor: Tone.warning.color))
                    Text(n).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Dismiss") { shares.removalNote = nil }.linkAction()
                }
                .font(.callout).padding(.horizontal, Metrics.cardPadding).padding(.vertical, 10)
                RowDivider()
            }
            if links.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "lock.shield").foregroundStyle(Color(nsColor: Tone.good.color))
                    Text("Nothing on this Mac is public.").foregroundStyle(.secondary)
                    FactLine([("Detects", "ngrok, Cloudflare Tunnel, Expose, localtunnel")])
                }
                .padding(Metrics.cardPadding)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(links.enumerated()), id: \.element.id) { i, l in row(l, last: i == links.count - 1) }
                }
            }
        }
        .modifier(ShareFlow(port: sharePort, what: sharePort.map { p in servers.first { $0.port == p }.map { "\($0.proc.project ?? $0.proc.label) · :\(p)" } ?? ":\(p)" } ?? "", shares: shares, request: $request))
        .sheet(item: $pointing) { p in PointToSheet(pointing: p, shares: shares) }
        // `presenting:` hands the name to the button: the binding is cleared before a dialog button's action runs.
        .confirmationDialog("Remove \(removing ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { h in
            Button("Remove Link and DNS Record", role: .destructive) {
                Task { shares.removalNote = await shares.remove(h) }
            }
        } message: { _ in
            Text("Devtop stops serving it and deletes its DNS record in Cloudflare, so the name is free again. A record that now points somewhere else is left alone.")
        }
        .onAppear {
            if Demo.on, let k = UserDefaults.standard.string(forKey: "demoPermanent") {
                UserDefaults.standard.set(k == "temporary" ? "temporary" : "permanent", forKey: "shareKind")
                sharePort = 4002; request = true
            }
        }
    }

    private func row(_ l: Link, last: Bool) -> some View {
        let app = l.port.flatMap { p in servers.first { $0.port == p } }
        return HoverRow(last: last, action: { l.url.map { _ = NSWorkspace.shared.open($0) } }) {
            Image(systemName: l.permanent ? "pin.fill" : "globe").foregroundStyle(Color(nsColor: (l.off ? Tone.neutral : Tone.critical).color)).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                if l.off, let h = l.hostname { Text(h).fontWeight(.medium).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                else if let u = l.url { Text(u.host ?? u.absoluteString).fontWeight(.medium).foregroundStyle(Color.accentColor).lineLimit(1).truncationMode(.middle) }
                else if let p = l.problem { Text(p).foregroundStyle(Color(nsColor: Tone.critical.color)).fixedSize(horizontal: false, vertical: true) }
                else if let u = l.pending {
                    // Shown, but not openable: Cloudflare is still publishing the name.
                    Text(u.host ?? u.absoluteString).fontWeight(.medium).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                        .help("Waiting for Cloudflare to publish this name. It opens and is copied once it resolves, usually within a minute.")
                }
                // A permanent link keeps its name while it starts; the tag beside it says Starting.
                else if let h = l.hostname { Text(h).fontWeight(.medium).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                else { Text(l.ours ? "Starting tunnel…" : "Public address not readable").foregroundStyle(.secondary) }
                FactLine([("", l.kind + (l.ours && !l.permanent ? " · shared by Devtop" : "")),
                          ("To", l.port.map { ":" + String($0) } ?? "unknown port"),
                          ("", app.map { $0.proc.project ?? $0.proc.label } ?? (l.permanent && !l.off ? "server not running" : "")),
                          ("Requests", l.recorded.map { "recorded via \($0)" } ?? "")])
                if let s = shares.shares.first(where: { $0.id == l.share }), s.gate != nil || s.ends != nil, s.problem == nil { LinkVisitors(share: s) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if l.off { StatusTag("Off", .neutral) }
            else if l.ours && l.url == nil && l.problem == nil {
                LinkWaiting(started: l.started, named: l.pending != nil)
            } else if l.problem == nil { StatusTag("Public", .critical) }
            HStack(spacing: 6) {
                if let u = l.url { SquareIconButton("doc.on.doc", "Copy \(u.absoluteString)") { Format.copy(u.absoluteString) } }
                if l.recorded != nil {
                    SquareIconButton("list.bullet.rectangle", "See its requests, with headers and bodies, and replay them") {
                        UserDefaults.standard.set("Activity", forKey: "domainsTab"); model.show(.domains)
                    }
                }
                if l.permanent, let h = l.hostname {
                    if l.off { Button("Turn On") { shares.setOn(h, true) }.secondaryAction() }
                    else { Button("Turn Off") { shares.setOn(h, false) }.destructiveAction().help("Stop serving it; the address stays saved") }
                    MoreMenu {
                        Button("Copy Address") { Format.copy("https://" + h) }
                        Button("Point To…") {
                            // A copy of the list: a live menu closes whenever the servers refresh.
                            pointing = Pointing(hostname: h, port: l.port ?? 0,
                                                targets: servers.filter { !DevServer.isService($0.proc) }.map { ($0.proc.project ?? $0.proc.label, $0.port) })
                        }
                        Divider()
                        Button("Remove Link…", role: .destructive) { removing = h }
                    }
                } else {
                    if l.problem != nil, let id = l.share { Button("Try Again") { shares.retry(id) }.secondaryAction() }
                    Button(l.problem != nil && l.ours ? "Dismiss" : "Stop") { stop(l) }.destructiveAction()
                        .help(l.ours ? "Stop sharing" : "Stop the \(l.kind) process")
                    MoreMenu {
                        if let u = l.url {
                            Button("Open in Browser") { NSWorkspace.shared.open(u) }
                            Button("Copy Address") { Format.copy(u.absoluteString) }
                        }
                        if l.ours, let p = l.port { Button("Show the Server") { model.show(.ports, query: ":\(p)") } }
                    }
                }
            }
            
        }
    }

    private func stop(_ l: Link) {
        if let id = l.share { shares.stop(id); return }
        if let key = l.key, let p = live.snapshot?.procs.first(where: { $0.key == key }) { model.stopTree(p) }
    }

    static func links(_ tunnels: [Tunnel], _ shares: ShareStore) -> [Link] {
        var out = shares.shares.sorted { ($0.port, $0.started) < ($1.port, $1.started) }.map { s in
            Link(id: "share:\(s.id)", kind: s.ngrok ? "ngrok" : "Cloudflare quick tunnel", url: s.url, port: s.port, ours: true, key: nil, pending: s.pending, problem: s.problem, recorded: s.recorded, share: s.id, started: s.started)
        }
        for l in shares.permanent {
            let url = URL(string: "https://" + l.hostname)
            var link = Link(id: "perm:" + l.hostname, kind: l.ngrok ? "Permanent link · ngrok" : "Permanent link · Cloudflare tunnel", url: nil, port: l.port, ours: true, key: nil,
                            permanent: true, off: !l.on, hostname: l.hostname, recorded: l.via == nil ? nil : l.hostHeader)
            if l.on && l.ngrok {
                // ngrok has the name already; it's public as soon as ngrok reports it started.
                if shares.resolved.contains(l.hostname) { link = link.with(url: url) } else { link.problem = shares.ngrokProblems[l.hostname] }
            } else if l.on {
                switch shares.connector {
                case .connected: if shares.resolved.contains(l.hostname) { link = link.with(url: url) }
                    else if shares.unpublishedNames.contains(l.hostname) { link.problem = "Cloudflare hasn't published \(l.hostname) yet. Turn it off and on to check again." }
                    else { link.pending = url }
                case .failed(let why): link.problem = why
                case .starting, .off: break
                }
            }
            out.append(link)
        }
        // A tunnel of the user's own to the same server is another way in, so it is listed too.
        for t in tunnels where !out.contains(where: { $0.url != nil && $0.url?.host == t.url.flatMap(URL.init(string:))?.host }) {
            out.append(Link(id: t.id, kind: t.name, url: t.url.flatMap(URL.init(string:)), port: t.port, ours: false, key: t.key))
        }
        return out
    }
}

/// A QR code for opening a server on a phone: the public link when there is one, otherwise its address on this
/// network. A server only listening on this Mac can't be reached from a phone, so the sheet offers a public link instead.
struct PhoneSheet: View {
    let server: Server, name: String, tunnel: Tunnel?
    @ObservedObject var shares: ShareStore
    var domains: LocalDomainsStore? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var request = false
    /// HTTPS on this network, through Devtop's proxy: the address, and the page that installs the certificate.
    @State private var secure = false
    @State private var secureURL: String?
    @State private var trustURL: String?
    @State private var trust: PhoneTrust?
    @State private var problem: String?
    @State private var step = 0

    private var route: DomainRoute? { domains?.routes.first { $0.enabled && $0.localPort == server.port } }

    private var expo: Bool { Frameworks.of(server.proc)?.name == "Expo" }
    private var url: String? {
        if let u = shares.url(on: server.port) { return u.absoluteString }
        if let u = tunnel?.url { return u }
        guard server.exposed, let ip = Integrations.lanAddress() else { return nil }
        return "\(expo ? "exp" : "http")://\(ip):\(server.port)"
    }

    var body: some View {
        SheetFrame(title: "Open \(name) on Your Phone", symbol: "iphone", subtitle: url == nil && !secure ? nil : "Point the phone's camera at the code.") {
            if (route != nil || Demo.on) && shares.url(on: server.port) == nil {
                Toggle("Over HTTPS, at its own address", isOn: Binding(get: { secure }, set: { on in secure = on; Task { on ? await openSecure() : closeSecure() } }))
                    .toggleStyle(.checkbox)
                    .help("Camera, location, passkeys and service workers need HTTPS. The phone trusts Devtop's certificate once.")
            } else if domains != nil && shares.url(on: server.port) == nil {
                // Shown, but off, so it's found: it needs the project's local domain for its certificate.
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Over HTTPS, at its own address", isOn: .constant(false)).toggleStyle(.checkbox).disabled(true)
                    Text("Needs a local domain for this project first: add one from the project's Add menu.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if secure {
                secureContent
            } else if let url {
                VStack(spacing: 12) {
                    if let img = Self.qr(url) {
                        Image(nsImage: img).interpolation(.none).resizable().frame(width: 220, height: 220)
                            .padding(12).background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    HStack(spacing: 6) {
                        Text(url).font(.callout.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                        SquareIconButton("doc.on.doc", "Copy") { Format.copy(url) }
                    }
                    FactLine([("", url.hasPrefix("https") ? "Public link: works on any network" : "Same Wi-Fi as this Mac" + (expo ? ", opens in Expo Go" : ""))])
                }
                .frame(maxWidth: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Label("\(name) only listens on this Mac, so a phone can't reach it.", systemImage: "lock.laptopcomputer")
                    FactLine([("Either", "share it on a public link"), ("or", "start it with --host 0.0.0.0")])
                }
            }
        } footer: {
            if url == nil {
                Button("Share on a Public Link…") { request = true }.secondaryAction()
            }
            Spacer()
            Button("Done") { closeSecure(); dismiss() }.keyboardShortcut(.defaultAction).primaryAction()
        }
        .frame(width: 380)
        .modifier(ShareFlow(port: server.port, what: name, shares: shares, request: $request))
        .onAppear { if Demo.on, UserDefaults.standard.bool(forKey: "demoPhoneSecure") { secure = true; Task { await openSecure() } } }
        .onDisappear { trust?.stop() } // the network address itself closes after two hours, or with Done
    }

    @ViewBuilder private var secureContent: some View {
        if let problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color(nsColor: Tone.warning.color)).fixedSize(horizontal: false, vertical: true)
        } else if let trustURL, let secureURL {
            VStack(spacing: 10) {
                Segments(options: [0, 1], selection: $step, width: 150) { s, on in Text(s == 0 ? "1. Trust (once)" : "2. Open").font(.callout.weight(on ? .semibold : .regular)) }
                let u = step == 0 ? trustURL : secureURL
                if let img = Self.qr(u) {
                    Image(nsImage: img).interpolation(.none).resizable().frame(width: 200, height: 200)
                        .padding(12).background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                HStack(spacing: 6) {
                    Text(u).font(.callout.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                    SquareIconButton("doc.on.doc", "Copy") { Format.copy(u) }
                }
                Text(step == 0 ? "Opens a page with the profile for iPhone and the certificate for Android. Skip this on a phone that already trusts this Mac."
                               : "Same Wi-Fi as this Mac. The address works for two hours.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity)
        } else {
            Spinner().frame(maxWidth: .infinity, minHeight: 120)
        }
    }

    private func openSecure() async {
        problem = nil
        if Demo.on { trustURL = "http://192.168.1.24:51920/"; secureURL = "https://192.168.1.24:51921/"; return }
        guard let r = route, let domains, let ip = Integrations.lanAddress() else { problem = "This Mac isn't on a network a phone can reach."; return }
        let client = domains.client
        let result: Result<LanShare, Error> = await Task.detached { Result { try client.lanOpen(r.id, ips: [ip]) } }.value
        switch result {
        case .success(let s): secureURL = "https://\(ip):\(s.port)/"
        case .failure(let e): problem = "devtopd couldn't open it to the network: \(e.localizedDescription). If Devtop was just updated, restart the local domains service in Domains."; return
        }
        guard let t = PhoneTrust() else { problem = "Devtop's certificate authority wasn't found. Set up local domains first."; return }
        do { let p = try t.start(); trust = t; trustURL = "http://\(ip):\(p)/" } catch { problem = "The certificate page couldn't be served: \(error.localizedDescription)" }
    }
    private func closeSecure() {
        trust?.stop(); trust = nil; trustURL = nil; secureURL = nil
        if let r = route, let client = domains?.client { Task.detached { try? client.lanClose(r.id) } }
    }

    static func qr(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8); f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: out.extent.width, height: out.extent.height))
    }
}

/// One sheet for sharing a server: a temporary link (random address, no account, gone when stopped) or a permanent
/// one on the user's own Cloudflare domain (connect once in the browser, then a subdomain per server).
/// Visitors, the password and when the link turns off, refreshed every few seconds.
struct LinkVisitors: View {
    let share: ShareStore.Share
    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { _ in
            let c = share.gate?.counted ?? .init()
            HStack(spacing: 10) {
                Label(c.visitors == 1 ? "1 visitor" : "\(c.visitors) visitors", systemImage: "person.2").help("\(c.requests) requests\(c.last.map { ", the last \($0.formatted(.relative(presentation: .named)))" } ?? "")")
                if let pw = share.gate?.password {
                    Button { Format.copy(pw) } label: { Label(pw, systemImage: "lock.fill") }.buttonStyle(.plain).help("Protected. Click to copy the password.")
                    if c.refused > 0 { Text("\(c.refused) refused").foregroundStyle(Color(nsColor: Tone.warning.color)) }
                }
                if let e = share.ends { Label("off \(e.formatted(.relative(presentation: .named)))", systemImage: "timer") }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ShareSheet: View {
    let port: UInt16, name: String
    var hostHeader: String? = nil
    @ObservedObject var shares: ShareStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("shareKind") private var kind = "temporary"
    @AppStorage("shareProvider") private var provider = "Cloudflare"
    @AppStorage(Demo.on ? "demoNgrokDomain" : "ngrokDomain") private var ngrokDomain = ""
    @State private var token = ""
    /// Replacing the saved ngrok authtoken with another account's.
    @State private var changingToken = false
    private var ngrok: Bool { provider == "ngrok" }
    private var ready: Bool { ngrok ? shares.ngrokAvailable && shares.ngrokSignedIn : shares.available }
    @State private var hostname = ""
    @State private var working = false
    @State private var problem: String?
    @State private var note: String?
    /// The typed name's DNS record, looked up as you type: nil while checking or when Cloudflare can't be asked.
    @State private var nameUse: CloudflareAccount.NameUse?
    @State private var checking = false
    @State private var protect = false
    @State private var password = ""
    @State private var expiry = 0
    private var permanent: Bool { kind == "permanent" }
    private var full: String? { shares.domain.map { (sub.isEmpty ? slug : sub) + "." + $0 } }
    /// A link Devtop already has for this name.
    private var existing: PermanentLink? { full.flatMap { f in shares.permanent.first { $0.hostname == f } } }
    private var blocked: Bool {
        if let e = existing { return e.port == port }
        if case .taken = nameUse { return true }
        return false
    }

    var body: some View {
        SheetFrame(title: "Share \(name) on a public link", symbol: "globe") {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text("Through").foregroundStyle(.secondary)
                    Segments(options: ["Cloudflare", "ngrok"], selection: $provider, width: 96) { o, _ in Text(o) }
                    Spacer()
                }
                .disabled(note != nil || working)
                let others = PublicLinks.links([], shares).filter { $0.port == port && !$0.off && $0.problem == nil }.count
                if others > 0, note == nil {
                    Label("This server already has \(others) public link\(others == 1 ? "" : "s"). This adds another; the others keep working.", systemImage: "info.circle").foregroundStyle(.secondary)
                }
                // What leaves the Mac, and whether Devtop will see the requests.
                VStack(alignment: .leading, spacing: 3) {
                    Label("Shares localhost:\(String(port))", systemImage: "arrow.up.forward.circle").fontWeight(.medium)
                    if let d = shares.captureRoute(port)?.1 {
                        Text("Its requests go through \(d), so they're recorded: the project's Traffic tab and Domains › Activity show them.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Its requests aren't recorded: no Devtop domain points at :\(String(port)). Add one in Domains to see them in Traffic.")
                            .font(.callout).foregroundStyle(Color(nsColor: Tone.warning.color)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 10) {
                    choice("temporary", "clock", "Temporary", ngrok ? "An address from ngrok. Ends when you stop it or quit Devtop."
                                                                     : "A random address. No account needed. Ends when you stop it or quit Devtop.")
                    choice("permanent", "pin", "Permanent", ngrok ? "Your ngrok domain (the free plan includes one), the same every time."
                                                                     : "Your own domain, the same address every time. Needs a domain on Cloudflare.")
                }
                .disabled(note != nil || working)
                ToolUpdate(tool: ngrok ? .ngrok : .cloudflared, shares: shares, busy: working)
                if ngrok && !shares.ngrokAvailable {
                    Text(Brew.installed ? "ngrok isn't on this Mac yet. Devtop can install it with Homebrew." : "ngrok isn't on this Mac yet.")
                    NeedsHomebrew(tool: .ngrok)
                    if let p = shares.installProblem { warning(p) }
                } else if ngrok && (!shares.ngrokSignedIn || changingToken) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Sign ngrok in once with your authtoken from **dashboard.ngrok.com → Your Authtoken**. ngrok keeps it in its own settings.")
                        SecureField("Authtoken", text: $token).inputField()
                    }
                } else if !ngrok && !shares.available {
                    Text("Sharing goes through cloudflared, Cloudflare's free tunnel tool. It isn't on this Mac yet.")
                    NeedsHomebrew(tool: .cloudflared)
                    if let p = shares.installProblem { warning(p) }
                } else if !permanent {
                    VStack(alignment: .leading, spacing: 4) {
                        if ngrok {
                            Text("ngrok gives an https address like **7f3a-203-0-113-9.ngrok-free.app** that leads to localhost:\(String(port)).")
                            Text("• On the free plan, browsers see ngrok's warning page once before your site.").foregroundStyle(.secondary)
                        } else {
                            Text("Devtop gets an https address like **quiet-harbor-maple-17.trycloudflare.com** that leads to localhost:\(String(port)).")
                            Text("• A new address every time you share.").foregroundStyle(.secondary)
                        }
                        Text(protect ? "• Visitors type the password once; webhooks from other services can't get through." : "• Anyone with the link can open it while it's on.").foregroundStyle(.secondary)
                        if let d = shares.captureRoute(port)?.1 {
                            Text("• Requests are recorded under \(d) in Domains › Activity, where you can inspect and replay them.").foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 8) {
                        Toggle("Ask for a password", isOn: $protect).toggleStyle(.checkbox)
                        if protect {
                            TextField("Password", text: $password).inputField().font(.system(.body, design: .monospaced)).frame(width: 220)
                            Button("New") { password = LinkGate.makePassword() }.secondaryAction()
                        }
                    }
                    .onChange(of: protect) { _, on in if on && password.isEmpty { password = LinkGate.makePassword() } }
                    HStack(spacing: 8) {
                        Text("Turn off")
                        MenuPicker(options: [0, 1, 8, 24], selection: $expiry) { [0: "When I stop it", 1: "After 1 hour", 8: "After 8 hours", 24: "After a day"][$0] ?? "" }
                    }
                } else if ngrok {
                    ngrokPermanentContent
                } else {
                    permanentContent
                }
                if let problem { warning(problem) }
            }
            .font(.callout)
        } footer: {
            Button(note == nil ? "Cancel" : "Done") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
            if ngrok && !shares.ngrokAvailable {
                Button(shares.installing ? "Installing…" : "Install ngrok") { shares.installNgrok() }.primaryAction().disabled(shares.installing || !Brew.installed)
            } else if ngrok && (!shares.ngrokSignedIn || changingToken) {
                Button(working ? "Saving…" : "Sign In") {
                    working = true; problem = nil
                    Task {
                        problem = await shares.signInNgrok(token); working = false; token = ""
                        if problem == nil { changingToken = false }
                    }
                }.primaryAction().keyboardShortcut(.defaultAction).disabled(working || token.isEmpty)
            } else if !ngrok && !shares.available {
                Button(shares.installing ? "Installing…" : "Install with Homebrew") { shares.install() }.primaryAction().disabled(shares.installing || !Brew.installed)
            } else if ngrok && permanent && note == nil {
                Button(working ? "Starting…" : "Create Link", action: createNgrok).primaryAction().keyboardShortcut(.defaultAction)
                    .disabled(working || !ngrokValid)
            } else if !permanent {
                Button("Share") {
                    shares.share(port, host: hostHeader, ngrok: ngrok, password: protect ? password : nil, hours: expiry == 0 ? nil : expiry)
                    dismiss()
                }.primaryAction().keyboardShortcut(.defaultAction)
                    .help("Start a temporary link and copy it once it works")
            } else if !shares.accountConnected {
                Button(shares.connecting ? "Connecting…" : "Connect Cloudflare…") {
                    problem = nil
                    Task { problem = await shares.connectAccount() }
                }.primaryAction().disabled(shares.connecting)
            } else if note == nil {
                Button(working ? "Creating…" : existing != nil ? "Move It Here" : "Create Link", action: create).primaryAction().keyboardShortcut(.defaultAction)
                    .disabled(working || !valid || blocked || checking)
            }
        }
        .frame(width: 560)
        .task { shares.toolProblem = nil; await shares.refreshToolsIfOld() }
        .onAppear { if Demo.on, UserDefaults.standard.string(forKey: "demoPermanent") == "taken" { hostname = "www" } }
        .task(id: kind + provider) { if permanent && !ngrok && shares.accountConnected && shares.domain == nil { await shares.loadDomain() } }
        .task(id: permanent && !ngrok && valid ? full : nil) {
            nameUse = nil
            guard permanent, !ngrok, valid, let f = full, existing == nil else { checking = false; return }
            checking = true
            try? await Task.sleep(for: .milliseconds(450)) // wait for typing to pause
            guard !Task.isCancelled else { return }
            let u = await shares.use(of: f)
            guard !Task.isCancelled else { return }
            nameUse = u; checking = false
        }
    }

    /// Under the address: free, reused, or taken, before anything is created.
    @ViewBuilder private var availability: some View {
        let good = Color(nsColor: Tone.good.color), bad = Color(nsColor: Tone.critical.color), warn = Color(nsColor: Tone.warning.color)
        Group {
            if !valid && !(sub.isEmpty) {
                Label("Use letters, digits and hyphens", systemImage: "exclamationmark.circle").foregroundStyle(warn)
            } else if let e = existing {
                if e.port == port { Label("Already this server's permanent link", systemImage: "checkmark.circle.fill").foregroundStyle(good) }
                else { Label("In use by your link to \(e.name) (:\(String(e.port))). Move It Here points it at this server instead.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(warn) }
            } else if checking {
                HStack(spacing: 6) { Spinner(.mini); Text("Checking the name…").foregroundStyle(.secondary) }
            } else if let u = nameUse {
                switch u {
                case .free: Label("Available", systemImage: "checkmark.circle.fill").foregroundStyle(good)
                case .devtop: Label("Available: an earlier Devtop link used it, so its record is reused", systemImage: "checkmark.circle.fill").foregroundStyle(good)
                case .taken(let what): Label("Already in use (\(what)). Pick another name.", systemImage: "xmark.octagon.fill").foregroundStyle(bad)
                }
            }
        }
        .font(.caption).fixedSize(horizontal: false, vertical: true)
    }

    /// A selectable option, outlined in the accent colour when chosen.
    private func choice(_ value: String, _ symbol: String, _ title: String, _ detail: String) -> some View {
        let on = kind == value
        return Button { kind = value; problem = nil } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? Color.accentColor : .secondary)
                    Image(systemName: symbol)
                    Text(title).fontWeight(.semibold)
                }
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(10).frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .choiceBox(on)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var ngrokPermanentContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("ngrok domain").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            TextField("your-name.ngrok-free.app", text: $ngrokDomain).inputField().font(.system(.body, design: .monospaced))
                .onSubmit(createNgrok)
            HStack(spacing: 8) {
                FactLine([("To", "localhost:\(String(port))")])
                Spacer()
                Link("Find it on dashboard.ngrok.com → Domains", destination: URL(string: "https://dashboard.ngrok.com/domains")!).font(.caption)
            }
            HStack(spacing: 4) {
                Text("Use a domain from the ngrok account signed in on this Mac.").foregroundStyle(.secondary)
                Button("Sign In with Another Account…") { problem = nil; changingToken = true }.linkAction()
            }.font(.caption)
        }
        if let e = shares.permanent.first(where: { $0.hostname == ngrokHost && $0.port != port }) {
            Label("In use by your link to \(e.name) (:\(String(e.port))). Creating it here moves it.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Color(nsColor: Tone.warning.color)).font(.caption)
        }
        Text("It's served while Devtop is open, and anyone with the address can open it.")
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private var ngrokHost: String {
        var h = ngrokDomain.trimmingCharacters(in: .whitespaces).lowercased()
        for p in ["https://", "http://"] where h.hasPrefix(p) { h.removeFirst(p.count) }
        return h.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
    private var ngrokValid: Bool { ngrokHost.split(separator: ".").count >= 3 && !ngrokHost.contains(" ") && !ngrokHost.hasPrefix("your-name.") }
    private func createNgrok() {
        guard ngrokValid, !working else { return }
        working = true; problem = nil
        Task {
            let r = await shares.addNgrokPermanent(ngrokHost, port: port, hostHeader: hostHeader, name: name)
            working = false
            if !r.ok { problem = r.message } else { dismiss() }
        }
    }

    @ViewBuilder private var permanentContent: some View {
        if !shares.accountConnected {
            Text("Connect your Cloudflare account once; the free plan is enough. Your browser opens, you sign in and pick the domain. Devtop never sees your password.")
            if shares.connecting { HStack(spacing: 8) { Spinner(); Text("Waiting for you to approve in the browser…").foregroundStyle(.secondary) } }
        } else if let note {
            Label(note, systemImage: "info.circle").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if let domain = shares.domain {
                    HStack(spacing: 6) {
                        TextField(slug, text: $hostname).inputField().font(.system(.body, design: .monospaced))
                            .onSubmit(create)
                        Text("." + domain).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    }
                    availability
                    HStack(spacing: 8) {
                        FactLine([("Opens", "https://\(sub.isEmpty ? slug : sub).\(domain)"), ("To", "localhost:\(String(port))")])
                        Spacer()
                        Button("Use Another Domain…") { problem = nil; Task { problem = await shares.switchDomain() } }
                            .linkAction().font(.caption).disabled(shares.connecting)
                            .help("Sign in to Cloudflare again and pick another domain. Links you already made keep working.")
                    }
                } else if shares.findingDomain || shares.connecting {
                    HStack(spacing: 8) { Spinner(); Text(shares.connecting ? "Waiting for you to approve in the browser…" : "Finding your domain…").foregroundStyle(.secondary) }
                } else {
                    Text("Couldn't read the connected domain from Cloudflare.").foregroundStyle(.secondary)
                    Button("Try Again") { Task { await shares.loadDomain() } }.secondaryAction().smallControls()
                }
            }
            Text("Devtop adds a DNS record for this name. It's served while Devtop is open, and anyone with the address can open it.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var slug: String {
        let s = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return String(s).split(separator: "-").joined(separator: "-")
    }
    private var suggestion: String { slug + "." + (shares.domain ?? "yourdomain.com") }
    /// What's typed, or the suggested name when the box is left empty.
    private var sub: String { hostname.trimmingCharacters(in: .whitespaces).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
    private var valid: Bool {
        let s = sub.isEmpty ? slug : sub
        return shares.domain != nil && !s.isEmpty && s.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { l in
            !l.isEmpty && l.count <= 63 && !l.hasPrefix("-") && !l.hasSuffix("-") && l.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" }
        }
    }
    private func create() {
        guard valid, !working, let domain = shares.domain else { return }
        working = true; problem = nil
        Task {
            let r = await shares.addPermanent((sub.isEmpty ? slug : sub) + "." + domain, port: port, hostHeader: hostHeader, name: name)
            working = false
            if !r.ok { problem = r.message } else if let m = r.message { note = m } else { dismiss() }
        }
    }
    private func step(_ n: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(n).font(.caption.weight(.bold)).frame(width: 18, height: 18).background(Circle().fill(Color.accentColor.opacity(0.2)))
            Text(text)
        }
    }
    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(Color(nsColor: Tone.critical.color)).fixedSize(horizontal: false, vertical: true)
    }
}

/// Picks the server a permanent link leads to. The address stays the same.
struct PointToSheet: View {
    let pointing: PublicLinks.Pointing
    @ObservedObject var shares: ShareStore
    @Environment(\.dismiss) private var dismiss
    @State private var choice: UInt16?

    var body: some View {
        SheetFrame(title: "Point \(pointing.hostname) to", symbol: "arrow.triangle.turn.up.right.diamond") {
            VStack(spacing: 0) {
                ForEach(Array(pointing.targets.enumerated()), id: \.offset) { i, t in
                    let current = t.port == pointing.port, on = (choice ?? pointing.port) == t.port
                    Button { choice = t.port } label: {
                        HStack(spacing: 10) {
                            Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? Color.accentColor : .secondary)
                            Text(t.name).fontWeight(.medium)
                            PortTag(port: t.port)
                            Spacer()
                            if current { Text("Now").font(.caption).foregroundStyle(.secondary) }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if i < pointing.targets.count - 1 { RowDivider() }
                }
                if pointing.targets.isEmpty { Text("No servers are running.").foregroundStyle(.secondary).padding() }
            }
            .well()
        } footer: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
            Button("Point Here") {
                if let c = choice, let t = pointing.targets.first(where: { $0.port == c }) { shares.retarget(pointing.hostname, port: c, name: t.name) }
                dismiss()
            }
            .primaryAction().keyboardShortcut(.defaultAction).disabled(choice == nil || choice == pointing.port)
        }
        .frame(width: 440)
    }
}

/// A newer version of the tunnel tool, with the button that gets it, where a link is made. Nothing when it's current.
struct ToolUpdate: View {
    let tool: SharingTool
    @ObservedObject var shares: ShareStore
    var busy = false
    var body: some View {
        if let s = shares.toolStatus[tool], let v = s.version, let n = s.newer {
            let updating = shares.updatingTool == tool
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle").foregroundStyle(Color(nsColor: Tone.info.color)).frame(width: Metrics.icon)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(tool.rawValue) \(n) is out").fontWeight(.medium)
                        Text(updating ? "Links that are on stay up meanwhile." : "You have \(v).").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if updating { Spinner(); Text("Updating…").foregroundStyle(.secondary) }
                    else { Button("Update") { Task { await shares.update(tool) } }.secondaryAction().smallControls().disabled(busy || shares.updatingTool != nil) }
                }
                if let p = shares.toolProblem {
                    Text(p).font(.caption).foregroundStyle(Color(nsColor: Tone.critical.color)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading).well()
        }
    }
}

/// Shown where a tunnel tool would be installed but Homebrew isn't on this Mac: why the Install button can't work,
/// and the two ways forward. Nothing when Homebrew is there.
struct NeedsHomebrew: View {
    let tool: SharingTool
    @State private var checked = 0 // bumped by Check Again, so a Homebrew installed meanwhile is noticed
    var body: some View {
        let _ = checked
        if !Brew.installed {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "shippingbox").foregroundStyle(Color(nsColor: Tone.warning.color)).frame(width: Metrics.icon)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Installing needs Homebrew, which isn't on this Mac.").fontWeight(.medium)
                    Text("Install Homebrew, then check again. Or download \(tool.rawValue) yourself; Devtop finds it in /usr/local/bin or /opt/homebrew/bin.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("Get Homebrew") { NSWorkspace.shared.open(Brew.site) }.secondaryAction()
                        Button("Download \(tool.rawValue)") { NSWorkspace.shared.open(tool.download) }.secondaryAction()
                        Button("Check Again") { checked += 1 }.linkAction()
                    }.smallControls()
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading).well()
        }
    }
}
