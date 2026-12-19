import AppKit
import SwiftUI

// The small scenes What's New plays, one per highlight. Each is drawn from the time since it began and nothing else, so
// it looks the same every time, can rest on its last frame, and needs no state or timers of its own.

/// Where a scene is in time, with the few curves the scenes share.
struct SceneClock {
    let t: Double
    /// 0 → 1 from `at`, slowing into place.
    func ease(_ at: Double, _ d: Double = 0.45) -> Double { let x = min(1, max(0, (t - at) / d)); return 1 - pow(1 - x, 3) }
    /// 0 → 1 from `at`, a little past 1 and back.
    func pop(_ at: Double, _ d: Double = 0.5) -> Double {
        let x = min(1, max(0, (t - at) / d)); guard x > 0 else { return 0 }
        return 1 + 2.7 * pow(x - 1, 3) + 1.7 * pow(x - 1, 2)
    }
    func line(_ at: Double, _ d: Double) -> Double { min(1, max(0, (t - at) / d)) }
    func on(_ at: Double) -> Bool { t >= at }
    /// Text typed a letter at a time, with a cursor until it's done.
    func typed(_ s: String, _ at: Double, perSecond: Double = 26) -> String {
        guard t >= at else { return "" }
        let n = Int((t - at) * perSecond)
        return n >= s.count ? s : String(s.prefix(n)) + "▍"
    }
}

private extension View {
    func enter(_ p: Double, y: CGFloat = 14, x: CGFloat = 0) -> some View { opacity(min(1, p * 1.4)).offset(x: (1 - p) * x, y: (1 - p) * y) }
    func popIn(_ p: Double) -> some View { opacity(min(1, p * 2)).scaleEffect(0.6 + 0.4 * p) }
    /// A little window or card on the stage.
    func prop(_ radius: CGFloat = 10) -> some View {
        background(Color(nsColor: Theme.card), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color(nsColor: Theme.controlBorder)))
            .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
    }
}

enum WhatsNewScene: String, CaseIterable {
    case mcp, agents, crash, git, https, tests, database, mail, flow, widgets
    case run // only in the setup guide
    /// How long it plays before it rests on its last frame.
    static let length = 4.6
}

/// The ground every scene stands on: its colour, and a grid of dots that lights up in a ring as `spread` goes 0 → 1.
struct StageGround<Content: View>: View {
    let tint: NSColor, size: CGSize
    var spread = 1.0
    @ViewBuilder var content: Content
    var body: some View {
        let tint = Color(nsColor: tint), shape = RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
        ZStack {
            tint.opacity(0.13)
            Canvas { g, s in
                let c = CGPoint(x: s.width / 2, y: s.height / 2), front = spread * (hypot(s.width, s.height) / 2 + 80)
                for x in stride(from: 11.0, to: s.width, by: 22) { for y in stride(from: 13.0, to: s.height, by: 22) {
                    let near = max(0, 1 - abs(hypot(x - c.x, y - c.y) - front) / 60), r = 1 + 1.6 * near
                    g.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(tint.opacity(0.16 + 0.7 * near)))
                } }
            }
            content
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(tint.opacity(0.45)))
    }
}

/// Plays a highlight's scene by itself, `repeats` times, then rests on its last frame. Give it a new `id` to start over.
struct ScenePlayer: View {
    let highlight: WhatsNewHighlight
    var size = WhatsNewStage.drawn
    var scale = 1.0
    var site = "bakery"
    var repeats = 1
    var ended: () -> Void = {}
    @State private var began = Date()
    @State private var resting = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let still = resting || reduceMotion
        TimelineView(.animation(minimumInterval: 1 / 60, paused: still)) { c in
            WhatsNewStage(highlight: highlight, clock: SceneClock(t: still ? WhatsNewScene.length : min(WhatsNewScene.length, max(0, c.date.timeIntervalSince(began)))),
                          size: size, scale: scale, site: site)
        }
        .task {
            guard !reduceMotion else { return }
            for _ in 0..<repeats {
                began = Date(); resting = false
                try? await Task.sleep(for: .seconds(WhatsNewScene.length))
                guard !Task.isCancelled else { return }
                resting = true
                try? await Task.sleep(for: .seconds(1.6))
                guard !Task.isCancelled else { return }
            }
            ended()
        }
    }
}

