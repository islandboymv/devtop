import AppKit
#if !WIDGET_RENDER
import Engine
#endif
import SwiftUI
import WidgetKit

// Devtop's widgets. They show the last summary Devtop wrote (see WidgetSnapshot): macOS refreshes widgets every few
// minutes, more often while Devtop is the active app, so each one says when its figures are from.

struct DevtopEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct DevtopProvider: TimelineProvider {
    func placeholder(in context: Context) -> DevtopEntry { DevtopEntry(date: .now, snapshot: .sample) }
    func getSnapshot(in context: Context, completion: @escaping (DevtopEntry) -> Void) {
        // The gallery shows sample projects in the look the widget will have.
        let real = WidgetSnapshot.read()
        var sample = WidgetSnapshot.sample
        if let look = real?.style { sample.style = look }
        completion(DevtopEntry(date: .now, snapshot: context.isPreview ? sample : real ?? sample))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<DevtopEntry>) -> Void) {
        completion(Timeline(entries: [DevtopEntry(date: .now, snapshot: WidgetSnapshot.read())], policy: .after(.now.addingTimeInterval(300))))
    }
}

extension WidgetSnapshot {
    /// What the widget gallery shows before Devtop has written anything.
    static let sample: WidgetSnapshot = {
        func ago(_ minutes: Double) -> Date { .now.addingTimeInterval(-60 * minutes) }
        var s = WidgetSnapshot(date: .now, cpu: 24, memoryUsed: 21 << 30, memoryTotal: 32 << 30, pressure: 1,
            servers: [.init(project: "shop-web", framework: "Next.js", port: 4000, exposed: false, icon: "nextdotjs", since: ago(138), cpu: 6.2, memory: 860 << 20, host: "shop.test"),
                      .init(project: "blog", framework: "Astro", port: 4001, exposed: true, icon: "astro", since: ago(52), cpu: 1.4, memory: 230 << 20, host: "blog.test"),
                      .init(project: "shop-api", framework: "Laravel", port: 8100, exposed: false, icon: "laravel", since: ago(136), cpu: 1.1, memory: 97 << 20, host: "api.shop.test"),
                      .init(project: "ml-api", framework: "FastAPI", port: 8103, exposed: false, icon: "fastapi", since: ago(160), cpu: 1.3, memory: 210 << 20)],
            projects: [], alerts: ["Port 4001 is open to your network", "http.server was left running"],
            agents: [.init(tool: "Codex", project: "shop-web", working: true, since: ago(44), started: 2),
                     .init(tool: "Aider", project: "ml-api", working: true, since: ago(12), started: 1),
                     .init(tool: "Gemini CLI", project: "blog", working: false, since: ago(95), started: 0)])
        s.down = 772_000; s.up = 197_000; s.diskUsed = 582_000_000_000; s.diskTotal = 994_000_000_000
        s.services = [.init(name: "PostgreSQL", port: 5432, icon: "postgresql"), .init(name: "MySQL", port: 3306, icon: "appmysql"), .init(name: "Redis", port: 6379, icon: "redis"), .init(name: "Ollama", port: 11434, icon: "ollama")]
        s.savedCount = 6; s.savedUp = 4
        s.saved = [.init(name: "shop-web", root: "/shop-web", state: .running, note: "Running", address: "shop.test", icon: "nextdotjs", memory: 1_900 << 20),
                   .init(name: "shop-api", root: "/shop-api", state: .part, note: "2 of 3 running", address: "api.shop.test", icon: "laravel", memory: 310 << 20),
                   .init(name: "ml-api", root: "/ml-api", state: .failing, note: "Crashed", address: ":8103", icon: "fastapi", memory: 520 << 20),
                   .init(name: "blog", root: "/blog", state: .running, note: "Running", address: "blog.test", icon: "astro", memory: 390 << 20),
                   .init(name: "billing", root: "/billing", state: .stopped, note: "Stopped", address: ":8101", icon: "go"),
                   .init(name: "admin", root: "/admin", state: .stopped, note: "Stopped", address: ":4005", icon: "rubyonrails")]
        s.unread = 2
        s.mail = [.init(from: "orders@shop.test", subject: "Your order #1042 is confirmed", date: ago(3), unread: true),
                  .init(from: "hello@blog.test", subject: "Reset your password", date: ago(21), unread: true),
                  .init(from: "orders@shop.test", subject: "Your receipt from Shop", date: ago(64), unread: false),
                  .init(from: "team@billing.test", subject: "Invoice 2031 is ready", date: ago(150), unread: false),
                  .init(from: "hello@blog.test", subject: "Welcome to the newsletter", date: ago(1500), unread: false)]
        s.builds = [.init(project: "ml-api", root: "/ml-api", workflow: "Deploy", branch: "main", state: .running, date: ago(2)),
                    .init(project: "shop-web", root: "/shop-web", workflow: "Tests", branch: "feature/checkout", state: .failed, date: ago(18)),
                    .init(project: "shop-api", root: "/shop-api", workflow: "Tests", branch: "main", state: .passed, date: ago(75)),
                    .init(project: "blog", root: "/blog", workflow: "Publish", branch: "main", state: .passed, date: ago(1440)),
                    .init(project: "billing", root: "/billing", workflow: "Tests", branch: "main", state: .passed, date: ago(2900))]
        s.links = [.init(host: "shop.example.com", name: "shop-web", port: 4000, permanent: true, live: true),
                   .init(host: "quiet-river-demo.trycloudflare.com", name: "blog", port: 4001, permanent: false, live: true)]
        s.unsaved = [.init(name: "shop-web", root: "/shop-web", branch: "feature/checkout", changed: 5, ahead: 2),
                     .init(name: "billing", root: "/billing", branch: "invoices", changed: 3, ahead: 0),
                     .init(name: "blog", root: "/blog", branch: "main", changed: 0, ahead: 1),
                     .init(name: "ml-api", root: "/ml-api", branch: "main", changed: 1, ahead: 0)]
        return s
    }()
}

