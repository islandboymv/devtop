import XCTest
@testable import Engine

/// trust_devtop_ca for PHP, for real: the php on this Mac, started with the environment a trusting part gets, calls a
/// local HTTPS server whose certificate comes from a made-up authority in a temporary folder (never Devtop's own).
/// Opt-in (DEVTOP_LIVE_PHP=1): it needs php, openssl and python3.
final class PHPTrustLiveTests: XCTestCase {
    var scratch = "", support = "", server: Process?

    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["DEVTOP_LIVE_PHP"] == "1" else { throw XCTSkip("Set DEVTOP_LIVE_PHP=1 to check PHP against a local HTTPS server.") }
        scratch = URL(fileURLWithPath: NSTemporaryDirectory() + "php-trust-\(UUID().uuidString.prefix(6))").resolvingSymlinksInPath().path
        try FileManager.default.createDirectory(atPath: scratch + "/www", withIntermediateDirectories: true)
        support = Paths.support; Paths.support = scratch + "/support"
    }
    override func tearDown() {
        server?.terminate(); server?.waitUntilExit()
        if !scratch.isEmpty { try? FileManager.default.removeItem(atPath: scratch); Paths.support = support; DevtopTrust.caCertificate = nil }
    }

    @discardableResult
    func run(_ tool: String, _ args: [String], env: [String: String]? = nil) -> (code: Int32, out: String) {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = [tool] + args
        p.currentDirectoryURL = URL(fileURLWithPath: scratch)
        if let env { p.environment = env }
        p.standardOutput = out; p.standardError = out
        guard (try? p.run()) != nil else { return (-1, "") }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: d, as: UTF8.self))
    }

    func testPHPTrustsAServerSignedByTheAuthority() throws {
        let s = scratch
        XCTAssertEqual(run("openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "ca.key", "-out", "ca.pem", "-days", "1", "-subj", "/CN=Made-up Test CA"]).code, 0)
        XCTAssertEqual(run("openssl", ["req", "-newkey", "rsa:2048", "-nodes", "-keyout", "srv.key", "-out", "srv.csr", "-subj", "/CN=localhost"]).code, 0)
        try "subjectAltName=DNS:localhost,IP:127.0.0.1\nbasicConstraints=CA:FALSE\nextendedKeyUsage=serverAuth\n".write(toFile: s + "/ext.cnf", atomically: true, encoding: .utf8)
        XCTAssertEqual(run("openssl", ["x509", "-req", "-in", "srv.csr", "-CA", "ca.pem", "-CAkey", "ca.key", "-CAcreateserial", "-out", "srv.pem", "-days", "1", "-extfile", "ext.cnf"]).code, 0)
        try "hello\n".write(toFile: s + "/www/index.html", atomically: true, encoding: .utf8)
        try """
        import http.server, ssl, sys, os
        os.chdir(sys.argv[1] + "/www")
        h = http.server.HTTPServer(("127.0.0.1", 0), http.server.SimpleHTTPRequestHandler)
        c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain(sys.argv[1] + "/srv.pem", sys.argv[1] + "/srv.key")
        h.socket = c.wrap_socket(h.socket, server_side=True)
        open(sys.argv[1] + "/port.tmp", "w").write(str(h.server_address[1])); os.rename(sys.argv[1] + "/port.tmp", sys.argv[1] + "/port")
        h.serve_forever()
        """.write(toFile: s + "/srv.py", atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env"); p.arguments = ["python3", "-I", s + "/srv.py", s]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); server = p
        var port = ""
        for _ in 0..<100 where port.isEmpty { port = (try? String(contentsOfFile: s + "/port", encoding: .utf8)) ?? ""; if port.isEmpty { usleep(50_000) } }
        XCTAssertFalse(port.isEmpty, "the test server started")
        try """
        <?php $u = "https://localhost:" . $argv[1] . "/";
        $r = @file_get_contents($u); echo "stream:", $r === false ? "FAIL" : trim($r), " ";
        $c = curl_init($u); curl_setopt($c, CURLOPT_RETURNTRANSFER, true); $x = curl_exec($c); echo "curl:", $x === false ? "FAIL" : trim($x), "\\n";
        """.write(toFile: s + "/t.php", atomically: true, encoding: .utf8)

        // Without trust, PHP refuses the made-up authority.
        let plain = run("php", ["t.php", port], env: ProcessInfo.processInfo.environment)
        XCTAssertTrue(plain.out.contains("stream:FAIL curl:FAIL"), plain.out)
        // With the environment a trusting PHP part starts with.
        DevtopTrust.caCertificate = s + "/ca.pem"
        try DevtopTrust.refresh()
        let part = StackPart(name: "api", folder: "", command: "php artisan serve", port: nil, env: DevtopTrust.environment([.node, .php]))
        let trusted = run("php", ["t.php", port], env: StackRunner.environment(for: part))
        XCTAssertEqual(trusted.out.trimmingCharacters(in: .whitespacesAndNewlines), "stream:hello curl:hello", trusted.out)
        // PHP's own configuration still loads (Herd's scan folder, for one), before Devtop's file.
        let ini = run("php", ["--ini"], env: StackRunner.environment(for: part)).out
        XCTAssertTrue(ini.contains(DevtopTrust.phpFolder + "/zz-devtop-ca.ini"), ini)
        let normal = run("php", ["--ini"], env: ProcessInfo.processInfo.environment).out
        if let line = normal.split(separator: "\n").first(where: { $0.hasPrefix("Additional .ini files parsed") }), let first = line.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces),
           !first.isEmpty, first != "(none)" {
            XCTAssertTrue(ini.contains(first.split(separator: ",").first.map(String.init) ?? first), "PHP's own .ini files are still read: \(ini)")
        }
    }
}
