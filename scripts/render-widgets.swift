// Draws every Devtop widget at every size with the demo data, for checking the design and for the website.
//   swiftc -parse-as-library -D WIDGET_RENDER Sources/Engine/WidgetSnapshot.swift Sources/Widgets/Widgets.swift \
//     scripts/render-widgets.swift -o /tmp/render-widgets && /tmp/render-widgets <out-folder> [light]
import AppKit
import SwiftUI
import WidgetKit

@main struct RenderWidgets {
    @MainActor static func main() {
        let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
        let light = CommandLine.arguments.contains("light")
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let sizes: [(WidgetFamily, CGSize, String)] = [(.systemSmall, .init(width: 170, height: 170), "small"), (.systemMedium, .init(width: 364, height: 170), "medium"),
                                                     (.systemLarge, .init(width: 364, height: 382), "large"), (.systemExtraLarge, .init(width: 764, height: 382), "xl")]
        let glow = Double(ProcessInfo.processInfo.environment["GLOW"] ?? "0.6") ?? 0.6
        var s = WidgetSnapshot.sample; s.style = .init(appearance: light ? "light" : "dark", backdrop: ProcessInfo.processInfo.environment["BACKDROP"] ?? "solid", glow: glow, frost: 0)
        // 9:41, as in Apple's own product shots, so the website doesn't show whenever the images were made.
        s.date = Calendar.current.date(bySettingHour: 9, minute: 41, second: 0, of: Date())!
        // REAL=1 draws what Devtop last wrote instead of the sample.
        if ProcessInfo.processInfo.environment["REAL"] != nil, let real = WidgetSnapshot.read() { let look = s.style; s = real; s.style = look }
        let widgets: [(String, [WidgetFamily], (WidgetFamily) -> AnyView)] = [
            ("devtop", [.systemSmall, .systemMedium, .systemLarge], { AnyView(GlanceView(s: s, forced: $0)) }),
            ("projects", [.systemSmall, .systemMedium, .systemLarge], { AnyView(ProjectsView(s: s, forced: $0)) }),
            ("servers", [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge], { AnyView(ServersView(s: s, forced: $0)) }),
            ("alerts", [.systemSmall, .systemMedium], { AnyView(AlertsView(s: s, forced: $0)) }),
            ("mail", [.systemSmall, .systemMedium, .systemLarge], { AnyView(MailView(s: s, forced: $0)) }),
            ("builds", [.systemSmall, .systemMedium, .systemLarge], { AnyView(BuildsView(s: s, forced: $0)) }),
            ("git", [.systemSmall, .systemMedium, .systemLarge], { AnyView(GitView(s: s, forced: $0)) }),
            ("links", [.systemSmall, .systemMedium], { AnyView(LinksView(s: s, forced: $0)) }),
            ("agents", [.systemSmall, .systemMedium, .systemLarge], { AnyView(AgentsView(s: s, forced: $0)) }),
        ]
        for (name, families, make) in widgets {
            for (f, size, label) in sizes where families.contains(f) {
                let view = make(f).padding(18).frame(width: size.width, height: size.height, alignment: .topLeading)
                    .background(s.style.backdrop == "solid" ? AnyView(light ? Color.white : Color(red: 23 / 255, green: 27 / 255, blue: 37 / 255)) : AnyView(WidgetBackdrop(style: s.style)))
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .environment(\.colorScheme, light ? .light : .dark)
                let r = ImageRenderer(content: view); r.scale = 2
                if let cg = r.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: "\(out)/widget-\(name)-\(label)\(light ? "-light" : "").png"))
                }
            }
        }
        print("rendered to \(out)")
    }
}