/// "1.86 GB", "520 MB": the same as Devtop's own screens.
private func bytes(_ b: UInt64) -> String {
    let mb = Double(b) / 1_048_576
    return mb >= 1024 ? String(format: "%.2f GB", mb / 1024) : String(format: "%.0f MB", mb)
}
private func link(_ screen: String, _ items: [String: String] = [:]) -> URL {
    var c = URLComponents(); c.scheme = "devtop"; c.host = screen
    if !items.isEmpty { c.queryItems = items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
    return c.url!
}
private func percent(_ v: Double) -> String { String(format: "%.0f%%", v) }
/// "754K", "1.2M": a rate short enough for a widget row (per second is implied by the Network label).
private func short(_ v: Double) -> String { v >= 1_048_576 ? String(format: "%.1fM", v / 1_048_576) : String(format: "%.0fK", v / 1024) }
/// "2h 15m", "44m", "3d 4h".
private func age(_ d: Date?) -> String {
    guard let d else { return "" }
    let m = max(0, Int(Date().timeIntervalSince(d) / 60))
    return m < 60 ? "\(m)m" : m < 1440 ? "\(m / 60)h \(m % 60)m" : "\(m / 1440)d \(m % 1440 / 60)h"
}
/// The same in one unit, for the end of a row: "2h", "44m", "3d".
private func brief(_ d: Date) -> String { let a = age(d); return a == "0m" ? "now" : a.split(separator: " ").first.map(String.init) ?? a }

// MARK: Design
//
// The app's look at widget size, in light and in dark: its solid card colour, its strong colours (darker on white,
// lighter on black, as in Theme), framework logos, outlined buttons, and rows with hairlines between them. No boxes
// inside the box.
// Kept shallow on purpose: WidgetKit lays widgets out on a thread with a small stack, and every modifier layer costs
// several large frames. Text is styled with Text's own modifiers (which return Text, adding no layer), and each
// decoration is one padding and one background view.

/// One of the app's colours: its light and its dark version, picked where it is drawn.
private struct Ink: ShapeStyle, Equatable {
    let light: UInt32, dark: UInt32
    var alpha = 1.0
    func resolve(in e: EnvironmentValues) -> Color { color(light, dark, e.colorScheme == .dark).opacity(alpha) }
    func soft(_ a: Double) -> Ink { Ink(light: light, dark: dark, alpha: a) }
    static let blue = Ink(light: 0x2563D9, dark: 0x5B9BFF), orange = Ink(light: 0xC2570C, dark: 0xFF9F45), violet = Ink(light: 0x7C4DE0, dark: 0xA98BFF)
    static let green = Ink(light: 0x13823A, dark: 0x34D17A), red = Ink(light: 0xC9302C, dark: 0xFF6B61), teal = Ink(light: 0x0B7F72, dark: 0x3ED9C0)
    static let pink = Ink(light: 0xC43D8E, dark: 0xF48AC6)
    static let text = Ink(light: 0x15181F, dark: 0xF2F4F8), second = Ink(light: 0x5C6370, dark: 0x9BA3B2), line = Ink(light: 0x000000, dark: 0xFFFFFF, alpha: 0.10), edge = Ink(light: 0x000000, dark: 0xFFFFFF, alpha: 0.16)
}

/// Opens Devtop on click. (A plain view when rendering previews: the image renderer can't draw links.)
private struct Go: View {
    let url: URL
    let content: AnyView
    init<C: View>(_ url: URL, @ViewBuilder content: () -> C) { self.url = url; self.content = AnyView(content()) }
    var body: some View {
        #if WIDGET_RENDER
        content
        #else
        Link(destination: url) { content }
        #endif
    }
}

/// The widget's title: its symbol, the name, a count, and when the figures are from.
private struct Header: View {
    let symbol: String, color: Ink, title: String
    private var name: some View { Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1).minimumScaleFactor(0.85) }
    var count: String? = nil
    var date: Date?
    var small = false
    /// Things that need you, in place of the time.
    var badge = 0
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(color).frame(width: 22, height: 22)
                .background(ZStack { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.soft(0.14)); RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(color.soft(0.45), lineWidth: 1) })
            // The count goes when the title wouldn't fit with it ("Projects 2/…" helps no one).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 7) { name; if let count { Text(count).font(.system(size: 13).monospacedDigit()).foregroundStyle(Ink.second).lineLimit(1).fixedSize() } }
                name
            }
            Spacer(minLength: 4)
            if badge > 0 { Chip(text: "\(badge)", color: .orange).fixedSize().accessibilityLabel("\(badge) worth a look") }
            else if !small { Text(date.map { "as of \($0.formatted(date: .omitted, time: .shortened))" } ?? "Open Devtop to start").font(.system(size: 10).monospacedDigit()).foregroundStyle(Ink.second) }
        }
    }
}

