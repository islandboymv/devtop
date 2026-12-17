import AppKit
import Engine
import SwiftUI

/// A request you can change and send again, and keep for later.
struct SavedRequest: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var method: String
    var url: String
    var headers: String // "Name: value" per line
    var body: String

    static func from(_ x: Exchange) -> SavedRequest {
        let e = x.entry
        let headers = x.requestHeaders.filter { $0.count == 2 && !["host", "content-length", "connection", "cf-connecting-ip", "x-forwarded-for", "x-forwarded-proto", "x-forwarded-host", "x-real-ip"].contains($0[0].lowercased()) }
            .map { "\($0[0]): \($0[1])" }.joined(separator: "\n")
        return SavedRequest(name: "\(e.method) \(e.path.split(separator: "?").first.map(String.init) ?? e.path)", method: e.method,
                            url: "\(e.secure ? "https" : "http")://\(e.domain)\(e.path)", headers: headers, body: x.requestBody?.text ?? "")
    }

    func request() -> URLRequest? {
        guard let u = URL(string: url.trimmingCharacters(in: .whitespaces)) else { return nil }
        var r = URLRequest(url: u); r.httpMethod = method.uppercased(); r.timeoutInterval = 60
        for line in headers.split(whereSeparator: \.isNewline) {
            guard let c = line.firstIndex(of: ":") else { continue }
            r.setValue(line[line.index(after: c)...].trimmingCharacters(in: .whitespaces), forHTTPHeaderField: line[..<c].trimmingCharacters(in: .whitespaces))
        }
        if !body.isEmpty, !["GET", "HEAD"].contains(r.httpMethod ?? "") { r.httpBody = Data(body.utf8) }
        return r
    }
}

@MainActor final class SavedRequestStore: ObservableObject {
    @Published var list: [SavedRequest] = []
    init() {
        if Demo.on {
            list = [SavedRequest(name: "Stripe webhook: payment succeeded", method: "POST", url: "https://shop.test/webhooks/stripe", headers: "Content-Type: application/json\nStripe-Signature: t=1733650000,v1=…", body: #"{"type":"payment_intent.succeeded","data":{"object":{"id":"pi_123","amount":9000}}}"#),
                    SavedRequest(name: "List orders", method: "GET", url: "https://api.shop.test/orders?status=open", headers: "Accept: application/json", body: "")]
            return
        }
        if let d = UserDefaults.standard.data(forKey: "savedRequests"), let l = try? JSONDecoder().decode([SavedRequest].self, from: d) { list = l }
    }
    func save(_ r: SavedRequest) {
        if let i = list.firstIndex(where: { $0.id == r.id }) { list[i] = r } else { list.insert(r, at: 0) }
        persist()
    }
    func delete(_ r: SavedRequest) { list.removeAll { $0.id == r.id }; persist() }
    private func persist() { if !Demo.on, let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: "savedRequests") } }
}

