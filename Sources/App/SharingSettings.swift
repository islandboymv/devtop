import Engine
import SwiftUI

/// Settings › Sharing: the tunnel tools and accounts public links use, managed here so nobody needs Terminal.
struct SharingSettings: View {
    @ObservedObject var shares: ShareStore
    @State private var token = ""
    @State private var changingToken = false
    @State private var working = false
    @State private var confirmCloudflareSignOut = false

    var body: some View {
        Form {
            SwiftUI.Section {
                toolRow(.cloudflared)
                LabeledContent {
                    HStack(spacing: 8) {
                        if shares.connecting { ProgressView().controlSize(.small); Text("Approve in your browser…").foregroundStyle(.secondary) }
                        else if shares.accountConnected {
                            Text(shares.domain ?? "Signed in").foregroundStyle(.secondary)
                            Button("Switch Domain…") { Task { shares.toolProblem = await shares.switchDomain() } }
                            Button("Sign Out") { confirmCloudflareSignOut = true }
                        } else {
                            Text("Not signed in").foregroundStyle(.secondary)
                            Button("Sign In…") { Task { shares.toolProblem = await shares.connectAccount() } }.disabled(shares.toolStatus[.cloudflared]?.version == nil)
                        }
                    }
                } label: { label("Account", "For permanent links on your own domain. Temporary links need no account.") }
            } header: { Text("Cloudflare") }

            SwiftUI.Section {
                toolRow(.ngrok)
                LabeledContent {
                    HStack(spacing: 8) {
                        if shares.ngrokSignedIn && !changingToken {
                            Text("Signed in").foregroundStyle(.secondary)
                            Button("Use Another Account…") { changingToken = true }
                            Button("Sign Out") { shares.signOutNgrok() }
                        } else {
                            SecureField("Authtoken", text: $token).inputField().frame(width: 220)
                            Button(working ? "Saving…" : "Sign In") {
                                working = true
                                Task {
                                    shares.toolProblem = await shares.signInNgrok(token); working = false
                                    if shares.toolProblem == nil { token = ""; changingToken = false }
                                }
                            }.disabled(token.isEmpty || working || shares.toolStatus[.ngrok]?.version == nil)
                            if changingToken { Button("Cancel") { changingToken = false; token = "" } }
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Account")
                        if shares.ngrokSignedIn && !changingToken {
                            Text("Links open under this account.").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("Needs an authtoken. [Get yours](https://dashboard.ngrok.com/get-started/your-authtoken)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: { Text("ngrok") }

            SwiftUI.Section {
                if shares.permanent.isEmpty {
                    Text("None yet. Share a server and choose Permanent.").foregroundStyle(.secondary)
                } else {
                    ForEach(shares.permanent) { l in
                        LabeledContent {
                            HStack(spacing: 8) {
                                Text("\(l.ngrok ? "ngrok" : "Cloudflare") · to :\(String(l.port))").foregroundStyle(.secondary)
                                Toggle("", isOn: Binding(get: { l.on }, set: { shares.setOn(l.hostname, $0) })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                            }
                        } label: { label(l.hostname, l.name) }
                    }
                }
            } header: { Text("Permanent links") } footer: {
                Text("Served while Devtop is open; they start again when it opens. Remove one from Servers › Public links.").foregroundStyle(.secondary)
            }

            if let p = shares.toolProblem {
                SwiftUI.Section {
                    Label { Text(p).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle") }
                        .foregroundStyle(Color(nsColor: Tone.critical.color))
                }
            }
        }
        .formStyle(.grouped)
        .task { await shares.refreshTools(); if shares.accountConnected { await shares.loadDomain() } }
        .confirmationDialog("Sign out of Cloudflare?", isPresented: $confirmCloudflareSignOut) {
            Button("Sign Out", role: .destructive) { shares.signOutCloudflare() }
        } message: {
            Text("Permanent links you made keep working. To make new ones, sign in again.")
        }
    }

    /// The tool: version, an update when Homebrew has one, or Install.
    private func toolRow(_ t: SharingTool) -> some View {
        let s = shares.toolStatus[t]
        return LabeledContent {
            HStack(spacing: 8) {
                if shares.updatingTool == t || (shares.installing && s?.version == nil) {
                    ProgressView().controlSize(.small); Text(s?.version == nil ? "Installing…" : "Updating…").foregroundStyle(.secondary)
                } else if s == nil {
                    ProgressView().controlSize(.small)
                } else if let v = s?.version {
                    if let n = s?.newer {
                        Text("\(v) → \(n)").foregroundStyle(Color(nsColor: Tone.warning.color)).fixedSize().help("\(n) is available")
                        Button("Update") { Task { await shares.update(t) } }.disabled(shares.updatingTool != nil)
                    } else if s?.brew == false {
                        // Not from Homebrew: whether there is a newer one is for its own updater to say.
                        Text(v).foregroundStyle(.secondary)
                        Button("Update") { Task { await shares.update(t) } }.disabled(shares.updatingTool != nil).help("Runs \(t.rawValue) update, which does nothing when it is current")
                    } else {
                        Text("\(v) · up to date").foregroundStyle(.secondary)
                        Button("Check Again") { Task { await shares.refreshTools() } }
                    }
                } else if Brew.installed {
                    Text("Not installed").foregroundStyle(.secondary)
                    Button("Install") { Task { await shares.installTool(t) } }
                        .disabled(shares.installing)
                        .help("Installs it with Homebrew: brew install \(t == .ngrok ? "--cask " : "")\(t.rawValue)")
                } else {
                    Text("Not installed").foregroundStyle(.secondary)
                    Menu("Install") {
                        Button("Get Homebrew First…") { NSWorkspace.shared.open(Brew.site) }
                        Button("Download \(t.rawValue)…") { NSWorkspace.shared.open(t.download) }
                        Divider()
                        Button("Check Again") { Task { await shares.refreshTools() } }
                    }.fixedSize()
                    .help("Devtop installs it with Homebrew, which isn't on this Mac")
                }
            }
        } label: {
            label(t.rawValue, s?.brew == true ? "Installed with Homebrew" : t == .cloudflared ? "Cloudflare's free tunnel tool" : "ngrok's tunnel tool")
        }
    }
    private func label(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) { Text(title); Text(detail).font(.caption).foregroundStyle(.secondary) }
    }
}