private struct Chip: View {
    let text: String, color: Ink
    var symbol: String? = nil
    var body: some View {
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).font(.system(size: 8.5, weight: .semibold)).foregroundStyle(color) }
            Text(text).font(.system(size: 10.5, weight: .semibold).monospacedDigit()).foregroundStyle(color)
        }
        .padding(EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6))
        .background(Capsule().fill(color.soft(0.14))).fixedSize()
    }
}

/// A logo Devtop saved, in the colours for this appearance; a coloured initial when there is none, the same for a
/// name every time.
private struct Logo: View {
    let name: String?, title: String
    var size: CGFloat = 24
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if let name, let image = NSImage(contentsOfFile: WidgetSnapshot.iconPath(name, dark: scheme == .dark)) {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            let palette: [Ink] = [.blue, .violet, .teal, .orange, .pink, .green]
            let c = palette[abs(title.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) }) % palette.count]
            Text(title.first.map { String($0).uppercased() } ?? "•").font(.system(size: size * 0.5, weight: .bold, design: .rounded)).foregroundStyle(c)
                .frame(width: size, height: size).background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(c.soft(0.18)))
        }
    }
}
/// A symbol where a row has no logo.
private struct Mark: View {
    let symbol: String, color: Ink
    var size: CGFloat = 24
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(color)
            .frame(width: size, height: size).background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(color.soft(0.14)))
    }
}
/// The app's outlined square button. It opens a devtop:// link, which Devtop acts on from the background.
private struct Act: View {
    let symbol: String, color: Ink, url: URL, label: String
    var body: some View {
        Go(url) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(color).frame(width: 26, height: 24)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Ink.edge, lineWidth: 1)).contentShape(Rectangle())
                .accessibilityLabel(label)
        }
    }
}
private struct Hairline: View { var body: some View { Rectangle().fill(Ink.line).frame(height: 0.5) } }

/// The row every widget uses: a mark, a name over a line about it, and one figure or a button or two at the end.
/// Small widgets leave out the second line's details but keep the mark.
private struct Line<Lead: View, Tail: View>: View {
    let url: URL, title: String
    var note = "", dot: Ink? = nil, noteColor = Ink.second, strong = true
    @ViewBuilder let lead: Lead
    @ViewBuilder let tail: Tail
    var body: some View {
        HStack(spacing: 9) {
            Go(url) {
                HStack(spacing: 9) {
                    lead
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.system(size: 13, weight: strong ? .semibold : .regular)).foregroundStyle(Ink.text).lineLimit(1).minimumScaleFactor(0.8)
                        if !note.isEmpty {
                            HStack(spacing: 4) {
                                if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
                                Text(note).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(noteColor).lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 4)
                }.contentShape(Rectangle())
            }
            tail
        }
    }
}
private func figure(_ text: String, _ c: Ink, _ size: CGFloat = 12) -> Text { Text(text).font(.system(size: size, weight: .semibold).monospacedDigit()).foregroundStyle(c) }

/// Rows with hairlines between them, spread over the height when there are enough to fill it.
private struct Rows<Item, Row: View>: View {
    let items: [Item]
    var gap: CGFloat = 6
    @ViewBuilder let row: (Item) -> Row
    var body: some View {
        VStack(spacing: gap) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                if i > 0 { Hairline() }
                row(item)
            }
        }
    }
}
private struct EmptyNote: View {
    let text: String, symbol: String
    var color = Ink.second
    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(color)
            Text(text).font(.system(size: 12)).foregroundStyle(Ink.second).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
/// A number over its label.
private struct Stat: View {
    let value: String, label: String, color: Ink, url: URL
    var body: some View {
        Go(url) {
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.system(size: 21, weight: .semibold).monospacedDigit()).foregroundStyle(value == "0" ? Ink.second : color).lineLimit(1)
                Text(label).font(.system(size: 10.5)).foregroundStyle(Ink.second).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
    }
}

/// How many rows each size holds, under the title.
private func rows(_ f: WidgetFamily) -> Int { f == .systemSmall ? 3 : f == .systemMedium ? 3 : 7 }
private let gap = { (f: WidgetFamily) -> CGFloat in f == .systemLarge || f == .systemExtraLarge ? 6 : 4 }

/// A title and its rows, or a word when there is nothing. Every size of every list widget.
private struct ListWidget<Item, Row: View>: View {
    let header: Header, items: [Item], most: Int, family: WidgetFamily, empty: EmptyNote
    /// More about the same thing, under the rows, when they leave room.
    var extra: AnyView? = nil
    @ViewBuilder let row: (Item) -> Row
    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemLarge ? 10 : 8) {
            header
            if items.isEmpty { empty } else {
                Rows(items: Array(items.prefix(most)), gap: gap(family), row: row)
                if let extra, items.count <= most - 3 { extra.padding(.top, 8) }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: Devtop (overview)

/// One system figure: its name, the value, a thin bar below. Network has two values and no bar.
private struct Metric: View {
    let label: String, value: String, share: Double?, color: Ink
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(label).font(.system(size: 11)).foregroundStyle(Ink.second)
                Spacer(minLength: 2)
                Text(value).font(.system(size: 11.5, weight: .semibold).monospacedDigit()).foregroundStyle(share == nil ? color : Ink.text).lineLimit(1)
            }
            // No GeometryReader (it keeps macOS from reusing the widget's stored image): the fill is the track scaled.
            if let share {
                Capsule().fill(color.soft(0.2)).frame(height: 4).overlay(alignment: .leading) { Capsule().fill(color).frame(height: 4).scaleEffect(x: max(0.03, min(1, share)), anchor: .leading) }
            }
        }
    }
}
private func metrics(_ s: WidgetSnapshot, short compact: Bool = false) -> [Metric] {
    let memory = Double(s.memoryUsed) / Double(max(1, s.memoryTotal)), disk = Double(s.diskUsed) / Double(max(1, s.diskTotal))
    return [Metric(label: "CPU", value: percent(s.cpu), share: s.cpu / 100, color: .blue),
            Metric(label: "Memory", value: percent(memory * 100), share: memory, color: s.pressure >= 4 ? .red : .orange),
            Metric(label: "Disk", value: percent(disk * 100), share: disk, color: .green),
            Metric(label: compact ? "Net" : "Network", value: "↓\(short(s.down)) ↑\(short(s.up))", share: nil, color: .violet)]
}

