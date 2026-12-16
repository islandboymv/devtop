import AppKit
import Engine
import SwiftUI

/// Catches PHP's `dump()` while switched on: runs the catcher on Devtop's dump port and keeps what arrives.
@MainActor final class DumpStore: ObservableObject {
    static let shared = DumpStore()
    enum State: Equatable { case off, starting, listening, failed(String) }
    @Published private(set) var state: State = .off
    @Published private(set) var dumps: [Dump] = Demo.on ? DumpStore.demo : []
    /// When each project's dumps were last looked at, for the tab's count.
    @Published var seen: [String: Date] = [:]
    @AppStorage("catchDumps") private(set) var on = false
    private var process: Process?
    private let buffer = LineBuffer()

    func set(_ value: Bool, roots: [String]) {
        on = value
        value ? start(roots: roots) : stop()
    }

    /// Starts the catcher if dumps are on and it isn't running.
    func start(roots: [String]) {
        guard on, process == nil, !Demo.on else { if Demo.on && on { state = .listening }; return }
        state = .starting
        Task {
            let found = await Task.detached { () -> (String?, String?) in
                if let o = Self.holder() { return (nil, o) }
                return (PHPDev.autoload(roots), nil)
            }.value
            if let holder = found.1 { state = .failed("Port \(PHPDev.dumpPort) is in use by \(holder)."); return }
            guard let autoload = found.0 else {
                state = .failed("Needs a PHP project with its Composer packages installed (symfony/var-dumper comes with Laravel and Symfony)."); return
            }
            launch(autoload)
        }
    }

    private func launch(_ autoload: String) {
        let script = PHPDev.folder + "/catcher.php"
        try? FileManager.default.createDirectory(atPath: PHPDev.folder, withIntermediateDirectories: true)
        try? PHPDev.catcher.write(toFile: script, atomically: true, encoding: .utf8)
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = Shell.userArgs("exec php \(Shell.quote(script)) \(Shell.quote(autoload)) \(PHPDev.dumpHost)")
        p.currentDirectoryURL = URL(fileURLWithPath: (autoload as NSString).deletingLastPathComponent)
        p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
        let buffer = buffer
        out.fileHandleForReading.readabilityHandler = { h in
            let lines = buffer.add(h.availableData)
            guard !lines.isEmpty else { return }
            Task { @MainActor in self.receive(lines) }
        }
        p.terminationHandler = { [weak self] proc in
            let why = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .split(separator: "\n").last.map(String.init)
            Task { @MainActor in
                guard let self, self.process === proc else { return }
                self.process = nil
                if self.on { self.state = .failed(why ?? "The dump catcher stopped.") }
            }
        }
        do { try p.run(); process = p } catch { state = .failed("Couldn't run PHP: \(error.localizedDescription)") }
    }

    private func receive(_ lines: [String]) {
        for l in lines {
            if l.contains("\"ready\":true") { state = .listening; continue }
            if let d = Dump.parse(l) { dumps.append(d) }
        }
        if dumps.count > 500 { dumps.removeFirst(dumps.count - 500) }
    }

    func stop() {
        let p = process; process = nil
        p?.terminate()
        state = .off
    }
    func clear(_ root: String?, roots: [String]) {
        // What devtop mcp's read_dumps sees goes too.
        guard let root else { dumps.removeAll(); PHPDev.forgetDumps(); return }
        dumps.removeAll { ($0.project(in: roots) ?? root) == root }
        PHPDev.forgetDumps { ($0.project(in: roots) ?? root) != root }
    }

