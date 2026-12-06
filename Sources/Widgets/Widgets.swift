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
        completion(DevtopEntry(date: .now, snapshot: context.isPreview ? .sample : WidgetSnapshot.read() ?? .sample))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<DevtopEntry>) -> Void) {
        completion(Timeline(entries: [DevtopEntry(date: .now, snapshot: WidgetSnapshot.read())], policy: .after(.now.addingTimeInterval(300))))
    }
}

extension WidgetSnapshot {
    /// What the widget gallery shows before Devtop has written anything.
    static let sample: WidgetSnapshot = {
        var s = base; s.down = 772_000; s.up = 197_000; s.diskUsed = 582_000_000_000; s.diskTotal = 994_000_000_000
        return s
    }()
    private static let base = WidgetSnapshot(date: .now, cpu: 24, memoryUsed: 21 << 30, memoryTotal: 32 << 30, pressure: 1,
        servers: [.init(project: "shop-web", framework: "Next.js", port: 4000, exposed: false, since: .now.addingTimeInterval(-8280), cpu: 6.2, memory: 860 << 20),
                  .init(project: "blog", framework: "Astro", port: 4001, exposed: true, since: .now.addingTimeInterval(-3120), cpu: 1.4, memory: 230 << 20),
                  .init(project: "shop-api", framework: "Laravel", port: 8100, exposed: false, since: .now.addingTimeInterval(-8160), cpu: 1.1, memory: 97 << 20),
                  .init(project: "ml-api", framework: "FastAPI", port: 8103, exposed: false, since: .now.addingTimeInterval(-9600), cpu: 1.3, memory: 210 << 20)],
        projects: [.init(name: "shop-web", cpu: 16, memory: 1_900 << 20, branch: "feature/checkout", changed: 5, ahead: 2, ports: [4000]),
                   .init(name: "ml-api", cpu: 6.6, memory: 520 << 20, branch: "main", changed: 0, ports: [8103]),
                   .init(name: "mobile", cpu: 2.1, memory: 420 << 20, branch: "release/2.4", changed: 0, ahead: 1, ports: [4002]),
                   .init(name: "blog", cpu: 1.6, memory: 390 << 20, branch: "main", changed: 0, ports: [4001])],
        alerts: ["Port 4000 is public at https://shop-preview.ngrok.app", "http.server was left running"],
        agents: [.init(tool: "Codex", project: "shop-web", working: true, since: .now.addingTimeInterval(-2640), started: 2),
                 .init(tool: "Aider", project: "ml-api", working: true, since: .now.addingTimeInterval(-720), started: 1),
                 .init(tool: "Gemini CLI", project: "blog", working: false, since: .now.addingTimeInterval(-5700), started: 0)])
}

/// "1.86 GB", "520 MB": the same as Devtop's own screens.
private func bytes(_ b: UInt64) -> String {
    let mb = Double(b) / 1_048_576
    return mb >= 1024 ? String(format: "%.2f GB", mb / 1024) : String(format: "%.0f MB", mb)
}
private func link(_ screen: String, _ q: String? = nil) -> URL {
    var c = URLComponents(); c.scheme = "devtop"; c.host = screen
    if let q { c.queryItems = [URLQueryItem(name: "q", value: q)] }
    return c.url!
}
/// A server's framework logo, saved by Devtop beside the summary.
private struct ServerIcon: View {
    let name: String?
    var body: some View {
        if let name, let image = NSImage(contentsOfFile: WidgetSnapshot.iconFolder + "/" + name) {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: 16, height: 16)
        } else {
            Image(systemName: "server.rack").font(.caption).foregroundStyle(.secondary).frame(width: 16, height: 16)
        }
    }
}
private func percent(_ v: Double) -> String { String(format: "%.0f%%", v) }

/// "as of 23:41", or a note to open Devtop when there is nothing yet.
private struct Freshness: View {
    let snapshot: WidgetSnapshot?
    var body: some View {
        if let s = snapshot { Text("as of \(s.date.formatted(date: .omitted, time: .shortened))").font(.caption2).foregroundStyle(.secondary) }
        else { Text("Open Devtop to start").font(.caption2).foregroundStyle(.secondary) }
    }
}