/// Change any part of a request, send it, see the answer; save it to send again later.
struct RequestComposer: View {
    @ObservedObject var saved: SavedRequestStore
    @State var request: SavedRequest
    var onSent: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var sending = false
    @State private var answer: (code: Int, millis: Int, headers: String, body: String)?
    @State private var problem: String?
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Name", text: $request.name).plainField().font(.title3.weight(.semibold))
                Spacer()
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            HStack(spacing: 8) {
                MenuPicker(options: ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"], selection: $request.method) { $0 }
                TextField("https://shop.test/api/…", text: $request.url).inputField().font(.system(.body, design: .monospaced))
                Button(sending ? "Sending…" : "Send") { Task { await send() } }.keyboardShortcut(.return, modifiers: .command).primaryAction().disabled(sending || Demo.on)
            }
            HSplitView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Headers").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    TextEditor(text: $request.headers).font(.system(.callout, design: .monospaced)).frame(minHeight: 90).card()
                    Text("Body").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    TextEditor(text: $request.body).font(.system(.callout, design: .monospaced)).frame(minHeight: 140).card()
                }.frame(minWidth: 300).padding(.trailing, 6)
                VStack(alignment: .leading, spacing: 6) {
                    if let a = answer {
                        HStack { StatusTag("\(a.code)", a.code >= 500 ? .critical : a.code >= 400 ? .warning : .good); Text("\(a.millis) ms").foregroundStyle(.secondary).monospacedDigit() }
                        ScrollView { Text(a.headers + "\n\n" + RequestInspector.pretty(a.body)).font(.system(.callout, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.card()
                    } else if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color(nsColor: Tone.critical.color))
                        Spacer()
                    } else {
                        Text(Demo.on ? "Sending is off in demo mode." : "The answer shows here. ⌘↩ sends.").foregroundStyle(.secondary)
                        Spacer()
                    }
                }.frame(minWidth: 300).padding(.leading, 6)
            }
            HStack {
                Button { Format.copy(curl) } label: { Label("Copy as curl", systemImage: "terminal") }.secondaryAction()
                Spacer()
                Button("Save") { saved.save(request); note = "Saved in Domains › Activity" }.secondaryAction()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).secondaryAction()
            }.smallControls()
        }
        .padding(20).frame(minWidth: 820, minHeight: 560)
    }

    private var curl: String {
        var parts = ["curl", "-X", request.method, "'\(request.url)'"]
        for l in request.headers.split(whereSeparator: \.isNewline) { parts += ["-H", "'\(l.replacingOccurrences(of: "'", with: "'\\''"))'"] }
        if !request.body.isEmpty { parts += ["--data-raw", "'\(request.body.replacingOccurrences(of: "'", with: "'\\''"))'"] }
        return parts.joined(separator: " ")
    }

    private func send() async {
        guard let r = request.request() else { problem = "That address isn't valid."; return }
        sending = true; problem = nil; defer { sending = false }
        let start = Date()
        do {
            let (d, res) = try await URLSession(configuration: .ephemeral).data(for: r)
            let h = res as? HTTPURLResponse
            let headers = (h?.allHeaderFields ?? [:]).map { "\($0.key): \($0.value)" }.sorted().joined(separator: "\n")
            answer = (h?.statusCode ?? 0, Int(Date().timeIntervalSince(start) * 1000), headers, String(decoding: d.prefix(200_000), as: UTF8.self))
            onSent()
        } catch { problem = error.localizedDescription; answer = nil }
    }
}

/// Saved requests at the top of Domains › Activity.
struct SavedRequestsList: View {
    @ObservedObject var saved: SavedRequestStore
    var onSent: () -> Void
    @State private var editing: SavedRequest?
    @State private var results: [String: String] = [:]
    var body: some View {
        if !saved.list.isEmpty {
            SectionCard("Saved requests", detail: "\(saved.list.count)") {
                VStack(spacing: 0) {
                    ForEach(saved.list) { r in
                        HStack(spacing: 10) {
                            Text(r.method).font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(r.name).lineLimit(1)
                                Text(r.url).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            if let res = results[r.id] { Text(res).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                            Button("Send") { Task { await send(r) } }.secondaryAction().disabled(Demo.on)
                            MoreMenu {
                                Button("Edit…") { editing = r }
                                Button("Delete") { saved.delete(r) }
                            }
                        }
                        .smallControls()
                        .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 8) // inside the card's edges, like every table row
                        if r.id != saved.list.last?.id { RowDivider() }
                    }
                }
            }
            .sheet(item: $editing) { r in RequestComposer(saved: saved, request: r, onSent: onSent) }
        }
    }
    private func send(_ r: SavedRequest) async {
        guard let req = r.request() else { return }
        let start = Date()
        do {
            let (_, res) = try await URLSession(configuration: .ephemeral).data(for: req)
            results[r.id] = "\((res as? HTTPURLResponse)?.statusCode ?? 0) · \(Int(Date().timeIntervalSince(start) * 1000)) ms"
            onSent()
        } catch { results[r.id] = "failed" }
    }
}
