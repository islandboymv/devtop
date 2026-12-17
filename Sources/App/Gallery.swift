import Engine
import SwiftUI

/// Every shared component on one page, for reviewing the design system as a whole. Open it with DEVTOP_GALLERY=1
/// (it replaces the screen area; demo data only).
struct ComponentGallery: View {
    @State private var text = ""
    @State private var search = "shop"
    @State private var range = "24h"
    @State private var pick = "All projects"
    @State private var on = true
    @State private var check = false
    @State private var selected = 0
    private let services: [(String, UInt16, Bool)] = [("PostgreSQL", 5432, true), ("Redis", 6379, true), ("Mailpit", 8025, true), ("MySQL", 3306, false)]

    static var on: Bool { ProcessInfo.processInfo.environment["DEVTOP_GALLERY"] != nil }

    var body: some View {
        Screen {
            FigureStrip {
                SummaryFigure(icon: "folder", title: "Summary figure", value: "6", detail: "1 ready to start", color: Theme.cpu)
                SummaryFigure(icon: "memorychip", title: "Memory", value: "3.51 GB", detail: "most: shop-web", color: Theme.memory)
                SummaryFigure(icon: "network", title: "Ports", value: "7", detail: "listening", color: Theme.network)
                SummaryFigure(icon: "checkmark.seal", title: "Setup", value: "Ready", detail: "no ports in addresses", color: Theme.disk)
            }

            ScreenBar {
                ActionButton("Add Project…", symbol: "plus", role: .primary) {}
                ActionButton("Clone", symbol: "arrow.down.circle") {}
            } trailing: {
                MenuPicker(options: ["All projects", "Next.js", "Laravel"], selection: $pick) { $0 }
                SearchInput("Search projects", text: $search)
            }

            DetailHeader(icon: Icons.logoTile("nextdotjs", side: 48), title: "shop-web", status: ("Running", .good)) {
                Chip("link", "https://shop.test", .info)
                Chip("arrow.triangle.branch", "feature/checkout", .neutral)
                PortTag(port: 4000)
                PortTag(port: 443, secure: true)
            } actions: {
                ActionButton("Open", symbol: "safari", role: .primary) {}
                ActionButton("Editor", symbol: "chevron.left.forwardslash.chevron.right") {}
                ActionButton("Terminal", symbol: "terminal") {}
                ActionButton("Logs", symbol: "text.alignleft") {}
                Spacer()
                ActionButton("Stop", symbol: "stop.fill", role: .destructive) {}
                MoreMenu { Button("Show in Finder") {}; Button("Copy Path") {}; Divider(); Button("Remove…") {} }
            }

            HStack(alignment: .top, spacing: Metrics.gap) {
                Block(title: "Status and tags") {
                    VStack(alignment: .leading, spacing: 12) {
                        row("StatusTag") { StatusTag("Running", .good); StatusTag("Starting", .info); StatusTag("Not running", .warning); StatusTag("Failed", .critical); StatusTag("Off", .neutral) }
                        row("Boxes") { Text("Chosen").padding(8).choiceBox(true); Text("Not chosen").padding(8).choiceBox(false); Text("Crashed").padding(8).tonedBox(.critical); Text("Plain").padding(8).outlinedBox(); Spinner(); Button("A link") {}.linkAction() }
                        row("Chip") { Chip("lock.fill", "HTTPS", .good); Chip("asterisk", "Any subdomain", .neutral); Chip("exclamationmark.triangle", "Needs :8143", .warning) }
                        row("PortTag") { PortTag(port: 4000); PortTag(port: 443, secure: true); PortTag(port: 1025, label: "SMTP") }
                        row("Dot") { Dot(tone: .good); Dot(tone: .warning); Dot(tone: .critical); Dot(tone: .neutral) }
                    }.card()
                }
                Block(title: "Buttons") {
                    VStack(alignment: .leading, spacing: 12) {
                        row("Text") {
                            Button("Primary") {}.primaryAction(); Button("Secondary") {}.secondaryAction()
                            Button("Start") {}.startAction(); Button("Stop…") {}.destructiveAction()
                        }
                        row("Small") {
                            Group { Button("Primary") {}.primaryAction(); Button("Secondary") {}.secondaryAction(); Button("Stop…") {}.destructiveAction() }.smallControls()
                        }
                        row("ActionButton") { ActionButton("Open", symbol: "safari") {}; ActionButton("Logs", symbol: "text.alignleft") {}; MoreMenu { Button("More") {} } }
                        row("SquareIcon") { SquareIconButton("stop.fill", "Stop") {}; SquareIconButton("arrow.clockwise", "Restart") {}; MoreMenu { Button("More") {} } }
                        row("IconButton") { IconButton("safari", "Open") {}; IconButton("text.alignleft", "Logs") {}; IconButton("doc.on.doc", "Copy") {} }
                        row("Disabled") { Button("Primary") {}.primaryAction().disabled(true); Button("Secondary") {}.secondaryAction().disabled(true) }
                    }.card()
                }
            }

            HStack(alignment: .top, spacing: Metrics.gap) {
                Block(title: "Inputs") {
                    VStack(alignment: .leading, spacing: 12) {
                        row("TextInput") { TextInput("shop.test, *.shop.test", text: $text, monospaced: true).frame(width: 240) }
                        row("SearchInput") { SearchInput("Filter by domain", text: $search) }
                        row("MenuPicker") { MenuPicker(options: ["All projects", "Next.js", "Laravel"], selection: $pick) { $0 } }
                        row("Segments") { Segments(["1h", "24h", "7d", "30d"], selection: $range, width: 52) { $0 } }
                        row("Switch") { Toggle("Start when I log in", isOn: $on).toggleStyle(.switch) }
                        row("Checkbox") { Toggle("Also delete the certificates", isOn: $check).toggleStyle(.checkbox) }
                    }.card()
                }
                Block(title: "At a glance") {
                    VStack(spacing: 0) {
                        GlanceRow(symbol: "square.stack.3d.up", title: "Stack", value: "2 parts", action: {})
                        RowDivider()
                        GlanceRow(symbol: "link", title: "Domains", value: "shop.test", action: {})
                        RowDivider()
                        GlanceRow(symbol: "cylinder", title: "Databases", value: "PostgreSQL · shop", action: {})
                        RowDivider()
                        GlanceRow(symbol: "sparkles", title: "Agent", value: "Working", tone: .good, action: {})
                        RowDivider()
                        GlanceRow(symbol: "arrow.triangle.branch", title: "Git", value: "5 changed · ↑2")
                    }.card()
                }
            }

            Block(title: "Card with a table and details") {
                ListDetail(detailWidth: 300) {
                    SectionCard("Services", detail: "3 running", link: "Manage services") {
                        ColumnHeader(columns: [ColumnSpec(title: "Service"), ColumnSpec(title: "Status", width: 110), ColumnSpec(title: "Port", width: 150)], trailing: Metrics.rowActions)
                        ForEach(Array(services.enumerated()), id: \.offset) { i, s in
                            HoverRow(selected: selected == i, last: i == services.count - 1, action: { selected = i }) {
                                Image(systemName: "cylinder").foregroundStyle(.secondary).frame(width: 18)
                                Text(s.0).fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
                                StatusTag(s.2 ? "Running" : "Stopped", s.2 ? .good : .neutral).frame(width: 110, alignment: .leading)
                                HStack(spacing: 4) {
                                    PortTag(port: s.1)
                                    if s.0 == "Mailpit" { PortTag(port: 1025, label: "SMTP") }
                                }.frame(width: 150, alignment: .leading)
                                HStack(spacing: 6) {
                                    SquareIconButton(s.2 ? "stop.fill" : "play.fill", s.2 ? "Stop" : "Start") {}
                                    MoreMenu { Button("Open Log") {}; Button("Restart") {} }
                                }.smallControls().frame(width: Metrics.rowActions, alignment: .trailing)
                            }
                        }
                    }
                } detail: {
                    let s = services[selected]
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            Image(nsImage: Icons.symbolTile("cylinder", side: 40, color: Tone.info.color))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(s.0).font(.title3.weight(.semibold))
                                StatusTag(s.2 ? "Running" : "Stopped", s.2 ? .good : .neutral)
                            }
                        }
                        Text("Configuration").font(.headline).padding(.top, 4)
                        VStack(spacing: 0) {
                            fact("Version", Text("17.0").monospacedDigit())
                            RowDivider()
                            fact("Port", PortTag(port: s.1))
                            RowDivider()
                            fact("Used by", Text("3 projects"))
                        }
                        HStack(spacing: 8) {
                            ActionButton("Open Log", symbol: "doc.text") {}
                            ActionButton("Settings", symbol: "gearshape") {}
                        }.smallControls()
                        ActionButton("Stop \(s.0)", symbol: "stop", role: .destructive) {}.smallControls()
                    }.card()
                }
            }

            Block(title: "Tiles, notices and wells") {
                HStack(alignment: .top, spacing: Metrics.gap) {
                    ActionTile(icon: Icons.logoTile("nodedotjs", side: 30), name: "ActionTile", detail: "A small card for one thing to do, with its button pinned to the bottom.") {
                        ActionButton("Copy export", symbol: "doc.on.doc") {}.smallControls()
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Notice(symbol: "exclamationmark.triangle", tone: .warning, title: "Notice", text: "Something worth a look, with what to do about it.")
                        Text("npm run dev -- -p 4000\n▲ Next.js 16 ready on http://localhost:4000").font(.caption.monospaced())
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading).well()
                    }.card()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Floating surface").font(.headline)
                        Text("The ⌘K palette and other panels over the window.").font(.caption).foregroundStyle(.secondary)
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).floatingSurface(cornerRadius: 14)
                }
            }
        }
    }

    private func fact<V: View>(_ k: String, _ v: V) -> some View {
        HStack { Text(k).foregroundStyle(.secondary); Spacer(); v }.font(.callout).padding(.vertical, 8)
    }

    private func row<C: View>(_ name: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(name).font(.caption.weight(.medium)).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
            FlowChips { c() }
        }
    }
}