struct GlanceView: View {
    let s: WidgetSnapshot?
    @Environment(\.widgetFamily) private var envFamily
    /// Only for rendering previews outside a widget host (scripts/render-widgets.swift); real widgets use their own size.
    var forced: WidgetFamily? = nil
    private var snap: WidgetSnapshot { s ?? .sample }
    // Each size is type-erased, keeping the view types shallow.
    var body: some View {
        switch forced ?? envFamily {
        case .systemSmall: AnyView(small)
        case .systemMedium: AnyView(medium)
        default: AnyView(large)
        }
    }
    private func header(_ small: Bool = false) -> Header {
        Header(symbol: "gauge.with.dots.needle.33percent", color: .blue, title: "Devtop", count: small ? nil : running, date: s?.date, small: small, badge: small ? snap.alerts.count : 0)
    }
    private var running: String? { snap.savedCount.map { $0 == 0 ? "" : "\(snap.savedUp ?? 0) of \($0) running" } }
    private var small: some View {
        VStack(alignment: .leading, spacing: 9) {
            header(true)
            VStack(spacing: 8) { ForEach(Array(metrics(snap, short: true).enumerated()), id: \.offset) { $0.element } }
            Spacer(minLength: 0)
        }
    }
    /// What each part of Devtop has for you, in the order it matters. Parts that are off aren't counted.
    private var stats: [Stat] {
        let s = snap, failed = s.builds?.filter { $0.state == .failed }.count ?? 0
        var l = [Stat(value: "\(s.alerts.count)", label: "worth a look", color: .orange, url: link("overview"))]
        if let u = s.unread { l.append(Stat(value: "\(u)", label: "new mail", color: .blue, url: link("mail"))) }
        if failed > 0 { l.append(Stat(value: "\(failed)", label: failed == 1 ? "build failed" : "builds failed", color: .red, url: link("git"))) }
        if let g = s.unsaved { l.append(Stat(value: "\(g.filter { $0.changed > 0 }.count)", label: "to commit", color: .violet, url: link("git"))) }
        l.append(Stat(value: "\(s.agents.filter(\.working).count)", label: "agents busy", color: .green, url: link("agents")))
        l.append(Stat(value: "\(s.links?.count ?? 0)", label: "public links", color: .orange, url: link("servers")))
        return Array(l.prefix(4))
    }
    private var medium: some View {
        let t = stats
        return VStack(alignment: .leading, spacing: 10) {
            header()
            HStack(alignment: .top, spacing: 20) {
                VStack(spacing: 8) { ForEach(Array(metrics(snap).enumerated()), id: \.offset) { $0.element } }.frame(maxWidth: .infinity)
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 9) {
                    GridRow { t[0]; t[1] }
                    if t.count > 3 { GridRow { t[2]; t[3] } }
                }.frame(width: 150)
            }
            Spacer(minLength: 0)
        }
    }
    private var large: some View {
        let s = snap, m = metrics(s)
        return VStack(alignment: .leading, spacing: 10) {
            header()
            Grid(horizontalSpacing: 20, verticalSpacing: 9) { GridRow { m[0]; m[1] }; GridRow { m[2]; m[3] } }
            Hairline()
            if let saved = s.saved, !saved.isEmpty { Rows(items: Array(saved.prefix(s.alerts.isEmpty ? 4 : 3))) { ProjectRow(p: $0, key: s.linkKey) } }
            else { Rows(items: Array(s.servers.prefix(3))) { ServerRow(v: $0) } }
            Spacer(minLength: 0)
            if let a = s.alerts.first { Hairline(); AlertRow(text: a, lines: 1) }
            Hairline()
            HStack(spacing: 8) { ForEach(Array(stats.enumerated()), id: \.offset) { $0.element } }
        }
    }
}

// MARK: Servers