// MARK: Design
//
// The app's language at widget size: a coloured symbol tile beside each title, rows as soft glass tiles, framework
// logos, and small bars for CPU and memory. Every size fills its space: fewer items get bigger, richer tiles.

private let blue = Color(red: 0.36, green: 0.61, blue: 1), orange = Color(red: 1, green: 0.62, blue: 0.27)
private let violet = Color(red: 0.66, green: 0.55, blue: 1), teal = Color(red: 0.24, green: 0.85, blue: 0.75)

/// "2h 15m", "44m", "3d".
private func age(_ d: Date?) -> String {
    guard let d else { return "" }
    let m = max(0, Int(Date().timeIntervalSince(d) / 60))
    return m < 60 ? "\(m)m" : m < 1440 ? "\(m / 60)h \(m % 60)m" : "\(m / 1440)d \(m % 1440 / 60)h"
}
private func memoryShare(_ s: WidgetSnapshot) -> Double { Double(s.memoryUsed) / Double(max(1, s.memoryTotal)) }
/// "feature/checkout · 5 changed · ↑2".
private func gitLine(_ p: WidgetSnapshot.Project) -> String {
    [p.branch, p.changed > 0 ? "\(p.changed) changed" : nil, p.ahead > 0 ? "↑\(p.ahead)" : nil].compactMap { $0 }.joined(separator: " · ")
}

/// Opens Devtop on click. (A plain view when rendering previews: the image renderer can't draw links.)
private struct Go: View {
    let url: URL
    let content: AnyView
    init<C: View>(url: URL, @ViewBuilder content: () -> C) { self.url = url; self.content = AnyView(content()) }
    var body: some View {
        #if WIDGET_RENDER
        content
        #else
        Link(destination: url) { content }
        #endif
    }
}

/// A soft glass tile behind a row, as the app's cards.
// Kept shallow on purpose: WidgetKit lays widgets out on a thread with a small stack, and every modifier layer costs
// several large frames. Text is styled with Text's own modifiers (which return Text, adding no layer), and each
// decoration is one padding and one background view.
private struct TileShape: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.10))
            RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
        }
    }
}
extension View {
    fileprivate func tile() -> some View { padding(EdgeInsets(top: 5, leading: 9, bottom: 5, trailing: 9)).background(TileShape()) }
}

/// The widget's title: a coloured symbol tile, the name, a count, and when the figures are from.
private struct Header: View {
    let symbol: String, color: Color, title: String
    var count: Int? = nil
    var snapshot: WidgetSnapshot?
    var fresh = true
    /// Alerts shown as an orange badge in place of the time (the small overview).
    var badge: Int? = nil
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(LinearGradient(colors: [color.opacity(0.95), color.opacity(0.7)], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            if let count { Text("\(count)").font(.system(size: 14)).foregroundStyle(.secondary) }
            Spacer(minLength: 4)
            if let badge, badge > 0 { Chip(text: "⚠ \(badge)", color: orange) } else if fresh { Freshness(snapshot: snapshot) }
        }
    }
}