/// Slides up into place when it first appears, `order` steps after the first of its kind.
private struct Arrives: ViewModifier {
    let order: Int
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.opacity(here || reduceMotion ? 1 : 0).offset(y: here || reduceMotion ? 0 : 18)
            .onAppear { withAnimation(.spring(duration: 0.5, bounce: 0.25).delay(0.08 + Double(min(order, 12)) * 0.045)) { here = true } }
    }
}
extension View { func arrives(_ order: Int = 0) -> some View { modifier(Arrives(order: order)) } }

/// The stage: the highlight's colour, a grid of dots, and its scene.
struct WhatsNewStage: View {
    let highlight: WhatsNewHighlight
    let clock: SceneClock
    /// A server's dot beating, one after another, settling once the scene has played. Split out so the compiler
    /// doesn't have to type-check it inside the view.
    static func pulse(_ clock: SceneClock, _ i: Int) -> CGFloat {
        let beat: Double = max(0, sin(clock.t * 4 - Double(i)))
        let left: Double = 1 - clock.line(3.6, 1)
        return CGFloat(1 + 0.5 * beat * left)
    }
    /// The scenes are drawn at this size; `size` and `scale` fit them to where they play.
    static let drawn = CGSize(width: 470, height: 270)
    var size = Self.drawn
    var scale = 1.0
    /// The project the scene is about: made up, or one of the user's own in the setup guide.
    var site = "bakery"
    var body: some View {
        StageGround(tint: highlight.tint, size: size, spread: clock.line(0, 1.3)) {
            scene.frame(width: Self.drawn.width, height: Self.drawn.height).scaleEffect(scale).frame(width: size.width, height: size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var scene: some View {
        switch highlight.scene {
        case .mcp: mcp
        case .agents: agents
        case .crash: crash
        case .git: git
        case .https: https
        case .tests: tests
        case .database: database
        case .mail: mail
        case .flow: flow
        case .widgets: widgets
        case .run: run
        case nil: icon
        }
    }

    private func bar(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 6) {
            ForEach([Tone.critical, .warning, .good].indices, id: \.self) { i in
                Circle().fill(Color(nsColor: [Tone.critical, .warning, .good][i].color)).frame(width: 7, height: 7)
            }
            Image(systemName: symbol).font(.caption2).foregroundStyle(.secondary).padding(.leading, 4)
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }.padding(.horizontal, 10).frame(height: 24)
    }

    // MARK: Connecting with MCP

    private var mcp: some View {
        let joined = clock.ease(1.1, 0.5), on = clock.on(1.5), tint = Color(nsColor: highlight.tint)
        let tools: [(String, String)] = [("play.fill", "Projects"), ("doc.text", "Logs"), ("number", "Ports"), ("lock.fill", "Domains"), ("envelope.fill", "Mail"), ("cylinder.split.1x2", "Databases"), ("checkmark.seal", "Tests"), ("slider.horizontal.3", "Settings")]
        return VStack(spacing: 16) {
            HStack(spacing: 0) {
                VStack(spacing: 8) { Image(systemName: "terminal.fill").font(.system(size: 26)).foregroundStyle(tint); Text("Your agent").font(.callout.weight(.semibold)) }
                    .frame(width: 112, height: 88).prop(14).offset(x: -26 * (1 - joined)).enter(clock.ease(0))
                VStack(spacing: 5) {
                    Text("MCP").font(.caption.weight(.bold)).foregroundStyle(on ? tint : .secondary)
                    ZStack {
                        Capsule().fill(Color.secondary.opacity(0.25)).frame(height: 4)
                        Capsule().fill(tint).frame(height: 4).scaleEffect(x: joined)
                        // Questions go over and answers come back.
                        if on { ForEach(0..<2, id: \.self) { i in Circle().fill(tint).frame(width: 9, height: 9).offset(x: 38 * sin(clock.t * 2.6 + Double(i) * .pi)) } }
                    }.frame(width: 96, height: 12)
                    Text(on ? "connected" : "").font(.caption2).foregroundStyle(Color(nsColor: Tone.good.color))
                }.frame(width: 96).opacity(clock.ease(0.4))
                VStack(spacing: 8) { Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 36, height: 36); Text("Devtop").font(.callout.weight(.semibold)) }
                    .frame(width: 112, height: 88).prop(14).offset(x: 26 * (1 - joined)).enter(clock.ease(0.1))
            }
            VStack(spacing: 8) {
                ForEach(0..<2, id: \.self) { r in
                    HStack(spacing: 8) {
                        ForEach(0..<4, id: \.self) { c in
                            let i = r * 4 + c
                            Label(tools[i].1, systemImage: tools[i].0).font(.caption.weight(.medium)).lineLimit(1).frame(width: 92, height: 30).prop(8).popIn(clock.pop(1.9 + Double(i) * 0.16))
                        }
                    }
                }
            }
        }
    }

    // MARK: An agent at work

    private var agents: some View {
        let parts: [(String, UInt16, String)] = [("web", 4000, "globe"), ("api", 8100, "server.rack"), ("worker", 8101, "gearshape.2")]
        return VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                bar("Coding agent", "terminal")
                RowDivider()
                VStack(alignment: .leading, spacing: 5) {
                    Text("› " + clock.typed("start \(site) and tell me when it's up", 0.4, perSecond: 28)).lineLimit(1)
                    Text("● devtop  start_project \(site)").lineLimit(1).foregroundStyle(Color(nsColor: Theme.network)).enter(clock.ease(2.1), y: 6)
                    Text("All three parts answer.").foregroundStyle(Color(nsColor: Tone.good.color)).enter(clock.ease(4.0), y: 6)
                }
                .font(.system(size: 11.5, design: .monospaced)).padding(10).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: 380).prop().enter(clock.ease(0))
            HStack(spacing: 10) {
                ForEach(parts.indices, id: \.self) { i in
                    let up = clock.on(2.8 + Double(i) * 0.35)
                    VStack(spacing: 7) {
                        Image(systemName: parts[i].2).font(.title3).foregroundStyle(up ? Color(nsColor: Tone.good.color) : .secondary)
                        HStack(spacing: 6) { Text(parts[i].0).font(.callout.weight(.semibold)); PortTag(port: parts[i].1) }
                        StatusTag(up ? "Running" : "Stopped", up ? .good : .neutral)
                    }
                    .frame(width: 120, height: 88).prop()
                    .scaleEffect(up ? 1 + 0.07 * (1 - clock.ease(2.8 + Double(i) * 0.35, 0.5)) : 1)
                    .enter(clock.ease(0.25 + Double(i) * 0.1))
                }
            }
        }
    }

    // MARK: A commit, a push, and its checks

    private var git: some View {
        let files = [("Cart.tsx", 24, 6), ("prices.ts", 8, 2), ("Cart.test.tsx", 31, 0)], pressed = clock.on(1.9), pushed = clock.on(2.5)
        let checks: [(String, Double)] = [("Tests", 3.4), ("Build", 3.7), ("Deploy", 4.0)]
        let tint = Color(nsColor: highlight.tint)
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.triangle.branch").foregroundStyle(tint)
                    Text("feature/cart").font(.callout.weight(.semibold))
                }.padding(.horizontal, 12).frame(height: 36)
                RowDivider()
                ForEach(files.indices, id: \.self) { i in
                    let on = clock.on(0.6 + Double(i) * 0.28)
                    HStack(spacing: 8) {
                        Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(on ? Color.accentColor : .secondary)
                        Text(files[i].0).font(.system(size: 11, design: .monospaced)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text("+\(files[i].1)").foregroundStyle(Color(nsColor: Tone.good.color)).font(.caption2.monospacedDigit())
                        Text("−\(files[i].2)").foregroundStyle(Color(nsColor: Tone.critical.color)).font(.caption2.monospacedDigit())
                    }.padding(.horizontal, 12).frame(height: 28).opacity(pushed ? 0.4 : 1)
                }
                RowDivider()
                Label(pushed ? "Pushed" : pressed ? "Pushing…" : "Commit and Push", systemImage: pushed ? "checkmark" : "arrow.up").font(.callout.weight(.semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .background(pushed ? Color(nsColor: Tone.good.color) : Color.accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .scaleEffect(1 - 0.07 * max(0, 1 - abs(clock.t - 1.9) / 0.14)).padding(10)
            }
            .frame(width: 226).prop().enter(clock.ease(0))
            Image(systemName: "arrow.right").font(.title3.weight(.bold)).foregroundStyle(tint).enter(clock.ease(2.3), x: -18)
            VStack(alignment: .leading, spacing: 0) {
                Text("CI/CD").font(.callout.weight(.semibold)).padding(.horizontal, 12).frame(height: 36)
                ForEach(checks.indices, id: \.self) { i in
                    let done = clock.on(checks[i].1)
                    RowDivider()
                    HStack(spacing: 8) {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle.dotted").foregroundStyle(Color(nsColor: (done ? Tone.good : .info).color))
                            .rotationEffect(.degrees(done ? 0 : clock.t * 200)).scaleEffect(done ? 1 + 0.35 * (1 - clock.ease(checks[i].1, 0.4)) : 1)
                        Text(checks[i].0).font(.callout)
                        Spacer(minLength: 4)
                        Text(done ? "Passed" : "Running").font(.caption).foregroundStyle(done ? Color(nsColor: Tone.good.color) : .secondary)
                    }.padding(.horizontal, 12).frame(height: 34)
                }
            }
            .frame(width: 160).prop().enter(clock.ease(2.6), x: 24)
        }
    }

    // MARK: Something breaks, an agent hears

    private var crash: some View {
        let down = clock.on(1.5) && !clock.on(3.9), ring = clock.line(1.7, 1.1)
        return HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                bar("bakery · web", "doc.text")
                RowDivider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("GET /cakes 200").enter(clock.ease(0.3), y: 6)
                    Text("GET /cart 200").enter(clock.ease(0.8), y: 6)
                    Text("Error: no module 'icing'").foregroundStyle(Color(nsColor: Tone.critical.color)).enter(clock.ease(1.4), y: 6)
                    Text("ready on :4000").foregroundStyle(Color(nsColor: Tone.good.color)).enter(clock.ease(3.9), y: 6)
                }
                .font(.system(size: 11, design: .monospaced)).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                HStack { StatusTag(down ? "Crashed" : "Running", down ? .critical : .good); Spacer() }.padding([.horizontal, .bottom], 10)
            }
            .frame(width: 200).prop().offset(x: down ? sin(clock.t * 42) * 5 * (1 - clock.ease(1.5, 0.6)) : 0).enter(clock.ease(0))
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "bell.badge.fill").font(.system(size: 34)).foregroundStyle(Color(nsColor: Tone.warning.color))
                    .rotationEffect(.degrees(sin(ring * 26) * 22 * (1 - ring)), anchor: .top).popIn(clock.pop(1.6))
                bubble("web crashed: a package is missing", Tone.critical).enter(clock.ease(2.1), y: 0, x: 24)
                bubble("Installed it and restarted web", Tone.good).enter(clock.ease(3.2), y: 0, x: 24)
            }.frame(width: 200, alignment: .leading)
        }
    }
    private func bubble(_ s: String, _ tone: Tone) -> some View {
        HStack(spacing: 7) { Circle().fill(Color(nsColor: tone.color)).frame(width: 7, height: 7); Text(s).font(.caption.weight(.medium)).fixedSize(horizontal: false, vertical: true) }
            .padding(.horizontal, 10).padding(.vertical, 8).prop()
    }

    // MARK: An address instead of a port

    private var https: some View {
        let safe = clock.on(2.4), from = "http://localhost:4000", to = "https://\(site).test"
        let erase = Int(clock.line(0.7, 0.5) * Double(from.count))
        let text = clock.on(1.3) ? clock.typed(to, 1.3) : String(from.dropLast(erase)) + (erase > 0 ? "▍" : "")
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: safe ? "lock.fill" : "lock.open").foregroundStyle(safe ? Color(nsColor: Tone.good.color) : .secondary)
                    .font(.system(size: 15, weight: .semibold)).frame(width: 20).scaleEffect(safe ? 1 + 0.5 * (1 - clock.ease(2.4, 0.5)) : 1)
                Text(text.isEmpty ? " " : text).font(.system(size: 16, weight: .medium, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(height: 38)
            RowDivider()
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: Theme.memory).opacity(0.85)).frame(width: 104, height: 92)
                    .overlay { Image(systemName: site == "bakery" ? "birthday.cake.fill" : "globe").font(.system(size: 38)).foregroundStyle(.white) }
                    .popIn(clock.pop(2.7))
                VStack(alignment: .leading, spacing: 9) {
                    Text(site == "bakery" ? "The Bakery" : site).font(.title3.weight(.bold)).lineLimit(1).enter(clock.ease(2.85))
                    ForEach(0..<3) { i in
                        Capsule().fill(Color.primary.opacity(0.14)).frame(width: [170, 140, 90][i] * clock.ease(3.0 + Double(i) * 0.12), height: 8)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(16).frame(height: 130)
        }
        .frame(width: 370).prop().enter(clock.ease(0))
        .overlay(alignment: .bottomTrailing) { Chip("checkmark.seal.fill", "Trusted certificate", .good).padding(10).popIn(clock.pop(3.6)) }
    }

    // MARK: Tests run

    private var tests: some View {
        let p = clock.line(0.6, 3.1), n = Int(p * 128), files = ["OvenTest", "OrderTest", "DeliveryTest", "ReceiptTest"], done = clock.on(3.7)
        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 12) {
                StatusTag(done ? "Passed" : "Running", done ? .good : .info)
                Text("\(n)").font(.system(size: 26, weight: .bold)).monospacedDigit().foregroundStyle(Color(nsColor: Tone.good.color))
                Text("passed").foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.1fs", min(clock.t, 3.7) * 1.3)).monospacedDigit().foregroundStyle(.secondary)
            }
            GeometryReader { g in
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(Color(nsColor: Tone.good.color)).frame(width: max(6, g.size.width * p))
            }.frame(height: 6)
            ForEach(files.indices, id: \.self) { i in
                let at = 0.9 + Double(i) * 0.65
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: Tone.good.color)).popIn(clock.pop(at + 0.1))
                    Text(files[i]).fontWeight(.medium)
                    Spacer()
                    Text("\([41, 37, 29, 21][i]) passed").foregroundStyle(.secondary).monospacedDigit()
                }.font(.callout).enter(clock.ease(at), y: 8)
            }
        }
        .padding(16).frame(width: 340).prop().enter(clock.ease(0))
    }

    // MARK: Database servers

    private var database: some View {
        let names = [("PostgreSQL", "postgresql", UInt16(5433)), ("MariaDB", "mariadb", UInt16(3307)), ("Redis", "redis", UInt16(6380))]
        let p = clock.ease(2.1, 1.5), done = clock.on(3.6)
        return VStack(spacing: 14) {
            HStack(spacing: 12) {
                ForEach(names.indices, id: \.self) { i in
                    VStack(spacing: 8) {
                        if let l = Icons.logoTile(names[i].1, side: 36) { Image(nsImage: l).resizable().interpolation(.high).frame(width: 36, height: 36) }
                        else { Image(systemName: "cylinder.split.1x2.fill").font(.title).foregroundStyle(Color(nsColor: Theme.disk)) }
                        Text(names[i].0).font(.callout.weight(.semibold))
                        PortTag(port: names[i].2)
                    }
                    .frame(width: 118, height: 108).prop()
                    .offset(y: -190 * (1 - clock.pop(0.15 + Double(i) * 0.22, 0.6))).opacity(clock.on(0.15 + Double(i) * 0.22) ? 1 : 0)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("PostgreSQL 16").foregroundStyle(done ? .secondary : .primary)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Text("17").fontWeight(.bold)
                    Spacer()
                    if done { StatusTag("Upgraded", .good).popIn(clock.pop(3.6)) }
                    else { Text(p < 0.35 ? "Backing up…" : "Moving your data…").font(.caption).foregroundStyle(.secondary) }
                }.font(.callout)
                GeometryReader { g in
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(Color(nsColor: Theme.disk)).frame(width: g.size.width * p)
                }.frame(height: 6)
            }
            .padding(13).frame(width: 378).prop().enter(clock.ease(1.5))
        }
    }

    // MARK: Mail lands in Devtop

    private var mail: some View {
        let mails = [("Your order is in the oven", "Bakery"), ("Reset your password", "Orchard"), ("Receipt for 3 loaves", "Bakery")]
        return HStack(spacing: 74) {
            VStack(spacing: 8) {
                Image(systemName: "server.rack").font(.system(size: 30)).foregroundStyle(Color(nsColor: Theme.memory))
                Text("Your project").font(.callout.weight(.semibold))
                PortTag(port: 8100)
            }.frame(width: 112, height: 112).prop().enter(clock.ease(0), y: 0, x: -24)
            VStack(alignment: .leading, spacing: 0) {
                HStack { Image(systemName: "tray.full.fill").foregroundStyle(Color(nsColor: Theme.memory)); Text("Mail").font(.callout.weight(.semibold)); Spacer()
                    let n = (0..<3).filter { clock.on(1.35 + Double($0) * 0.95) }.count
                    if n > 0 { Text("\(n)").font(.caption.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(Color.accentColor)) }
                }.padding(10)
                RowDivider()
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(mails.indices, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(mails[i].0).font(.caption.weight(.semibold)).lineLimit(1)
                            Text(mails[i].1).font(.caption2).foregroundStyle(.secondary)
                        }.enter(clock.ease(1.35 + Double(i) * 0.95), y: -10)
                    }
                }.padding(10).frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
            }.frame(width: 190).prop().enter(clock.ease(0.1), y: 0, x: 24)
        }
        .overlay { // each letter arcs from the project to the tray
            ForEach(0..<3) { i in
                let x = clock.line(0.6 + Double(i) * 0.95, 0.75), e = x * x * (3 - 2 * x)
                Image(systemName: "envelope.fill").font(.system(size: 24)).foregroundStyle(Color(nsColor: Theme.memory2))
                    .shadow(color: .black.opacity(0.3), radius: 5, y: 3)
                    .rotationEffect(.degrees(-16 + 30 * e)).offset(x: -130 + 190 * e, y: -70 * sin(.pi * e) + 4)
                    .opacity(x <= 0 || x >= 1 ? 0 : min(1, min(x, 1 - x) * 8))
            }
        }
    }

    // MARK: Request flow

    private var flow: some View {
        let nodes: [(String, String, CGPoint, NSColor)] = [
            ("bakery.test", "lock.fill", CGPoint(x: 78, y: 135), Tone.good.color),
            ("web", "globe", CGPoint(x: 222, y: 70), Theme.cpu), ("api", "server.rack", CGPoint(x: 222, y: 200), Theme.network),
            ("PostgreSQL", "cylinder.split.1x2.fill", CGPoint(x: 385, y: 92), Theme.disk), ("Redis", "bolt.fill", CGPoint(x: 385, y: 200), Tone.critical.color)]
        let links = [(0, 1), (0, 2), (1, 2), (2, 3), (2, 4)]
        func curve(_ a: CGPoint, _ b: CGPoint) -> Path {
            Path { p in
                p.move(to: a)
                if abs(a.x - b.x) < 5 { p.addLine(to: b) }
                else { p.addCurve(to: b, control1: CGPoint(x: (a.x + b.x) / 2, y: a.y), control2: CGPoint(x: (a.x + b.x) / 2, y: b.y)) }
            }
        }
        return ZStack {
            ForEach(links.indices, id: \.self) { i in
                let a = nodes[links[i].0], b = nodes[links[i].1], path = curve(a.2, b.2), drawn = clock.ease(0.8 + Double(i) * 0.22, 0.6)
                path.trim(from: 0, to: drawn).stroke(Color.primary.opacity(0.35), lineWidth: 1.5)
                // Requests running along it.
                ForEach(0..<2) { k in
                    let start = 1.7 + Double(i) * 0.12 + Double(k) * 0.9, x = clock.t < start ? 0 : (clock.t - start).truncatingRemainder(dividingBy: 1.8) / 1.1
                    if x > 0.02, x < 1, let at = path.trimmedPath(from: 0, to: x).currentPoint {
                        Circle().fill(Color(nsColor: b.3)).frame(width: 9, height: 9).overlay(Circle().stroke(Color(nsColor: b.3).opacity(0.35), lineWidth: 5)).position(at)
                    }
                }
            }
            ForEach(nodes.indices, id: \.self) { i in
                HStack(spacing: 7) {
                    Image(systemName: nodes[i].1).foregroundStyle(Color(nsColor: nodes[i].3))
                    Text(nodes[i].0).font(.callout.weight(.semibold))
                }
                .padding(.horizontal, 12).frame(height: 38).prop().popIn(clock.pop(0.1 + Double(i) * 0.14)).position(nodes[i].2)
            }
        }
    }

    // MARK: Widgets

    private var widgets: some View {
        HStack(spacing: 14) {
            VStack(spacing: 12) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.1), lineWidth: 9)
                    Circle().trim(from: 0, to: 0.42 * clock.ease(0.7, 1.3)).stroke(Color(nsColor: Theme.cpu), style: .init(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(-90))
                    Text("\(Int(42 * clock.ease(0.7, 1.3)))%").font(.headline).monospacedDigit()
                }.frame(width: 72, height: 72)
                Text("CPU").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }.frame(width: 128, height: 128).prop(22).popIn(clock.pop(0.1))
            VStack(alignment: .leading, spacing: 11) {
                Text("Servers").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(0..<3) { i in
                    HStack(spacing: 8) {
                        Circle().fill(Color(nsColor: Tone.good.color)).frame(width: 8, height: 8).scaleEffect(Self.pulse(clock, i))
                        Text(["bakery", "orchard", "kiln"][i]).font(.callout.weight(.medium)); Spacer(); PortTag(port: [4000, 4001, 8100][i])
                    }.enter(clock.ease(1.0 + Double(i) * 0.25), y: 8)
                }
            }.padding(15).frame(width: 180, height: 128).prop(22).popIn(clock.pop(0.35))
            VStack(spacing: 10) {
                Image(systemName: "terminal.fill").font(.system(size: 26)).foregroundStyle(Color(nsColor: Theme.network))
                StatusTag(clock.on(2.4) ? "Working" : "Idle", clock.on(2.4) ? .good : .neutral)
            }.frame(width: 96, height: 128).prop(22).popIn(clock.pop(0.6))
        }
    }

    // MARK: One click starts everything

    private var run: some View {
        let pressed = clock.on(1.35), parts: [(String, UInt16, String)] = [("web", 4000, "ready in 0.8s"), ("api", 8100, "listening"), ("worker", 8101, "waiting for jobs")]
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                FeatureIcon(symbol: "shippingbox.fill", tint: Theme.memory, side: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(site).font(.headline)
                    Text(clock.on(3.3) ? "3 of 3 running" : pressed ? "Starting…" : "Stopped").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Label(pressed ? "Stop" : "Start", systemImage: pressed ? "stop.fill" : "play.fill").font(.callout.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 84, height: 30)
                    .background(Color(nsColor: (pressed ? Tone.critical : .good).color), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .scaleEffect(1 - 0.1 * max(0, 1 - abs(clock.t - 1.32) / 0.14))
            }.padding(13)
            ForEach(parts.indices, id: \.self) { i in
                let at = 1.6 + Double(i) * 0.5, up = clock.on(at + 0.65)
                RowDivider()
                HStack(spacing: 10) {
                    Text(parts[i].0).font(.callout.weight(.semibold)).frame(width: 56, alignment: .leading)
                    PortTag(port: parts[i].1)
                    Text(up ? parts[i].2 : "").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    Spacer()
                    StatusTag(up ? "Running" : clock.on(at) ? "Starting" : "Stopped", up ? .good : clock.on(at) ? .info : .neutral)
                        .scaleEffect(up ? 1 + 0.15 * (1 - clock.ease(at + 0.65, 0.4)) : 1)
                }.padding(.horizontal, 13).frame(height: 40)
            }
        }
        .frame(width: 380).prop(12).enter(clock.ease(0))
        .overlay(alignment: .topTrailing) {
            Image(systemName: "cursorarrow").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white).shadow(color: .black, radius: 2)
                .offset(x: -34 + 60 * (1 - clock.ease(0.5, 0.75)), y: 32 + 150 * (1 - clock.ease(0.5, 0.75))).opacity(clock.ease(0.4, 0.2) * (1 - clock.ease(1.9, 0.4)))
        }
    }

    // MARK: A highlight without a scene of its own

    private var icon: some View {
        let tint = Color(nsColor: highlight.tint)
        return ZStack {
            ForEach(0..<3) { i in
                let x = clock.line(0.2 + Double(i) * 0.5, 1.8)
                Circle().stroke(tint.opacity(0.7 * (1 - x)), lineWidth: 2).frame(width: 90 + 260 * x, height: 90 + 260 * x).opacity(x > 0 ? 1 : 0)
            }
            Image(systemName: highlight.symbol).font(.system(size: 46, weight: .medium)).foregroundStyle(.white)
                .frame(width: 104, height: 104).background(tint, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .popIn(clock.pop(0.1, 0.6))
        }
    }
}

