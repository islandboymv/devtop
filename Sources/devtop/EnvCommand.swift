import Engine
import Foundation

// devtop env: fill .env values from 1Password or a team secrets file. Values are never printed, only key names.

let envUsage = """
devtop env fill [--dry-run] [--yes]           fill .env from 1Password (op://vault/item/field references in .env.example,
                                              .env.devtop or .devtop.yaml's secrets:), in this folder and its apps.
                                              Lists each vault, item and field first and asks; --yes skips the question
devtop env share <keys…> [-o file] [--all] [--yes]
                                              encrypt .env settings into a file (default .env.devtop.enc) with a passphrase;
                                              name an app's key as apps/api/KEY. Asks before replacing a file
devtop env import [file] [--yes] [--overwrite]
                                              add the file's settings that .env is missing; --overwrite also replaces
                                              settings set differently (they're listed first)
The passphrase is asked for without echo, or read from DEVTOP_ENV_PASSPHRASE for scripts; a new file's passphrase needs
\(EnvSecrets.minimumPassphrase) characters or more. Without a terminal, writing needs --yes.
"""

func envCommand(_ a: [String]) {
    let root = FileManager.default.currentDirectoryPath
    switch a.first {
    case "fill": envFill(root, dryRun: a.contains("--dry-run"), yes: a.contains("--yes") || a.contains("-y"))
    case "share": envShare(root, Array(a.dropFirst()))
    case "import": envImport(root, Array(a.dropFirst()))
    case nil, "help", "--help", "-h": print(envUsage)
    default: fail(envUsage, 2)
    }
}

/// The folder and its apps' folders, root first.
private func envFolders(_ root: String) -> [String] {
    var out = [root]
    for p in ProjectPart.read(root) where !p.folder.isEmpty { out.append(root + "/" + p.folder) }
    for f in EnvFolders.folders(root) where !out.contains(f) { out.append(f) }
    return out
}
private func relative(_ dir: String, _ root: String) -> String { dir == root ? ".env" : String(dir.dropFirst(root.count + 1)) + "/.env" }

/// Asks y/N at the terminal; without one, only `yes` (from --yes) goes ahead.
private func confirm(_ question: String, yes: Bool) -> Bool {
    if yes { return true }
    guard isatty(0) != 0 else { fail("Not asking without a terminal: add --yes to go ahead.", 2) }
    print(question + " [y/N] ", terminator: "")
    return ["y", "yes"].contains(readLine()?.trimmingCharacters(in: .whitespaces).lowercased() ?? "")
}

private func envFill(_ root: String, dryRun: Bool, yes: Bool) {
    let todo = envFolders(root).map { ($0, EnvSecrets.unfilled($0)) }.filter { !$0.1.isEmpty }
    if todo.isEmpty { print("Nothing to fill: every 1Password reference already has a value in .env."); return }
    let p = EnvSecrets.printable
    if dryRun {
        for (dir, refs) in todo { for r in refs { print("\(p(relative(dir, root)))\t\(p(r.key))\t\(p(r.ref))") } }
        return
    }
    // The project's files choose which 1Password items are read: list every one and ask first.
    let all = todo.flatMap(\.1)
    let review = EnvSecrets.review(all, root: root)
    print("This project asks to read from 1Password:")
    for (dir, refs) in todo {
        print("  \(p(relative(dir, root))):")
        for l in EnvSecrets.review(refs, root: root).lines { print("    " + l) }
    }
    for w in review.warnings { print("\nWarning: " + w) }
    guard confirm("\nRead \(all.count) \(all.count == 1 ? "value" : "values") and write \(all.count == 1 ? "it" : "them") into .env?", yes: yes) else { print("Nothing read."); exit(1) }
    EnvSecrets.Approvals.approve(root, vaults: Set(all.map(\.vault)))
    let op = EnvSecrets.OnePassword.locate()
    var failed = false
    for (dir, refs) in todo {
        do {
            let r = try EnvSecrets.fill(dir, references: refs, op: op, root: root)
            if !r.filled.isEmpty { print("\(p(relative(dir, root))): filled \(r.filled.joined(separator: ", "))") }
            for f in r.failed { failed = true; FileHandle.standardError.write(Data("\(relative(dir, root)): couldn't read \(p(f.key)): \(p(f.reason))\n".utf8)) }
        } catch { fail(error.localizedDescription) }
    }
    if failed { exit(1) }
}