    /// Who listens on the dump port, unless nobody does. A catcher left behind by an earlier Devtop that didn't quit
    /// cleanly is Devtop's own: it is stopped and doesn't count.
    nonisolated static func holder() -> String? {
        func run(_ exe: String, _ args: [String]) -> String {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
            p.standardOutput = out; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return "" }
            let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
            return String(data: d, encoding: .utf8) ?? ""
        }
        let fields = run("/usr/sbin/lsof", ["-nP", "-iTCP:\(PHPDev.dumpPort)", "-sTCP:LISTEN", "-Fpc"]).split(separator: "\n")
        guard let pid = fields.first(where: { $0.hasPrefix("p") }).flatMap({ Int32($0.dropFirst()) }) else { return nil }
        let name = fields.first { $0.hasPrefix("c") }.map { String($0.dropFirst()) } ?? "another app"
        if run("/bin/ps", ["-o", "command=", "-p", "\(pid)"]).contains(PHPDev.folder + "/catcher.php") {
            kill(pid, SIGTERM)
            for _ in 0..<20 where kill(pid, 0) == 0 { usleep(100_000) }
            return nil
        }
        return name
    }

    static var demo: [Dump] {
        let f = Demo.api + "/app/Http/Controllers/OrderController.php"
        return [
            Dump(time: Date().addingTimeInterval(-340), text: "App\\Models\\Order {#1923\n  #attributes: array:6 [\n    \"id\" => 1042\n    \"status\" => \"paid\"\n    \"total\" => 15000\n    \"currency\" => \"MVR\"\n  ]\n}", file: f, line: 48, method: "GET", uri: "https://api.test/orders/1042"),
            Dump(time: Date().addingTimeInterval(-95), text: "array:2 [\n  \"customer\" => \"Aminath\"\n  \"items\" => 3\n]", label: "cart", file: f, line: 71, method: "POST", uri: "https://api.test/orders"),
            Dump(time: Date().addingTimeInterval(-12), text: "\"Rates synced: 14 currencies\"", file: Demo.api + "/app/Console/Commands/SyncRates.php", line: 33, command: "artisan rates:sync"),
        ]
    }
}

/// A PHP project's dumps, on its Dumps tab.
struct DumpsCard: View {
    let root: String
    let model: Model
    @ObservedObject var store = DumpStore.shared
    @ObservedObject var stacks: StackStore
    @State private var filter = ""
    private var roots: [String] { stacks.stacks.map(\.root) }

    var body: some View {
        let mine = store.dumps.filter { ($0.project(in: roots) ?? root) == root }
            .filter { filter.isEmpty || $0.text.localizedCaseInsensitiveContains(filter) || ($0.origin ?? "").localizedCaseInsensitiveContains(filter) || ($0.label ?? "").localizedCaseInsensitiveContains(filter) }
            .reversed()
        VStack(alignment: .leading, spacing: Metrics.section) {
            SectionCard(title: "Dumps", detail: mine.isEmpty || !store.on ? nil : "\(mine.count)") {
                if store.on && !mine.isEmpty {
                    TextField("Filter", text: $filter).textFieldStyle(.roundedBorder).frame(width: 160).controlSize(.small)
                    ActionButton("Clear", symbol: "trash") { store.clear(root, roots: roots) }.controlSize(.small)
                }
                Toggle("Catch dumps", isOn: Binding(get: { store.on }, set: { store.set($0, roots: roots) }))
                    .toggleStyle(.switch).controlSize(.mini)
                    .help("dump() calls from every PHP project Devtop starts land here instead of in the page or terminal. dd() still stops the request. Port \(String(PHPDev.dumpPort)).")
            } content: {
                VStack(spacing: 0) {
                    status
                    if store.on {
                        if mine.isEmpty {
                            Text(filter.isEmpty ? "Nothing yet. Call dump($value) anywhere in \((root as NSString).lastPathComponent); it shows here with the request or command it came from." : "No dumps match.")
                                .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(Metrics.cardPadding)
                        } else {
                            ForEach(Array(mine.enumerated()), id: \.element.id) { i, d in
                                DumpRow(dump: d, root: root)
                                if i < mine.count - 1 { RowDivider() }
                            }
                        }
                    }
                }
            }
        }
        .onAppear { store.start(roots: roots); store.seen[root] = Date() }
        .onDisappear { store.seen[root] = Date() }
    }