private struct ServerRow: View {
    let v: WidgetSnapshot.Server
    var small = false, rich = false
    var body: some View {
        let what = [v.host ?? v.framework, "up \(age(v.since))"] + (rich ? [percent(v.cpu), bytes(v.memory)] : [])
        Line(url: link("processes", ["q": "port:\(v.port)"]), title: v.project, note: small ? ":\(v.port)" : what.joined(separator: " · "), noteColor: small ? .blue : .second) { Logo(name: v.icon, title: v.project) } tail: {
            if v.exposed { Image(systemName: "wifi").font(.system(size: 10, weight: .semibold)).foregroundStyle(Ink.orange).accessibilityLabel("Open to your network") }
            if !small { figure(":\(v.port)", .blue, 13).fixedSize() }
        }
    }
}
struct ServersView: View {
    let s: WidgetSnapshot?
    @Environment(\.widgetFamily) private var envFamily
    var forced: WidgetFamily? = nil
    var body: some View { AnyView(content) }
    @ViewBuilder private var content: some View {
        let f = forced ?? envFamily, s0 = s ?? .sample, small = f == .systemSmall
        let header = Header(symbol: "globe", color: .blue, title: "Servers", count: s0.servers.isEmpty ? nil : "\(s0.servers.count)", date: s?.date, small: small)
        if f == .systemExtraLarge || (f == .systemLarge && !s0.services.isEmpty) {
            let wide = f == .systemExtraLarge
            VStack(alignment: .leading, spacing: 10) {
                header
                let servers = Rows(items: Array(s0.servers.prefix(wide ? 7 : 4))) { ServerRow(v: $0, rich: wide) }
                let services = VStack(alignment: .leading, spacing: 8) {
                    Text("Databases and services").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.second)
                    Rows(items: Array(s0.services.prefix(wide ? 6 : 3)), gap: 5) { v in
                        Line(url: link("services"), title: v.name) { Logo(name: v.icon, title: v.name, size: 20) } tail: { figure(":\(v.port)", .blue) }
                    }
                }
                if wide { HStack(alignment: .top, spacing: 28) { servers.frame(maxWidth: .infinity); services.frame(maxWidth: .infinity) } }
                else { if s0.servers.isEmpty { EmptyNote(text: "No dev servers running", symbol: "globe") } else { servers }; Hairline(); services }
                Spacer(minLength: 0)
            }
        } else {
            ListWidget(header: header, items: s0.servers, most: rows(f), family: f, empty: EmptyNote(text: "No dev servers running", symbol: "globe")) { ServerRow(v: $0, small: small) }
        }
    }
}

// MARK: Projects

private struct ProjectRow: View {
    let p: WidgetSnapshot.Saved
    var small = false
    /// Added to Start, Stop and Open, so Devtop knows the buttons are its own widget's (see LinkKey).
    var key: String?
    private func act(_ verb: String) -> URL { link(verb, ["root": p.root].merging(key.map { ["key": $0] } ?? [:]) { a, _ in a }) }
    private var tone: Ink { switch p.state { case .stopped: .second; case .starting: .blue; case .part: .orange; case .running: .green; case .failing: .red } }
    var body: some View {
        let about = p.state == .running ? [p.address, small || p.memory == 0 ? nil : bytes(p.memory)].compactMap { $0 }.joined(separator: " · ") : p.note
        Line(url: link("project", ["root": p.root]), title: p.name, note: about, dot: tone) { Logo(name: p.icon, title: p.name, size: 24) } tail: {
            // Small widgets are one link, so they have no buttons.
            if !small {
                if p.up {
                    if p.address != nil { Act(symbol: "safari", color: .text, url: act("visit"), label: "Open \(p.name)") }
                    Act(symbol: "stop.fill", color: .red, url: act("stop"), label: "Stop \(p.name)")
                } else if p.state == .stopped { Act(symbol: "play.fill", color: .green, url: act("start"), label: "Start \(p.name)") }
            }
        }
    }
}
struct ProjectsView: View {
    let s: WidgetSnapshot?
    @Environment(\.widgetFamily) private var envFamily
    var forced: WidgetFamily? = nil
    var body: some View {
        let f = forced ?? envFamily, s0 = s ?? .sample, small = f == .systemSmall, all = s0.savedCount ?? 0
        AnyView(ListWidget(header: Header(symbol: "folder.fill", color: .violet, title: "Projects", count: all == 0 ? nil : small ? "\(s0.savedUp ?? 0)/\(all)" : "\(s0.savedUp ?? 0) of \(all) running", date: s?.date, small: small),
                           items: s0.saved ?? [], most: rows(f), family: f, empty: EmptyNote(text: "Add a project in Devtop\nto start it from here", symbol: "folder.badge.plus")) { ProjectRow(p: $0, small: small, key: s0.linkKey) })
    }
}

// MARK: Agents

struct AgentsView: View {
    let s: WidgetSnapshot?
    @Environment(\.widgetFamily) private var envFamily
    var forced: WidgetFamily? = nil
    var body: some View {
        let f = forced ?? envFamily, s0 = s ?? .sample, small = f == .systemSmall, busy = s0.agents.filter(\.working).count
        AnyView(ListWidget(header: Header(symbol: "sparkles", color: .green, title: "Agents", count: s0.agents.isEmpty ? nil : small ? "\(busy)/\(s0.agents.count)" : "\(busy) working", date: s?.date, small: small),
                           items: s0.agents, most: rows(f), family: f, empty: EmptyNote(text: "No coding agents open", symbol: "sparkles"),
                           extra: f == .systemLarge ? AnyView(AgentChanges(s: s0)) : nil) { a in
            Line(url: link("agents"), title: a.project, note: small ? a.tool : "\(a.tool) · for \(age(a.since))\(a.started > 0 ? " · \(a.started) \(a.started == 1 ? "process" : "processes")" : "")", dot: small ? (a.working ? .green : .second) : nil) { Mark(symbol: "sparkles", color: a.working ? .green : .second) } tail: {
                if !small { figure(a.working ? "Working" : "Idle", a.working ? .green : .second, 11.5) }
            }
        })
    }
}

