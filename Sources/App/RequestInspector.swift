import Engine
import SwiftUI

/// One request through a local domain in full: what was asked, what answered, the headers and bodies both ways,
/// with Copy as curl and Send Again.
struct RequestInspector: View {
    let entry: AccessEntry
    @ObservedObject var store: LocalDomainsStore
    @Environment(\.dismiss) private var dismiss
    @State private var exchange: Exchange?
    @State private var loaded = false
    @State private var side = "Response"
    @State private var resent: String?
    @State private var sending = false
    @State private var composing: SavedRequest?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let x = exchange {
                Segments(["Request", "Response"], selection: $side, width: 96) { $0 }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if side == "Request" { section(x.requestHeaders, x.requestBody, empty: "No body") }
                        else { section(x.responseHeaders, x.responseBody, empty: entry.error ?? "No body") }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 320)
            } else if loaded {
                Notice(symbol: "clock.arrow.circlepath", tone: .neutral, title: "Details are no longer kept",
                       text: "devtopd keeps headers and bodies for the latest 100 requests. Send it again to see a new one.").card()
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            }
            HStack(spacing: 8) {
                if let x = exchange {
                    Button { Format.copy(x.curl) } label: { Label("Copy as curl", systemImage: "terminal") }.secondaryAction()
                    Button { Task { await resend(x) } } label: { Label("Send Again", systemImage: "arrow.clockwise") }.secondaryAction()
                        .disabled(sending || Demo.on).help(Demo.on ? "Not in demo mode" : "Send the same request again, through the same domain")
                    Button { composing = SavedRequest.from(x) } label: { Label("Edit and Send…", systemImage: "pencil") }.secondaryAction()
                        .help("Change the body, headers or address, send it, and save it for later")
                    if sending { ProgressView().controlSize(.small) }
                    if let resent { Text(resent).font(.callout).foregroundStyle(.secondary) }
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).primaryAction()
            }
            .controlSize(.small)
        }
        .padding(20)
        .frame(width: 720, height: 600)
        .sheet(item: $composing) { r in RequestComposer(saved: store.savedRequests, request: r, onSent: { store.refresh(logs: true) }) }
        .task {
            exchange = await store.exchange(entry); loaded = true
            if exchange?.responseBody == nil && exchange?.requestBody != nil { side = "Request" }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            StatusTag("\(entry.status == 0 ? "—" : String(entry.status))", tone(entry.status))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(entry.method).font(.headline.monospaced())
                    Text(entry.path).font(.headline.monospaced()).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                FactLine([("", entry.domain), ("To", exchange?.upstream ?? ""), ("Took", "\(entry.millis) ms"),
                          ("At", entry.time.formatted(date: .omitted, time: .standard))])
                if let e = entry.error { Label(e, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Color(nsColor: Tone.warning.color)) }
            }
        }
    }

    private func section(_ headers: [[String]], _ body: Exchange.Body?, empty: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionCard("Headers", detail: "\(headers.count)") {
                VStack(spacing: 0) {
                    ForEach(Array(headers.enumerated()), id: \.offset) { i, h in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(h.first ?? "").font(.callout.monospaced()).foregroundStyle(.secondary).frame(width: 180, alignment: .leading).lineLimit(1)
                            Text(h.count > 1 ? h[1] : "").font(.callout.monospaced()).textSelection(.enabled).lineLimit(3)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 6)
                        if i < headers.count - 1 { RowDivider() }
                    }
                }
            }
            SectionCard(title: "Body", detail: body.map { b in Self.size(b.bytes) + (b.contentType.map { " · \($0)" } ?? "") }) {
                if let t = body?.text { SquareIconButton("doc.on.doc", "Copy body") { Format.copy(t) } }
            } content: {
                Group {
                    if let b = body, let t = b.text {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(Self.pretty(t)).font(.callout.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            if b.truncated { FactLine([("", "Showing the first \(Self.size(t.utf8.count))")]) }
                        }
                    } else if let b = body {
                        Text("\(Self.size(b.bytes)) of \(b.contentType ?? "binary data"), not shown").foregroundStyle(.secondary)
                    } else {
                        Text(empty).foregroundStyle(.secondary)
                    }
                }
                .padding(Metrics.cardPadding)
            }
        }
    }

    static func size(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
    private func tone(_ s: Int) -> Tone { s >= 500 || s == 0 ? .critical : s >= 400 ? .warning : s >= 300 ? .info : .good }

    /// JSON indented, anything else as it came.
    static func pretty(_ t: String) -> String {
        guard let d = t.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d),
              let p = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return t }
        return String(decoding: p, as: UTF8.self)
    }

    private func resend(_ x: Exchange) async {
        guard let url = URL(string: "\(entry.secure ? "https" : "http")://\(entry.domain)\(entry.path)") else { return }
        var r = URLRequest(url: url); r.httpMethod = entry.method
        for h in x.requestHeaders where h.count == 2 && !["host", "content-length", "connection"].contains(h[0].lowercased()) { r.setValue(h[1], forHTTPHeaderField: h[0]) }
        if let t = x.requestBody?.text { r.httpBody = Data(t.utf8) }
        sending = true; defer { sending = false }
        let start = Date()
        do {
            let (_, res) = try await URLSession.shared.data(for: r)
            let code = (res as? HTTPURLResponse)?.statusCode ?? 0
            resent = "Sent again: \(code) in \(Int(Date().timeIntervalSince(start) * 1000)) ms"
            store.refresh(logs: true)
        } catch { resent = "Couldn't send: \(error.localizedDescription)" }
    }
}
