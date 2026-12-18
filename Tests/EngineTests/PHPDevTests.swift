import XCTest
@testable import Engine

final class PHPDevTests: XCTestCase {
    var support = ""
    var suite = ""
    override func setUp() {
        support = Paths.support
        // Settings of its own: tests running at the same time in other processes share the standard ones.
        suite = "phpdev-tests-\(UUID().uuidString)"
        PHPDev.defaults = UserDefaults(suiteName: suite)!
        Paths.support = NSTemporaryDirectory() + "phpdev-\(UUID().uuidString)"
    }
    override func tearDown() {
        try? FileManager.default.removeItem(atPath: Paths.support)
        Paths.support = support
        PHPDev.defaults.removePersistentDomain(forName: suite)
        PHPDev.defaults = .standard
    }

    func testWhichCommandsRunPHP() {
        for c in ["php artisan serve --port=8010", "composer run dev", "symfony serve", "cd api && php -S 127.0.0.1:8000 -t public", "/opt/homebrew/bin/php84 worker.php", "frankenphp run"] {
            XCTAssertTrue(PHPDev.runsPHP(c), c)
        }
        for c in ["npm run dev", "next dev -p 4000", "python manage.py runserver", "graphql-php-thing"] {
            XCTAssertFalse(PHPDev.runsPHP(c), c)
        }
    }

    func testNothingChangesUnlessSwitchedOn() {
        let p = StackPart(name: "api", command: "php artisan serve")
        let r = PHPDev.prepared(p, root: "/w/shop")
        XCTAssertEqual(r.prefix, ""); XCTAssertEqual(r.command, "php artisan serve"); XCTAssertTrue(r.env.isEmpty)
        PHPDev.defaults.set(true, forKey: "catchDumps")
        XCTAssertTrue(PHPDev.prepared(StackPart(name: "web", command: "npm run dev"), root: "/w/shop").env.isEmpty)
    }

    func testDumpsAndXdebugVariables() {
        PHPDev.defaults.set(true, forKey: "catchDumps")
        PHPDev.setXdebug(true, root: "/w/shop", part: "api")
        let r = PHPDev.prepared(StackPart(name: "api", command: "php artisan serve"), root: "/w/shop")
        XCTAssertEqual(r.env["VAR_DUMPER_FORMAT"], "server")
        XCTAssertEqual(r.env["VAR_DUMPER_SERVER"], "127.0.0.1:8139")
        XCTAssertEqual(r.env["XDEBUG_MODE"], "debug,develop")
        XCTAssertEqual(r.env["PHP_IDE_CONFIG"], "serverName=shop")
        // Another part of the same project doesn't get Xdebug.
        XCTAssertNil(PHPDev.prepared(StackPart(name: "queue", command: "php artisan queue:work"), root: "/w/shop").env["XDEBUG_MODE"])
        if PHPDev.herdVersions().isEmpty {
            XCTAssertEqual(r.command, "php artisan serve --no-reload")
        } else {
            // Herd: an extra ini folder after Herd's own, and the command left as it is.
            XCTAssertEqual(r.command, "php artisan serve")
            XCTAssertTrue(r.prefix.contains("_INI_SCAN_DIR=\"${HERD_PHP_"), r.prefix)
            XCTAssertTrue(r.prefix.contains("-dumps"), r.prefix)
        }
    }

    func testShellLineSurvivesSpacesInPaths() throws {
        PHPDev.defaults.set(true, forKey: "catchDumps")
        let r = PHPDev.prepared(StackPart(name: "api", command: "php -v"), root: "/w/shop")
        guard !r.prefix.isEmpty else { throw XCTSkip("Herd isn't installed here") }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-c", r.prefix + "env | grep _INI_SCAN_DIR"]
        p.environment = [:]
        p.standardOutput = out
        try p.run(); p.waitUntilExit()
        let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertTrue(text.contains("Application Support/Herd/config/php/"), text)
        XCTAssertTrue(text.contains(Paths.support + "/php/"), text)
        XCTAssertFalse(text.contains("'"), text)
    }