/// Under the agents in the large size: what is uncommitted in the projects they work in.
private struct AgentChanges: View {
    let s: WidgetSnapshot
    var body: some View {
        let names = Set(s.agents.map(\.project)), mine = (s.unsaved ?? []).filter { names.contains($0.name) }
        if !mine.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Uncommitted in their projects").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.second)
                Rows(items: Array(mine.prefix(4)), gap: 5) { g in
                    Line(url: link("project", ["root": g.root, "tab": "Git"]), title: g.name, note: g.branch) { Mark(symbol: g.changed > 0 ? "pencil" : "arrow.up", color: g.changed > 0 ? .orange : .blue) } tail: {
                        if g.changed > 0 { figure("\(g.changed) changed", .orange, 11.5) }
                        if g.ahead > 0 { figure("↑\(g.ahead)", .blue, 11.5) }
                    }
                }
            }
        }
    }
}

// MARK: Worth a look

private struct AlertRow: View {
    let text: String
    var lines = 2
    var body: some View {
        Go(link("overview")) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Ink.orange)
                Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.text).lineLimit(lines).frame(maxWidth: .infinity, alignment: .leading)
            }.contentShape(Rectangle())
        }
    }
}
struct AlertsView: View {
    let s: WidgetSnapshot?
    @Environment(\.widgetFamily) private var envFamily
    var forced: WidgetFamily? = nil
    var body: some View {
        let f = forced ?? envFamily, s0 = s ?? .sample, small = f == .systemSmall
        AnyView(ListWidget(header: Header(symbol: "exclamationmark.triangle.fill", color: .orange, title: "Worth a Look", count: s0.alerts.isEmpty || small ? nil : "\(s0.alerts.count)", date: s?.date, small: small),
                           items: s0.alerts, most: small ? 2 : 4, family: f, empty: EmptyNote(text: "Nothing needs you", symbol: "checkmark.circle", color: .green)) { AlertRow(text: $0, lines: small ? 3 : f == .systemMedium ? 2 : 3) })
    }
}

// MARK: Mail

struct MailView: View {
    let s: WidgetSnapshot?
    @Environment(\.widgetFamily) private var envFamily
    var forced: WidgetFamily? = nil
    var body: some View {
        let f = forced ?? envFamily, s0 = s ?? .sample, small = f == .systemSmall, new = s0.unread ?? 0
        AnyView(ListWidget(header: Header(symbol: "envelope.fill", color: .blue, title: "Mail", count: new == 0 ? nil : "\(new) new", date: s?.date, small: small),
                           items: s0.mail ?? [], most: rows(f), family: f, empty: EmptyNote(text: s0.mail == nil ? "Mail is off in Devtop" : "Mail your projects send\nis caught here", symbol: "envelope")) { m in
            Line(url: link("mail"), title: m.subject, note: small ? brief(m.date) : m.from, strong: m.unread) {
                Circle().fill(m.unread ? Ink.blue : Ink.line).frame(width: 7, height: 7)
            } tail: { if !small { figure(brief(m.date), .second, 11) } }
        })
    }
}

// MARK: Builds

struct BuildsView: View {
    let s: WidgetSnapshot?
    @Environment(\.widgetFamily) private var envFamily
    var forced: WidgetFamily? = nil
    private func look(_ b: WidgetSnapshot.Build.State) -> (String, Ink, String) {
        switch b {
        case .failed: ("xmark", .red, "Failed")
        case .running: ("arrow.triangle.2.circlepath", .blue, "Running")
        case .passed: ("checkmark", .green, "Passed")
        case .other: ("minus", .second, "Skipped")
        }
    }
    var body: some View {
        let f = forced ?? envFamily, s0 = s ?? .sample, small = f == .systemSmall, all = s0.builds ?? [], bad = all.filter { $0.state == .failed }.count
        AnyView(ListWidget(header: Header(symbol: "checkmark.seal.fill", color: bad > 0 ? .red : .green, title: "Builds", count: all.isEmpty ? nil : bad > 0 ? "\(bad) failed" : small ? nil : "All passing", date: s?.date, small: small),
                           items: all, most: rows(f), family: f, empty: EmptyNote(text: s0.gitOff == true ? "Git is off in Devtop" : s0.builds == nil ? "Reading your builds…" : "No GitHub Actions runs\non your branches", symbol: "checkmark.seal")) { b in
            let (symbol, tone, word) = look(b.state)
            Line(url: link("project", ["root": b.root, "tab": "Git"]), title: b.project, note: small ? b.workflow : "\(b.workflow) · \(b.branch) · \(brief(b.date))") { Mark(symbol: symbol, color: tone) } tail: { if !small { figure(word, tone, 11.5) } }
        })
    }
}

// MARK: Git

struct GitView: View {
    let s: WidgetSnapshot?
    @Environment(\.widgetFamily) private var envFamily
    var forced: WidgetFamily? = nil
    var body: some View {
        let f = forced ?? envFamily, s0 = s ?? .sample, small = f == .systemSmall, all = s0.unsaved ?? []
        AnyView(ListWidget(header: Header(symbol: "arrow.triangle.branch", color: .orange, title: small ? "Git" : "Uncommitted Work", count: all.isEmpty ? nil : "\(all.count)", date: s?.date, small: small),
                           items: all, most: rows(f), family: f, empty: EmptyNote(text: s0.gitOff == true ? "Git is off in Devtop" : s0.unsaved == nil ? "Reading your projects…" : "Everything is committed\nand pushed", symbol: s0.unsaved == nil ? "arrow.triangle.branch" : "checkmark.circle", color: s0.unsaved == nil ? .second : .green)) { g in
            let what = [g.changed > 0 ? "\(g.changed) changed" : nil, g.ahead > 0 ? g.changed > 0 ? "↑\(g.ahead)" : "\(g.ahead) to push" : nil].compactMap { $0 }
            Line(url: link("project", ["root": g.root, "tab": "Git"]), title: g.name, note: small ? what.joined(separator: " · ") : g.branch, noteColor: small ? .orange : .second) { Mark(symbol: g.changed > 0 ? "pencil" : "arrow.up", color: g.changed > 0 ? .orange : .blue) } tail: {
                if !small {
                    if g.changed > 0 { figure("\(g.changed) changed", .orange, 11.5) }
                    if g.ahead > 0 { figure("↑\(g.ahead)", .blue, 11.5) }
                }
            }
        })
    }
}

