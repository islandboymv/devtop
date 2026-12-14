import Foundation

/// Lets a part's own server code trust Devtop's local HTTPS (a call to https://auth.shop.test from the back end), through
/// its environment only: nothing in the project and no php.ini is changed.
///
/// - Node: NODE_EXTRA_CA_CERTS names Devtop's certificate authority; Node adds it to its own roots.
/// - PHP: PHP_INI_SCAN_DIR adds a folder of Devtop's with one .ini file that points curl.cainfo and openssl.cafile at a
///   bundle of the system's roots and Devtop's authority. The leading empty entry keeps PHP's own scan folder, and the
///   folder comes after it, so this file wins over a php.ini that sets the same two. Herd's PHP decides its scan folder
///   itself from HERD_PHP_<version>_INI_SCAN_DIR and ignores PHP_INI_SCAN_DIR, so when a part starts that is set too,
///   for each Herd version, as Herd's own folder followed by Devtop's.
/// - Python: SSL_CERT_FILE and REQUESTS_CA_BUNDLE name the same bundle (it holds the system's roots, so other HTTPS
///   keeps working).
public enum DevtopTrust {
    public enum Runtime: String, CaseIterable, Sendable { case node, php, python }

    static var folder: String { Paths.support + "/Trust" }
    /// The system's roots followed by Devtop's certificate authority.
    public static var bundle: String { folder + "/devtop-ca-bundle.pem" }
    /// The folder PHP scans for Devtop's .ini file.
    public static var phpFolder: String { folder + "/php" }
    static var phpIni: String { phpFolder + "/zz-devtop-ca.ini" }
    public static var phpScanDir: String { ":" + phpFolder }
    nonisolated(unsafe) static var systemRoots = "/etc/ssl/cert.pem"
    nonisolated(unsafe) static var herdConfig = NSHomeDirectory() + "/Library/Application Support/Herd/config/php"
    nonisolated(unsafe) static var caCertificate: String?
    static var ca: String { caCertificate ?? LocalDomainsConfig.caCertificate }

    /// What a part runs on, from its command and the files in its folder. Node is always included: it was the only
    /// one before, and the setting does nothing to anything else.
    public static func runtimes(command: String, folder: String?) -> [Runtime] {
        let c = command.lowercased()
        let has = { (f: String) in folder.map { FileManager.default.fileExists(atPath: $0 + "/" + f) } ?? false }
        var out: [Runtime] = [.node]
        if ["php", "artisan", "composer", "frankenphp", "octane"].contains(where: c.contains) || has("artisan") || has("composer.json") { out.append(.php) }
        if ["python", "manage.py", "uvicorn", "flask", "gunicorn", "hypercorn", "django", "pipenv", "poetry run", "uv run"].contains(where: c.contains)
            || has("manage.py") || has("pyproject.toml") || has("requirements.txt") { out.append(.python) }
        return out
    }

    /// The environment variables for these runtimes.
    public static func environment(_ runtimes: [Runtime]) -> [String: String] {
        var env: [String: String] = [:]
        for r in runtimes {
            switch r {
            case .node: env["NODE_EXTRA_CA_CERTS"] = ca
            case .php: env["PHP_INI_SCAN_DIR"] = phpScanDir
            case .python: env["SSL_CERT_FILE"] = bundle; env["REQUESTS_CA_BUNDLE"] = bundle
            }
        }
        return env
    }

    /// Whether a part's variable is one this sets.
    public static func isOurs(_ key: String, _ value: String) -> Bool {
        switch key {
        case "NODE_EXTRA_CA_CERTS": value == ca
        case "PHP_INI_SCAN_DIR": value == phpScanDir
        case "SSL_CERT_FILE", "REQUESTS_CA_BUNDLE": value == bundle
        default: false
        }
    }
    /// The runtimes a part's environment trusts Devtop for.
    public static func trusted(_ env: [String: String]?) -> [Runtime] {
        guard let env else { return [] }
        return Runtime.allCases.filter { r in environment([r]).allSatisfy { env[$0.key] == $0.value } }
    }
    public static func remove(from env: inout [String: String]) {
        for (k, v) in env where isOurs(k, v) { env[k] = nil }
    }

    /// Writes the bundle and the .ini file when they are missing or out of date (a new certificate authority). The bundle
    /// holds the system's roots only until Devtop's local domains are set up.
    public static func refresh() throws {
        let fm = FileManager.default
        try fm.createDirectory(atPath: phpFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        var text = (try? String(contentsOfFile: systemRoots, encoding: .utf8)) ?? ""
        if !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
        if let mine = try? String(contentsOfFile: ca, encoding: .utf8), mine.contains("BEGIN CERTIFICATE") {
            text += "\n# \(LocalDomainsConfig.caName)\n" + mine + (mine.hasSuffix("\n") ? "" : "\n")
        }
        try write(text, to: bundle)
        try write("; Written by Devtop: lets PHP trust Devtop's local HTTPS. Used only by parts that trust Devtop's certificates.\n"
                  + "curl.cainfo=\"\(bundle)\"\nopenssl.cafile=\"\(bundle)\"\n", to: phpIni)
    }
    /// Refreshes the bundle once it exists, after devtopd makes a new certificate authority.
    public static func refreshIfUsed() {
        if FileManager.default.fileExists(atPath: bundle) { try? refresh() }
    }
    static func write(_ text: String, to path: String) throws {
        if (try? String(contentsOfFile: path, encoding: .utf8)) == text { return }
        try Data(text.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    /// Herd's PHP versions: the folders under Herd's config/php named by a version (84, 83…).
    static func herdVersions() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: herdConfig)) ?? []).filter { !$0.isEmpty && $0.allSatisfy(\.isNumber) }.sorted()
    }

    /// When a part starts: the bundle brought up to date, a PHP_INI_SCAN_DIR the developer already has kept in front of
    /// Devtop's folder, and Herd's own variables set. Does nothing for a part that doesn't trust Devtop for PHP or Python.
    public static func prepare(_ env: inout [String: String], base: [String: String]) {
        let php = env["PHP_INI_SCAN_DIR"] == phpScanDir
        guard php || env["SSL_CERT_FILE"] == bundle || env["REQUESTS_CA_BUNDLE"] == bundle else { return }
        try? refresh()
        guard php else { return }
        if let own = base["PHP_INI_SCAN_DIR"], !own.isEmpty, !own.split(separator: ":").contains(Substring(phpFolder)) {
            env["PHP_INI_SCAN_DIR"] = own + ":" + phpFolder
        }
        for v in herdVersions() {
            let key = "HERD_PHP_\(v)_INI_SCAN_DIR"
            let own = base[key].flatMap { $0.isEmpty ? nil : $0 } ?? herdConfig + "/" + v + "/"
            env[key] = own.split(separator: ":").contains(Substring(phpFolder)) ? own : own + ":" + phpFolder
        }
    }
}