/// The one row the small widgets use: an icon, a name, one figure on the right.
private struct SmallRow<Icon: View>: View {
    let url: URL, title: String, value: String, color: Color
    var mono = true
    @ViewBuilder let icon: Icon
    var body: some View {
        Go(url: url) {
            HStack(spacing: 7) {
                icon
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Spacer(minLength: 4)
                if !value.isEmpty {
                    Text(value).font(mono ? .system(size: 11, weight: .semibold, design: .monospaced) : .system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(color).lineLimit(1).fixedSize()
                }
            }
            .padding(.vertical, 2)
        }
    }
}

/// A thin bar for a share of something.
private struct Bar: View {
    let value: Double, color: Color
    var body: some View {
        // No GeometryReader (it keeps macOS from reusing the widget's stored image): the fill is the track scaled.
        Capsule().fill(color.opacity(0.26)).frame(height: 4)
            .overlay(alignment: .leading) {
                Capsule().fill(color).frame(height: 4).scaleEffect(x: max(0.03, min(1, value)), anchor: .leading)
            }
    }
}

/// A logo Devtop saved, or a symbol when there is none.
private struct Logo: View {
    let name: String?, fallback: String
    var size: CGFloat = 18
    /// The project or service name, for a coloured initial when there is no logo.
    var title: String = ""
    var body: some View {
        if let name, let image = NSImage(contentsOfFile: WidgetSnapshot.iconFolder + "/" + name) {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
                .padding(3).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.09)))
        } else {
            // A coloured initial, the colour fixed per name so a project keeps it.
            let palette: [Color] = [blue, violet, teal, orange, .pink, .green]
            let c = palette[abs(title.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) }) % palette.count]
            Text(title.first.map { String($0).uppercased() } ?? "•").font(.system(size: size * 0.62, weight: .bold, design: .rounded)).foregroundStyle(.white)
                .frame(width: size + 6, height: size + 6)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(c.gradient))
        }
    }
}

private struct Ring: View {
    let value: Double, color: Color, label: String
    var size: CGFloat = 58
    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(color.opacity(0.28), lineWidth: 6)
                Circle().trim(from: 0, to: min(1, max(0.01, value))).stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90))
                Text(percent(value * 100)).font(.system(size: size * 0.26, weight: .bold, design: .rounded)).monospacedDigit()
            }.frame(width: size, height: size)
            Text(label).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
        }
    }
}

/// A small coloured capsule: ":4000", "Network", "5 changed".
private struct Chip: View {
    let text: String, color: Color
    var mono = false
    var body: some View {
        Text(text).font(mono ? .system(size: 10.5, weight: .semibold, design: .monospaced) : .system(size: 10, weight: .semibold)).foregroundStyle(color)
            .padding(EdgeInsets(top: 1.5, leading: 6, bottom: 1.5, trailing: 6))
            .background(Capsule().fill(color.opacity(0.24)))
    }
}

// MARK: Rows
//
// Rows sit straight on the widget, as in Apple's own widgets, with one clear figure each (the port, the memory) and
// hairlines between them. No boxes inside the box.

/// A hairline between rows.
private struct Hairline: View { var body: some View { Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 0.5) } }

private struct ServerRow: View {
    let v: WidgetSnapshot.Server
    var rich = false
    var body: some View {
        Go(url: link("processes", "port:\(v.port)")) {
            HStack(spacing: 9) {
                Logo(name: v.icon, fallback: "server.rack", size: rich ? 20 : 16, title: v.project)
                VStack(alignment: .leading, spacing: 1) {
                    Text(v.project).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(rich ? "\(v.framework) · up \(age(v.since)) · \(percent(v.cpu)) · \(bytes(v.memory))" : "\(v.framework) · up \(age(v.since))")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if v.exposed { Image(systemName: "wifi").font(.system(size: 10, weight: .semibold)).foregroundStyle(orange) }
                Text(":\(String(v.port))").font(.system(size: rich ? 15 : 13, weight: .bold, design: .monospaced)).foregroundStyle(blue).fixedSize()
            }
            .padding(.vertical, rich ? 5 : 3)
        }
    }
}

private struct ProjectRow: View {
    let p: WidgetSnapshot.Project, top: UInt64
    var rich = false
    var body: some View {
        Go(url: link("projects", p.name)) {
            HStack(spacing: 9) {
                Logo(name: p.icon, fallback: "folder.fill", size: 16, title: p.name)
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(gitLine(p).isEmpty ? (p.framework ?? "") : gitLine(p)).font(.system(size: 10.5))
                        .foregroundStyle(p.changed + p.ahead > 0 ? orange : .secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(bytes(p.memory)).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(orange)
                    Text("\(percent(p.cpu)) CPU\(p.ports.first.map { " · :\($0)" } ?? "")").font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 3)
        }
    }
}

private struct AgentRow: View {
    let a: WidgetSnapshot.Agent
    var body: some View {
        Go(url: link("agents")) {
            HStack(spacing: 9) {
                Image(systemName: "sparkles").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 22, height: 22).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill((a.working ? Color.green : Color.gray).gradient))
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.project).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text("\(a.tool) · for \(age(a.since))\(a.started > 0 ? " · started \(a.started)" : "")").font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(a.working ? "Working" : "Idle").font(.system(size: 11, weight: .semibold)).foregroundStyle(a.working ? Color.green : Color.secondary)
            }
            .padding(.vertical, 3)
        }
    }
}