/// The burst What's New opens with: paper in the app's colours, gone after a few seconds.
struct Confetti: View {
    let t: Double
    static let length = 3.0
    private static let colors = [Theme.cpu, Theme.memory, Theme.network, Theme.disk, Tone.good.color, Tone.warning.color].map { Color(nsColor: $0) }
    var body: some View {
        Canvas { g, s in
            for i in 0..<110 {
                // The same spread every time, from a fixed sequence.
                func r(_ k: Int) -> Double { let v = sin(Double(i * 7 + k) * 12.9898) * 43758.5453; return v - v.rounded(.down) }
                let left = i % 2 == 0, angle = (left ? -0.36 : -0.64) * .pi + (r(1) - 0.5) * 0.75, speed = 420 + 460 * r(2)
                let drag = (1 - exp(-1.7 * t)) / 1.7
                let x = (left ? 0 : s.width) + cos(angle) * speed * drag + sin(t * 5 + r(3) * 6) * 9
                let y = s.height * 0.8 + sin(angle) * speed * drag * 1.25 + 150 * t * t
                g.drawLayer { l in
                    l.translateBy(x: x, y: y); l.rotate(by: .radians(t * (3 + 7 * r(4)) + r(5) * 6))
                    l.opacity = max(0, min(1, (Self.length - t) / 0.8))
                    l.fill(Path(roundedRect: CGRect(x: -4, y: -3, width: 8 + 3 * r(6), height: 6 * abs(cos(t * 6 + r(7) * 6)) + 1), cornerRadius: 1.5), with: .color(Self.colors[i % Self.colors.count]))
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