// MARK: Public links

struct LinksView: View {
    let s: WidgetSnapshot?
    @Environment(\.widgetFamily) private var envFamily
    var forced: WidgetFamily? = nil
    var body: some View {
        let f = forced ?? envFamily, s0 = s ?? .sample, small = f == .systemSmall, all = s0.links ?? []
        AnyView(ListWidget(header: Header(symbol: "link", color: .orange, title: "Public Links", count: all.isEmpty || small ? nil : "\(all.count)", date: s?.date, small: small),
                           items: all, most: small ? 2 : rows(f), family: f, empty: EmptyNote(text: "Nothing on this Mac\nis public", symbol: "lock", color: .green)) { l in
            Line(url: link("servers"), title: l.host, note: small ? "\(l.name) · :\(l.port)" : "\(l.name) · port \(l.port)") { if !small { Mark(symbol: "globe", color: l.live ? .orange : .second) } } tail: {
                if !small { figure(l.permanent ? "Permanent" : "Temporary", .second, 11) }
            }
        })
    }
}

// MARK: Look

private func color(_ light: UInt32, _ dark: UInt32, _ isDark: Bool) -> Color {
    let v = isDark ? dark : light
    return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
}

/// Devtop's backdrop at widget size: the same colours and glows as the app window (Theme and BackdropFill), and the
/// glass frost as a soft white wash.
struct WidgetBackdrop: View {
    let style: WidgetSnapshot.Style
    @Environment(\.colorScheme) private var scheme
    // Gradients sized in fractions of the widget rather than measured with a GeometryReader, so macOS can keep and
    // reuse the rendered widget.
    var body: some View {
        let dark = scheme == .dark, g = min(1, max(0, style.glow))
        ZStack {
            color(0xF3F5F9, 0x12151E, dark)
            if style.backdrop == "neutral" {
                LinearGradient(colors: [Color.white.opacity(dark ? 0.04 : 0.5), .clear], startPoint: .top, endPoint: .bottom)
                EllipticalGradient(colors: [Color.white.opacity(dark ? 0.07 : 0.7), .clear], center: UnitPoint(x: 0.2, y: 0.1), endRadiusFraction: 0.8)
            } else {
                // Richer than the window's own backdrop: a widget is small and sits on the wallpaper.
                let o = dark ? 0.34 + 0.36 * g : 0.16 + 0.2 * g
                if dark { Color.black.opacity(0.28) }
                EllipticalGradient(colors: [color(0x2F6FE4, 0x5B9BFF, dark).opacity(o), .clear], center: UnitPoint(x: 0.1, y: 0), endRadiusFraction: 0.9)
                EllipticalGradient(colors: [color(0x7C4DE0, 0xA98BFF, dark).opacity(o), .clear], center: UnitPoint(x: 0.98, y: 0.3), endRadiusFraction: 0.8)
                EllipticalGradient(colors: [color(0x0E9F8E, 0x3ED9C0, dark).opacity(o * 0.8), .clear], center: UnitPoint(x: 0.35, y: 1.05), endRadiusFraction: 0.8)
            }
            Color.white.opacity((dark ? 0.06 : 0.25) * min(1, max(0, style.frost)))
        }
    }
}

/// Applies the look Devtop chose for its widgets: its backdrop (or macOS's standard widget background) and its appearance.
/// The widgets' default background: solid, not glass. macOS's own widget background is Liquid Glass, and on the
/// desktop macOS dims and redraws glass in ways that left the widgets pale and their text unreadable; a solid
/// background dims cleanly and stays readable.
private struct SolidBackground: View {
    @Environment(\.colorScheme) private var scheme
    /// The app's card colour in each.
    var body: some View { color(0xFFFFFF, 0x171B25, scheme == .dark) }
}

struct DevtopLook: ViewModifier {
    let style: WidgetSnapshot.Style
    /// macOS draws desktop widgets in a dimmed (accented or vibrant) mode while an app is in front and while switching
    /// spaces, on pale glass. White text vanishes there, so the widget uses dark text in those modes.
    @Environment(\.widgetRenderingMode) private var mode
    func body(content: Content) -> some View {
        if mode != .fullColor {
            AnyView(content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped().padding(18).environment(\.colorScheme, .light).containerBackground(for: .widget) { SolidBackground() })
        } else {
            AnyView(fullColour(content))
        }
    }
    @ViewBuilder private func fullColour(_ content: Content) -> some View {
        // The backdrop is the container background, which macOS may swap for its own glass when it dims widgets on the
        // desktop (Desktop & Dock › Dim widgets on desktop).
        // Devtop's own 18-point margin on every widget and size (the configurations turn the system's off).
        let styled = content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped().padding(18).containerBackground(for: .widget) {
            if style.backdrop == "colourful" || style.backdrop == "neutral" { WidgetBackdrop(style: style) } else { SolidBackground() }
        }
        switch style.appearance {
        case "light": styled.environment(\.colorScheme, .light)
        case "dark": styled.environment(\.colorScheme, .dark)
        default: styled
        }
    }
}
extension View {
    @ViewBuilder func devtopLook(_ s: WidgetSnapshot?) -> some View { modifier(DevtopLook(style: s?.style ?? .init())) }
}