private struct AlertRow: View {
    let text: String
    var body: some View {
        Go(url: link("overview")) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(orange).padding(.top, 1)
                Text(text).font(.system(size: 12, weight: .medium)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 3)
        }
    }
}

/// Rows with hairlines between them.
private struct Rows<Item, Row: View>: View {
    let items: [Item]
    let row: (Item) -> Row
    var body: some View {
        VStack(spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                if i > 0 { Hairline() }
                row(item)
            }
        }
    }
}

private struct ServiceChips: View {
    let services: [WidgetSnapshot.Service]
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Databases and services").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                ForEach(Array(services.prefix(3).enumerated()), id: \.offset) { _, v in
                    HStack(spacing: 5) {
                        Logo(name: v.icon, fallback: "cylinder.split.1x2", size: 12, title: v.name)
                        Text(v.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                        Text(":\(String(v.port))").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(blue)
                    }
                }
            }
        }
    }
}

/// A big number over a label: the strip at the top of large widgets.
private struct Figure: View {
    let value: String, label: String, color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(size: 24, weight: .bold, design: .rounded)).foregroundStyle(color)
            Text(label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct EmptyNote: View {
    let text: String, symbol: String
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(.secondary)
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Devtop (overview)

/// "754 KB/s".
private func rate(_ v: Double) -> String { v >= 1_048_576 ? String(format: "%.1f MB/s", v / 1_048_576) : String(format: "%.0f KB/s", v / 1024) }
/// "754K", "1.2M": a rate short enough for a widget row (per second is implied by the Network label).
private func short(_ v: Double) -> String { v >= 1_048_576 ? String(format: "%.1fM", v / 1_048_576) : String(format: "%.0fK", v / 1024) }
private func diskShare(_ s: WidgetSnapshot) -> Double { Double(s.diskUsed) / Double(max(1, s.diskTotal)) }

/// One system figure: symbol and label, the value on the right, a thin bar below. Network has no bar, two values.
private struct Metric: View {
    let symbol: String, label: String, value: String, share: Double?, color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(color).frame(width: 13)
                Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(value).font(.system(size: 12, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
            }
            if let share { Bar(value: share, color: color) } else { Color.clear.frame(height: 4) }
        }
    }
}

private struct Metrics: View {
    let s: WidgetSnapshot
    var columns = 1
    /// Small widget: a shorter network label so the figures fit.
    var compact = false
    var body: some View {
        let items: [Metric] = [
            Metric(symbol: "cpu", label: "CPU", value: percent(s.cpu), share: s.cpu / 100, color: blue),
            Metric(symbol: "memorychip", label: "Memory", value: percent(memoryShare(s) * 100), share: memoryShare(s), color: s.pressure >= 4 ? .red : orange),
            Metric(symbol: "internaldrive", label: "Disk", value: percent(diskShare(s) * 100), share: diskShare(s), color: teal),
            Metric(symbol: "arrow.up.arrow.down", label: compact ? "Net" : "Network", value: "↓\(short(s.down)) ↑\(short(s.up))", share: nil, color: violet),
        ]
        if columns == 2 {
            Grid(horizontalSpacing: 18, verticalSpacing: 10) {
                GridRow { items[0]; items[1] }
                GridRow { items[2]; items[3] }
            }
        } else {
            VStack(spacing: 4) { ForEach(0..<items.count, id: \.self) { items[$0] } }
        }
    }
}

/// A count with its label, for the right side of the medium overview.
private struct Stat: View {
    let value: Int, label: String, color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(value)").font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(value == 0 && color == orange ? .secondary : color)
            Text(label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct GlanceView: View {
    let s: WidgetSnapshot?
    @Environment(\.widgetFamily) private var envFamily
    /// Only for rendering previews outside a widget host (scripts/render-widgets.swift); real widgets use their own size.
    var forced: WidgetFamily? = nil
    private var family: WidgetFamily { forced ?? envFamily }
    // Each size is type-erased, keeping the view types shallow.
    var body: some View {
        switch family {
        case .systemSmall: AnyView(small)
        case .systemMedium: AnyView(medium)
        default: AnyView(large)
        }
    }
    private var snap: WidgetSnapshot { s ?? .sample }
    private var title: some View {
        HStack(spacing: 6) {
            Text("Devtop").font(.system(size: 14, weight: .semibold))
            Spacer(minLength: 4)
            if !snap.alerts.isEmpty { Chip(text: "⚠ \(snap.alerts.count)", color: orange) } else { Freshness(snapshot: s) }
        }
    }
    private var small: some View {
        VStack(alignment: .leading, spacing: 8) {
            Header(symbol: "gauge.with.dots.needle.33percent", color: blue, title: "Devtop", snapshot: s, fresh: false, badge: snap.alerts.count)
            Metrics(s: snap, compact: true)
            Spacer(minLength: 0)
        }
    }
    private var medium: some View {
        let s = snap
        return VStack(alignment: .leading, spacing: 8) {
            Header(symbol: "gauge.with.dots.needle.33percent", color: blue, title: "Devtop", snapshot: self.s)
            HStack(alignment: .top, spacing: 18) {
                Metrics(s: s).frame(maxWidth: .infinity)
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                    GridRow { Stat(value: s.servers.count, label: "servers", color: blue); Stat(value: s.projects.count, label: "projects", color: violet) }
                    GridRow { Stat(value: s.agents.filter(\.working).count, label: "working", color: .green); Stat(value: s.alerts.count, label: "alerts", color: orange) }
                }.frame(width: 130)
            }
            Spacer(minLength: 0)
        }
    }
    private var large: some View {
        let s = snap, busy = s.agents.filter(\.working)
        let rows = s.alerts.isEmpty ? 4 : 3
        let agentRows = min(busy.count, rows >= 4 ? 2 : 1), serverRows = min(s.servers.count, rows - agentRows)
        return VStack(alignment: .leading, spacing: 9) {
            Header(symbol: "gauge.with.dots.needle.33percent", color: blue, title: "Devtop", snapshot: self.s)
            Metrics(s: s, columns: 2)
            Hairline()
            if let a = s.alerts.first { AlertRow(text: a); Hairline() }
            Rows(items: Array(s.servers.prefix(serverRows))) { ServerRow(v: $0) }
            if !busy.isEmpty, rows - serverRows > 0 { Hairline(); Rows(items: Array(busy.prefix(rows - serverRows))) { AgentRow(a: $0) } }
            Spacer(minLength: 0)
        }
    }
}

// MARK: Servers

struct ServersView: View {
    let s: WidgetSnapshot?
    @Environment(\.widgetFamily) private var envFamily
    /// Only for rendering previews outside a widget host (scripts/render-widgets.swift); real widgets use their own size.
    var forced: WidgetFamily? = nil
    private var family: WidgetFamily { forced ?? envFamily }
    var body: some View { AnyView(content) }
    @ViewBuilder private var content: some View {
        let s = s ?? .sample
        VStack(alignment: .leading, spacing: 8) {
            Header(symbol: "network", color: blue, title: "Servers", count: s.servers.count, snapshot: self.s, fresh: family != .systemSmall)
            if s.servers.isEmpty { EmptyNote(text: "No dev servers running", symbol: "network") }
            switch family {
            case .systemSmall:
                Rows(items: Array(s.servers.prefix(3))) { v in
                    SmallRow(url: link("processes", "port:\(v.port)"), title: v.project, value: ":\(v.port)", color: blue) { Logo(name: v.icon, fallback: "server.rack", size: 13, title: v.project) }
                }
                Spacer(minLength: 0)
            case .systemMedium:
                // Two rows fit the height with the margins; the header counts the rest.
                Rows(items: Array(s.servers.prefix(2))) { ServerRow(v: $0) }
                Spacer(minLength: 0)
            case .systemExtraLarge:
                // Two columns of servers, then databases and services across the bottom.
                // Servers on the left, databases and services on the right.
                HStack(alignment: .top, spacing: 26) {
                    Rows(items: Array(s.servers.prefix(6))) { ServerRow(v: $0, rich: true) }.frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Databases and services").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        Rows(items: Array(s.services.prefix(6))) { v in
                            SmallRow(url: link("services"), title: v.name, value: ":\(v.port)", color: blue) { Logo(name: v.icon, fallback: "cylinder.split.1x2", size: 13, title: v.name) }
                        }
                    }.frame(maxWidth: .infinity)
                }
                Spacer(minLength: 0)
            default:
                // Large: servers as full tiles while they fit, then databases and services below.
                let rich = s.servers.count <= 3
                Rows(items: Array(s.servers.prefix(rich ? 4 : 7))) { ServerRow(v: $0, rich: rich) }
                if !s.services.isEmpty, s.servers.count <= 4 { ServiceChips(services: Array(s.services.prefix(s.servers.count <= 2 ? 6 : s.servers.count == 3 ? 4 : 2))) }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: Projects

struct ProjectsView: View {
    let s: WidgetSnapshot?
    @Environment(\.widgetFamily) private var envFamily
    /// Only for rendering previews outside a widget host (scripts/render-widgets.swift); real widgets use their own size.
    var forced: WidgetFamily? = nil
    private var family: WidgetFamily { forced ?? envFamily }
    var body: some View { AnyView(content) }
    @ViewBuilder private var content: some View {
        let s = s ?? .sample, top = s.projects.map(\.memory).max() ?? 1
        VStack(alignment: .leading, spacing: 8) {
            Header(symbol: "folder.fill", color: violet, title: "Projects", count: s.projects.count, snapshot: self.s, fresh: family != .systemSmall)
            if s.projects.isEmpty { EmptyNote(text: "No projects running", symbol: "folder") }
            if family == .systemSmall {
                Rows(items: Array(s.projects.prefix(3))) { p in
                    SmallRow(url: link("projects", p.name), title: p.name, value: bytes(p.memory), color: orange, mono: false) { Logo(name: p.icon, fallback: "folder.fill", size: 13, title: p.name) }
                }
                Spacer(minLength: 0)
            } else {
                let n = family == .systemLarge ? 6 : 2
                Rows(items: Array(s.projects.prefix(n))) { ProjectRow(p: $0, top: top) }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: Agents

struct AgentsView: View {
    let s: WidgetSnapshot?
    @Environment(\.widgetFamily) private var envFamily
    /// Only for rendering previews outside a widget host (scripts/render-widgets.swift); real widgets use their own size.
    var forced: WidgetFamily? = nil
    private var family: WidgetFamily { forced ?? envFamily }
    var body: some View { AnyView(content) }
    @ViewBuilder private var content: some View {
        let s = s ?? .sample, working = s.agents.filter(\.working).count
        VStack(alignment: .leading, spacing: 8) {
            Header(symbol: "sparkles", color: .green, title: "Agents", count: s.agents.count, snapshot: self.s, fresh: family != .systemSmall)
            if s.agents.isEmpty { EmptyNote(text: "No coding agents running", symbol: "sparkles") }
            if family == .systemSmall {
                // Working agents first.
                Rows(items: Array(s.agents.sorted { $0.working && !$1.working }.prefix(3))) { a in
                    SmallRow(url: link("agents"), title: a.project, value: "", color: .green) {
                        Circle().fill(a.working ? Color.green : Color.secondary.opacity(0.5)).frame(width: 7, height: 7).frame(width: 19)
                    }
                }
                Spacer(minLength: 0)
            } else {
                if family == .systemLarge, !s.agents.isEmpty {
                    // The day at a glance, as at the top of Devtop's Agents screen.
                    HStack(spacing: 8) {
                        Figure(value: "\(working)", label: "working", color: .green)
                        Figure(value: "\(s.agents.count - working)", label: "idle", color: .secondary)
                        Figure(value: "\(s.agents.reduce(0) { $0 + $1.started })", label: "started", color: violet)
                    }
                }
                Rows(items: Array(s.agents.prefix(family == .systemLarge ? 5 : 2))) { AgentRow(a: $0) }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: Worth a look

struct AlertsView: View {
    let s: WidgetSnapshot?
    @Environment(\.widgetFamily) private var envFamily
    /// Only for rendering previews outside a widget host (scripts/render-widgets.swift); real widgets use their own size.
    var forced: WidgetFamily? = nil
    private var family: WidgetFamily { forced ?? envFamily }
    var body: some View { AnyView(content) }
    @ViewBuilder private var content: some View {
        let s = s ?? .sample
        VStack(alignment: .leading, spacing: 8) {
            Header(symbol: "exclamationmark.triangle.fill", color: orange, title: family == .systemSmall ? "Alerts" : "Worth a Look", count: s.alerts.isEmpty || family == .systemSmall ? nil : s.alerts.count, snapshot: self.s, fresh: family != .systemSmall)
            if s.alerts.isEmpty { EmptyNote(text: "Nothing needs you", symbol: "checkmark.circle") }
            Rows(items: Array(s.alerts.prefix(family == .systemSmall ? 2 : 3))) { AlertRow(text: $0) }
            Spacer(minLength: 0)
        }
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
    var body: some View { scheme == .dark ? Color(white: 0.11) : Color(white: 0.97) }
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
        .configurationDisplayName("Devtop")
        .description("Your Mac at a glance, as on Overview: CPU, memory, disk and network, with your servers, agents and anything worth a look.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct ServersWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "io.github.islandboymv.devtop.servers", provider: DevtopProvider()) { e in
            ServersView(s: e.snapshot).devtopLook(e.snapshot).widgetURL(link("servers"))
        }
        .contentMarginsDisabled()
        .configurationDisplayName("Servers")
        .description("Your running dev servers: project, framework, port, uptime, and whether your network can reach them.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}

struct ProjectsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "io.github.islandboymv.devtop.projects", provider: DevtopProvider()) { e in
            ProjectsView(s: e.snapshot).devtopLook(e.snapshot).widgetURL(link("projects"))
        }
        .contentMarginsDisabled()
        .configurationDisplayName("Projects")
        .description("Running projects: CPU, memory, ports, branch, uncommitted files and unpushed commits.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct AlertsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "io.github.islandboymv.devtop.alerts", provider: DevtopProvider()) { e in
            AlertsView(s: e.snapshot).devtopLook(e.snapshot).widgetURL(link("overview"))
        }
        .contentMarginsDisabled()
        .configurationDisplayName("Worth a Look")
        .description("A public port, a server left running, a runaway process: what needs you.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct AgentsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "io.github.islandboymv.devtop.agents", provider: DevtopProvider()) { e in
            AgentsView(s: e.snapshot).devtopLook(e.snapshot).widgetURL(link("agents"))
        }
        .contentMarginsDisabled()
        .configurationDisplayName("Agents")
        .description("Coding agents running now: working or idle, in which project, and what they started.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

#if !WIDGET_RENDER
@main
#endif
struct DevtopWidgets: WidgetBundle {
    var body: some Widget {
        GlanceWidget()
        ServersWidget()
        ProjectsWidget()
        AgentsWidget()
        AlertsWidget()
    }
}
