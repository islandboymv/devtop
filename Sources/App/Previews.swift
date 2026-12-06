#if DEBUG
import SwiftUI

// Live previews for Xcode's canvas (Editor › Canvas, ⌥⌘↩). They run on demo data only: Demo.on is true whenever
// Xcode is rendering previews, so nothing reads this Mac's real processes or settings. The canvas redraws on its own
// after each change to the code, without relaunching the app.

@MainActor enum PreviewModel {
    /// One demo model shared by every preview, set up the same way the app sets itself up in demo mode.
    static let shared: Model = { Demo.setUp(); return Model() }()
}

#Preview("Whole window", traits: .fixedLayout(width: 1440, height: 900)) {
    RootView(model: PreviewModel.shared)
}

#Preview("Overview cards", traits: .fixedLayout(width: 1240, height: 330)) {
    let m = PreviewModel.shared
    OverviewMetrics(live: m.live)
        .padding(Metrics.page)
        .background { Backdrop() }
}

#Preview("Server cards", traits: .fixedLayout(width: 1000, height: 760)) {
    let m = PreviewModel.shared
    ScrollView {
        OverviewMain(model: m, store: m.digests, git: m.git, docker: m.docker, domains: m.domains)
            .padding(Metrics.page)
    }
    .background { Backdrop() }
}

#Preview("Glass and background settings", traits: .fixedLayout(width: 560, height: 520)) {
    Form { GlassSetting() }
        .formStyle(.grouped)
        .settingsPage()
}
#endif
