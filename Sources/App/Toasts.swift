import AppKit
import Engine
import SwiftUI
import UserNotifications

/// What happened while Devtop is in view, as cards in the window's corner: the same news a macOS notification would bring
/// when it isn't, with the same buttons. A card for something that went wrong stays until it's closed; the rest go after a while.
@MainActor final class Toasts: ObservableObject {
    static let shared = Toasts()
    struct Button: Hashable { let title: String, action: String, primary: Bool }
    struct Toast: Identifiable {
        let id: String
        let title: String, body: String
        let tone: Tone
        let root: String?
        let symbol: String
        let buttons: [Button]
        let info: [AnyHashable: Any]
        let at = Date()
    }
    @Published private(set) var list: [Toast] = []

    func show(_ c: UNNotificationContent, id: String) {
        let info = c.userInfo, kind = info["kind"] as? String ?? ""
        let root = (info["root"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let tone = Self.tone(c.title, info: info)
        var buttons: [Button] = []
        switch c.categoryIdentifier {
        case "crash": buttons = [.init(title: "Restart", action: "restart", primary: false), .init(title: "Show Logs", action: "logs", primary: true)]
        case "branch": buttons = [.init(title: "Restore", action: "restore", primary: false), .init(title: "Show", action: "show", primary: true)]
        case "launch": buttons = [.init(title: "Open", action: "open", primary: true)]
        default: buttons = [.init(title: kind == "mail" ? "Read" : "Show", action: "show", primary: tone != .critical)]
        }
        let symbol = ["mail": "envelope", "storage": "internaldrive", "agent": "sparkles", "databases": "cylinder.split.1x2",
                      "build": "arrow.triangle.branch", "tests": "checkmark.seal", "branch": "arrow.triangle.branch"][kind] ?? "bell"
        let t = Toast(id: id, title: c.title, body: c.body, tone: tone, root: root, symbol: symbol, buttons: buttons, info: info)
        withAnimation(Motion.content) {
            list.removeAll { $0.id == id }
            list.append(t)
            if list.count > 4 { list.removeFirst(list.count - 4) }
        }
        guard tone != .critical else { return }
        Task { try? await Task.sleep(for: .seconds(8)); dismiss(id, at: t.at) }
    }
    func dismiss(_ id: String, at: Date? = nil) {
        withAnimation(Motion.content) { list.removeAll { $0.id == id && (at == nil || $0.at == at) } }
    }
    func press(_ t: Toast, _ b: Button) {
        dismiss(t.id)
        let info = t.info
        Task { await Notifier.Responder.handle(info, action: b.action) }
    }
    /// Read from the words, which every sender already chooses carefully.
    static func tone(_ title: String, info: [AnyHashable: Any]) -> Tone {
        let t = title.lowercased()
        if info["failed"] as? Bool == true || ["failed", "stopped", "didn't", "logged an error", "cancelled"].contains(where: t.contains) { return .critical }
        if ["isn't", "no backup", "safe to clean", "leak", "conflict", "wrong port"].contains(where: t.contains) { return .warning }
        if ["passed", "is ready", "finished", "is done", "succeeded", "backed up"].contains(where: t.contains) { return .good }
        return .info
    }
}

struct ToastCard: View {
    let toast: Toasts.Toast
    private var buttons: some View {
        HStack(spacing: 6) {
            ForEach(toast.buttons, id: \.self) { b in
                if b.primary { SwiftUI.Button(b.title) { Toasts.shared.press(toast, b) }.primaryAction() }
                else { SwiftUI.Button(b.title) { Toasts.shared.press(toast, b) }.secondaryAction() }
            }
        }
    }
    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                if let r = toast.root { ProjectLogo(root: r, side: 28) } else { FeatureIcon(symbol: toast.symbol, side: 28) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(toast.title).fontWeight(.semibold).lineLimit(2)
                    if !toast.body.isEmpty { Text(toast.body).font(.caption).foregroundStyle(.secondary).lineLimit(3).help(toast.body) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if toast.buttons.count == 1 { buttons }
                SquareIconButton("xmark", "Close") { Toasts.shared.dismiss(toast.id) }
            }
            if toast.buttons.count > 1 { buttons }
        }
        .smallControls()
        .padding(12).frame(width: 380).floatingSurface(cornerRadius: 12)
        .tonedEdge(toast.tone.color, radius: 12)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .contain)
    }
}