/// The passphrase: DEVTOP_ENV_PASSPHRASE, else typed at the terminal without echo (twice when `confirm`).
private func passphrase(confirm: Bool) -> String {
    if let p = ProcessInfo.processInfo.environment["DEVTOP_ENV_PASSPHRASE"], !p.isEmpty {
        // A new file gets the same rule as a typed passphrase.
        if confirm, let why = EnvSecrets.passphraseProblem(p) { fail("DEVTOP_ENV_PASSPHRASE: " + why, 2) }
        return p
    }
    func ask(_ prompt: String) -> String {
        var buf = [CChar](repeating: 0, count: 1024)
        guard let r = readpassphrase(prompt, &buf, buf.count, 0x02 /* RPP_REQUIRE_TTY */) else {
            fail("No terminal to ask for the passphrase. Set DEVTOP_ENV_PASSPHRASE.", 2)
        }
        defer { memset_s(&buf, buf.count, 0, buf.count) }
        return String(cString: r)
    }
    let p = ask("Passphrase: ")
    guard confirm else { return p }
    if let why = EnvSecrets.passphraseProblem(p) { fail(why + " For example: " + EnvSecrets.suggestPassphrase(), 2) }
    if ask("Again: ") != p { fail("The passphrases don't match.", 2) }
    return p
}

private func envShare(_ root: String, _ a: [String]) {
    var keys: [String] = [], output = EnvSecrets.teamFile, all = false, yes = false, i = 0
    while i < a.count {
        switch a[i] {
        case "-o", "--output":
            guard i + 1 < a.count else { fail("Give a file after -o.", 2) }
            output = a[i + 1]; i += 1
        case "--all": all = true
        case "--yes", "-y": yes = true
        default: keys.append(a[i])
        }
        i += 1
    }
    let available = EnvSecrets.shareable(root).map(\.entry)
    let pick: [EnvSecrets.Entry]
    if all { pick = available.filter { !$0.value.isEmpty } }
    else {
        if keys.isEmpty { fail("Name the keys to share, for example: devtop env share STRIPE_SECRET apps/api/JWT_SECRET", 2) }
        let missing = keys.filter { k in !available.contains { $0.id == k } }
        if !missing.isEmpty { fail("Not in .env: \(missing.map(EnvSecrets.printable).joined(separator: ", "))") }
        pick = keys.compactMap { k in available.first { $0.id == k } }
    }
    if pick.isEmpty { fail("Nothing to share.") }
    if FileManager.default.fileExists(atPath: output),
       !confirm("\(EnvSecrets.printable(output)) exists. Replace it (anyone importing it then needs the new passphrase)?", yes: yes) { print("Nothing saved."); exit(1) }
    let pass = passphrase(confirm: true)
    do {
        try EnvSecrets.seal(pick, passphrase: pass).write(toFile: output, atomically: true, encoding: .utf8)
        print("Saved \(pick.count) \(pick.count == 1 ? "setting" : "settings") to \(output): \(pick.map(\.id).joined(separator: ", "))")
        print("Send the passphrase another way than the file.")
    } catch { fail("Couldn't save \(output): \(error.localizedDescription)") }
}

private func envImport(_ root: String, _ a: [String]) {
    let file = a.first { !$0.hasPrefix("-") } ?? EnvSecrets.teamFile
    let overwrite = a.contains("--overwrite"), yes = a.contains("--yes") || a.contains("-y")
    guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { fail("Can't read \(EnvSecrets.printable(file)).") }
    let entries: [EnvSecrets.Entry]
    do { entries = try EnvSecrets.open(text, passphrase: passphrase(confirm: false)) } catch { fail(error.localizedDescription) }
    let plan = EnvSecrets.plan(root, entries)
    func show(_ title: String, _ kind: EnvSecrets.Change.Kind) {
        let l = plan.filter { $0.kind == kind }
        if !l.isEmpty { print("\(title): \(l.map { EnvSecrets.printable($0.id) }.joined(separator: ", "))") }
    }
    show("Add", .add)
    show(overwrite ? "Replace" : "Set differently, kept (use --overwrite to replace)", .replace)
    show("Already the same", .same)
    show("Skipped, no such folder", .noFolder)
    show("Skipped, the value holds a line or page separator .env can't hold", .unwritable)
    let write = plan.filter { $0.kind == .add || (overwrite && $0.kind == .replace) }
    if write.isEmpty { print("Nothing to write."); return }
    guard confirm("Write \(write.count) to .env?", yes: yes) else { print("Nothing written."); exit(1) }
    do { try EnvSecrets.apply(root, write); print("Wrote \(write.count) \(write.count == 1 ? "setting" : "settings"). A copy of the old .env is kept in \(EnvSecrets.backupFolder).") }
    catch { fail("Couldn't write .env: \(error.localizedDescription)") }
}