    func testDumpParsingAndProject() {
        let line = #"{"time":1797139263.98,"text":"array:1 [\n  \"a\" => 1\n]\n","label":"cart","file":"/w/shop/api/app/Http/Kernel.php","line":12,"method":"GET","uri":"https://shop.test/orders?page=2"}"#
        let d = Dump.parse(line)
        XCTAssertEqual(d?.text, "array:1 [\n  \"a\" => 1\n]")
        XCTAssertEqual(d?.label, "cart")
        XCTAssertEqual(d?.origin, "GET /orders")
        XCTAssertEqual(d?.project(in: ["/w/shop", "/w/shop/api", "/w/blog"]), "/w/shop/api")
        XCTAssertNil(Dump.parse(#"{"ready":true}"#))
        let cli = Dump.parse(#"{"time":1,"text":"\"x\"","command":"/Users/me/w/shop/artisan rates:sync"}"#)
        XCTAssertEqual(cli?.origin, "artisan rates:sync")
    }

    /// Homebrew's PHP: what the check finds, and Xdebug loaded for the one part through an extra scan folder.
    func testHomebrewPHPXdebug() throws {
        let fm = FileManager.default, base = Paths.support + "/brew"
        let ext = base + "/lib/php/pecl/20240924", bin = base + "/Cellar/php/8.4.5/bin"
        try fm.createDirectory(atPath: ext, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: bin, withIntermediateDirectories: true)
        fm.createFile(atPath: bin + "/pecl", contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        let out = "84\t-\t\(ext)\t\(bin)/php"
        XCTAssertEqual(PHPDev.xdebugState(out, brewPrefix: base), .installable("8.4", pecl: bin + "/pecl"))
        XCTAssertEqual(PHPDev.xdebugState(out, brewPrefix: nil), .missing("8.4"))       // not Homebrew's PHP: nothing to build it with
        XCTAssertEqual(PHPDev.xdebugState("84\t3.4.2\t\(ext)\t\(bin)/php", brewPrefix: base), .loaded("3.4.2"))
        fm.createFile(atPath: ext + "/xdebug.so", contents: Data())
        XCTAssertEqual(PHPDev.xdebugState(out, brewPrefix: base), .available("8.4", so: ext + "/xdebug.so"))
        XCTAssertEqual(PHPDev.xdebugState("garbage", brewPrefix: base), .noPHP)

        PHPDev.setXdebug(true, root: "/w/shop", part: "api")
        PHPDev.setXdebugFile(ext + "/xdebug.so", root: "/w/shop", part: "api")
        let r = PHPDev.prepared(StackPart(name: "api", command: "php artisan serve --port=8010"), root: "/w/shop")
        XCTAssertTrue(r.prefix.hasPrefix("export PHP_INI_SCAN_DIR=\"${PHP_INI_SCAN_DIR}:"), r.prefix)
        XCTAssertEqual(r.command, "php artisan serve --no-reload --port=8010") // the reloader would drop the variable
        let ini = try String(contentsOfFile: Paths.support + "/php/api-20240924-xdebug/devtop-xdebug.ini", encoding: .utf8)
        XCTAssertTrue(ini.contains("zend_extension=\"\(ext)/xdebug.so\""), ini)
        // Run the line in a shell: the variable keeps PHP's usual folder (the empty entry) and adds Devtop's.
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = ["-c", r.prefix + "print -r -- $PHP_INI_SCAN_DIR"]; p.environment = [:]
        p.standardOutput = pipe; try p.run(); p.waitUntilExit()
        XCTAssertEqual(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .newlines), ":" + Paths.support + "/php/api-20240924-xdebug")
        // Another part, or the same one with Xdebug off, gets nothing.
        XCTAssertFalse(PHPDev.prepared(StackPart(name: "queue", command: "php artisan queue:work"), root: "/w/shop").prefix.contains("PHP_INI_SCAN_DIR"))
    }
}