// MARK: Widgets

struct GlanceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "io.github.islandboymv.devtop.glance", provider: DevtopProvider()) { e in
            GlanceView(s: e.snapshot).devtopLook(e.snapshot).widgetURL(link("overview"))
        }
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false) // macOS otherwise draws the background see-through on the desktop, and the colours go pale
        .configurationDisplayName("Devtop")
        .description("Your Mac and your work at a glance: CPU, memory, disk and network, your projects, and what needs you.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct ProjectsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "io.github.islandboymv.devtop.projects", provider: DevtopProvider()) { e in
            ProjectsView(s: e.snapshot).devtopLook(e.snapshot).widgetURL(link("projects"))
        }
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false) // macOS otherwise draws the background see-through on the desktop, and the colours go pale
        .configurationDisplayName("Projects")
        .description("Your projects with their addresses. Start, stop or open one right from the desktop.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct ServersWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "io.github.islandboymv.devtop.servers", provider: DevtopProvider()) { e in
            ServersView(s: e.snapshot).devtopLook(e.snapshot).widgetURL(link("servers"))
        }
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false) // macOS otherwise draws the background see-through on the desktop, and the colours go pale
        .configurationDisplayName("Servers")
        .description("Running servers: local address, port, uptime, and whether your network can reach them. The larger sizes add databases.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}

struct AlertsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "io.github.islandboymv.devtop.alerts", provider: DevtopProvider()) { e in
            AlertsView(s: e.snapshot).devtopLook(e.snapshot).widgetURL(link("overview"))
        }
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false) // macOS otherwise draws the background see-through on the desktop, and the colours go pale
        .configurationDisplayName("Worth a Look")
        .description("A public port, a server left running, a runaway process: what needs you.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct MailWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "io.github.islandboymv.devtop.mail", provider: DevtopProvider()) { e in
            MailView(s: e.snapshot).devtopLook(e.snapshot).widgetURL(link("mail"))
        }
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false) // macOS otherwise draws the background see-through on the desktop, and the colours go pale
        .configurationDisplayName("Mail")
        .description("The newest mail your projects sent, caught by Devtop instead of reaching anyone.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct BuildsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "io.github.islandboymv.devtop.builds", provider: DevtopProvider()) { e in
            BuildsView(s: e.snapshot).devtopLook(e.snapshot).widgetURL(link("git"))
        }
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false) // macOS otherwise draws the background see-through on the desktop, and the colours go pale
        .configurationDisplayName("Builds")
        .description("GitHub Actions for the branch you're on in each project: failed, running or passed.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct GitWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "io.github.islandboymv.devtop.git", provider: DevtopProvider()) { e in
            GitView(s: e.snapshot).devtopLook(e.snapshot).widgetURL(link("git"))
        }
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false) // macOS otherwise draws the background see-through on the desktop, and the colours go pale
        .configurationDisplayName("Uncommitted Work")
        .description("Projects with changes to commit or commits to push, so nothing stays only on this Mac.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct LinksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "io.github.islandboymv.devtop.links", provider: DevtopProvider()) { e in
            LinksView(s: e.snapshot).devtopLook(e.snapshot).widgetURL(link("servers"))
        }
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false) // macOS otherwise draws the background see-through on the desktop, and the colours go pale
        .configurationDisplayName("Public Links")
        .description("The addresses that let anyone on the internet open a project on this Mac.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct AgentsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "io.github.islandboymv.devtop.agents", provider: DevtopProvider()) { e in
            AgentsView(s: e.snapshot).devtopLook(e.snapshot).widgetURL(link("agents"))
        }
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false) // macOS otherwise draws the background see-through on the desktop, and the colours go pale
        .configurationDisplayName("Agents")
        .description("Coding agents open now: working or idle, in which project, and what they started.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

#if !WIDGET_RENDER
/// Ends this process when its app is replaced or moved, as an update does. macOS keeps the old one running otherwise,
/// and goes on asking it which widgets there are and what they show. It starts the new one when it next needs it.
enum Replaced {
    nonisolated(unsafe) private static var sources: [DispatchSourceFileSystemObject] = []
    static func watch() {
        let ext = Bundle.main.bundleURL, app = ext.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let paths: [String] = [app.path, ext.path] + [Bundle.main.executablePath].compactMap { $0 }
        for path in paths {
            let f = open(path, O_EVTONLY)
            guard f >= 0 else { continue }
            let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: f, eventMask: [.delete, .rename, .revoke], queue: .global(qos: .userInitiated))
            s.setEventHandler { exit(0) }
            s.resume(); sources.append(s)
        }
    }
}

#endif

#if !WIDGET_RENDER
@main
#endif
struct DevtopWidgets: WidgetBundle {
    init() {
        #if !WIDGET_RENDER
        Replaced.watch()
        #endif
    }
    var body: some Widget {
        GlanceWidget()
        ProjectsWidget()
        ServersWidget()
        AlertsWidget()
        MailWidget()
        BuildsWidget()
        GitWidget()
        LinksWidget()
        AgentsWidget()
    }
}