    /// Off, starting, failed, or listening with parts that still need a restart to send here.
    @ViewBuilder private var status: some View {
        switch store.state {
        case .off:
            VStack(alignment: .leading, spacing: 10) {
                Text("See what dump() prints without it landing in your page or JSON. Each dump keeps the request or command it came from and the line that made it, and opens in your editor. Nothing in the project changes.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ActionButton("Catch Dumps", symbol: "ant", role: .primary) { store.set(true, roots: roots) }.controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(Metrics.cardPadding)
        case .starting:
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Starting…").foregroundStyle(.secondary) }
                .frame(maxWidth: .infinity, alignment: .leading).padding(Metrics.cardPadding)
        case .failed(let why):
            HStack(spacing: 8) {
                Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(Color(nsColor: Tone.warning.color))
                Spacer()
                ActionButton("Try Again", symbol: "arrow.clockwise") { store.stop(); store.set(true, roots: roots) }
            }
            .font(.callout).controlSize(.small).padding(Metrics.cardPadding)
            RowDivider()
        case .listening:
            let stale = staleParts
            if !stale.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.clockwise.circle").foregroundStyle(Color(nsColor: Tone.warning.color))
                    Text("\(stale.map(\.1.name).joined(separator: ", ")) started before dumps were caught.").foregroundStyle(.secondary)
                    Spacer()
                    ActionButton(stale.count == 1 ? "Restart It" : "Restart Them", symbol: "arrow.clockwise") {
                        for (s, p) in stale { stacks.relaunch(s, p, model: model) }
                    }
                }
                .font(.callout).controlSize(.small).padding(.horizontal, Metrics.cardPadding).padding(.vertical, 10)
                RowDivider()
            }
        }
    }

    /// This project's running PHP parts that Devtop started without dumps.
    private var staleParts: [(Stack, StackPart)] {
        guard let s = stacks.stacks.first(where: { $0.root == root }) else { return [] }
        let procs = model.live.snapshot?.procs ?? []
        return s.parts.filter { p in
            guard PHPDev.runsPHP(p.command), case .ours(let st) = stacks.state(p, root, procs: procs) else { return false }
            return st.extras?.contains("dumps") != true
        }.map { (s, $0) }
    }
}

/// One dump: where it came from, the value, and a way to its line.
struct DumpRow: View {
    let dump: Dump, root: String
    @State private var open = false
    var body: some View {
        let lines = dump.text.split(separator: "\n", omittingEmptySubsequences: false)
        let long = lines.count > 14
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let l = dump.label { Chip("tag", l, .info) }
                if let o = dump.origin {
                    Chip(dump.command != nil ? "terminal" : "globe", o, .neutral, help: dump.uri ?? dump.command ?? "")
                }
                if let f = dump.file {
                    let shown = f.hasPrefix(root + "/") ? String(f.dropFirst(root.count + 1)) : (f as NSString).lastPathComponent
                    Button("\(shown)\(dump.line.map { ":\($0)" } ?? "")") { Integrations.openFile(f, line: dump.line ?? 1) }
                        .buttonStyle(.link).font(.caption.monospaced()).lineLimit(1).truncationMode(.head)
                        .help("Open in your editor")
                        .disabled(!FileManager.default.fileExists(atPath: f))
                }
                Spacer(minLength: 8)
                Text(dump.time, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                SquareIconButton("doc.on.doc", "Copy") { Format.copy(dump.text) }.controlSize(.small)
            }
            Text(long && !open ? lines.prefix(12).joined(separator: "\n") + "\n…" : dump.text)
                .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                .contentPanel(cornerRadius: 8)
            if long {
                Button(open ? "Show less" : "Show all \(lines.count) lines") { withAnimation(.snappy) { open.toggle() } }
                    .buttonStyle(.link).font(.caption)
            }
        }
        .padding(.horizontal, Metrics.cardPadding).padding(.vertical, 12)
    }
}
