import XCTest
import Engine
@testable import DevtopUI

/// Server cards name the framework or service, not the runtime under it. These cover the command, a container's image,
/// each language's project files, and the runtime fallback, using throwaway project folders.
@MainActor final class FrameworksTests: XCTestCase {
    private var dirs: [String] = []
    override func tearDown() { dirs.forEach { try? FileManager.default.removeItem(atPath: $0) }; dirs = [] }

    private func proc(_ name: String, _ label: String, _ command: String, root: String? = nil) -> Proc {
        Proc(key: ProcKey(pid: 1, start: 1), ppid: 0, uid: 501, name: name, label: label, command: command, projectRoot: root)
    }
    /// A fresh project folder holding the given files.
    private func project(_ files: [String: String]) -> String {
        let dir = NSTemporaryDirectory() + "devtop-fw-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for (name, text) in files { try? text.write(toFile: dir + "/" + name, atomically: true, encoding: .utf8) }
        dirs.append(dir)
        return dir
    }
    private func container(_ image: String) -> Container {
        Container(id: "c", name: "c", image: image, state: "running", status: "Up", compose: nil, folder: nil, ports: [])
    }

    /// A script in another language isn't the project's own app.
    func testAnotherLanguagesScriptKeepsItsOwnName() {
        let swift = project(["Package.swift": "// swift-tools-version:6.0"]), next = project(["package.json": #"{"dependencies":{"next":"16"}}"#])
        XCTAssertEqual(Frameworks.of(proc("Python", "fake.py", "python3 scripts/fake.py 8198", root: swift))?.name, "Python")
        XCTAssertEqual(Frameworks.of(proc("Python", "http.server", "python3 -m http.server 4019", root: swift))?.name, "Static files")
        XCTAssertEqual(Frameworks.of(proc("node", "npm run dev", "node server.js", root: next))?.name, "Next.js")
    }
    func testCommandNamesTheFramework() {
        XCTAssertEqual(Frameworks.of(proc("node", "Next server", "next-server (v16.0.1)"))?.name, "Next.js")
        XCTAssertEqual(Frameworks.of(proc("node", "Expo run:ios", "node /a/node_modules/.bin/expo run:ios"))?.title, "Expo · iOS")
        XCTAssertEqual(Frameworks.of(proc("php84", "artisan serve", "/Herd/bin/php84 -S 127.0.0.1:8010 /a/vendor/laravel/framework/server.php"))?.name, "Laravel")
        XCTAssertEqual(Frameworks.of(proc("python3.12", "Uvicorn app:main", "python3.12 -m uvicorn app:main"))?.name, "FastAPI")
        XCTAssertEqual(Frameworks.of(proc("beam.smp", "beam.smp", "beam.smp -- mix phx.server"))?.name, "Phoenix")
    }

    func testServicesAndDatabases() {
        XCTAssertEqual(Frameworks.of(proc("redis-server", "redis-server", "/x/redis-server *:6379"))?.logo, "redis")
        let mysql = Frameworks.of(proc("mysqld", "mysqld", "/x/mysqld --port=3306"))
        XCTAssertEqual(mysql?.name, "MySQL"); XCTAssertNil(mysql?.logo)
        XCTAssertEqual(Frameworks.of(proc("postgres", "postgres", "/x/postgres -D /data"))?.name, "PostgreSQL")
    }

    func testContainersAreNamedByTheirImage() {
        let docker = proc("com.docker.backend", "Docker", "/Applications/Docker.app/Contents/MacOS/com.docker.backend")
        XCTAssertEqual(Frameworks.of(docker, container: container("lucaslorentz/caddy-docker-proxy:2.10-alpine"))?.name, "Caddy")
        XCTAssertEqual(Frameworks.of(docker, container: container("postgis/postgis:16-3.4"))?.name, "PostgreSQL")
        XCTAssertEqual(Frameworks.of(docker, container: container("axllent/mailpit"))?.name, "Mailpit")
        XCTAssertNil(Frameworks.of(docker, container: container("acme/billing-api:dev")), "an unknown image is left to the Docker whale")
    }

    func testProjectFilesNameTheFramework() {
        func node(_ files: [String: String]) -> String? { Frameworks.of(proc("node", "node server.js", "node server.js", root: project(files)))?.name }
        XCTAssertEqual(node(["package.json": #"{"dependencies":{"express":"^4","react":"^18"}}"#]), "Express")
        XCTAssertEqual(node(["package.json": #"{"dependencies":{"next":"15","react":"^18"}}"#]), "Next.js", "the framework wins over React")
        XCTAssertEqual(node(["package.json": #"{"devDependencies":{"@sveltejs/kit":"2","vite":"5"}}"#]), "SvelteKit")
        func any(_ name: String, _ files: [String: String]) -> String? { Frameworks.of(proc(name, name, name, root: project(files)))?.name }
        XCTAssertEqual(any("php", ["composer.json": #"{"require":{"laravel/framework":"^11"}}"#]), "Laravel")
        XCTAssertEqual(any("python3", ["requirements.txt": "Django==5.0\n"]), "Django")
        XCTAssertEqual(any("ruby", ["Gemfile": "gem 'rails', '~> 7'\n"]), "Rails")
        XCTAssertEqual(any("api", ["go.mod": "module x\nrequire github.com/gin-gonic/gin v1.9\n"]), "Gin")
        XCTAssertEqual(any("api", ["go.mod": "module x\n"]), "Go")
        XCTAssertEqual(any("server", ["Cargo.toml": "[dependencies]\naxum = \"0.7\"\n"]), "Axum")
        XCTAssertEqual(any("java", ["pom.xml": "<artifactId>spring-boot-starter-web</artifactId>"]), "Spring Boot")
        XCTAssertEqual(any("App", ["App.csproj": #"<Project Sdk="Microsoft.NET.Sdk.Web"></Project>"#]), "ASP.NET Core")
    }

    func testFallsBackToTheRuntime() {
        XCTAssertEqual(Frameworks.of(proc("node", "node index.js", "node index.js"))?.name, "Node.js")
        XCTAssertEqual(Frameworks.of(proc("python3.12", "python3.12 app.py", "python3.12 app.py"))?.name, "Python")
        XCTAssertNil(Frameworks.of(proc("Safari", "Safari", "/Applications/Safari.app/Contents/MacOS/Safari")))
    }

    /// Vite or React in package.json builds a server app's assets; the app is still Laravel, Rails or Django.
    func testAServerFrameworkWinsOverItsAssetTools() {
        let vite = #"{"devDependencies": {"vite": "^7", "react": "^19"}}"#
        XCTAssertEqual(Frameworks.project(project(["package.json": vite, "composer.json": #"{"require": {"laravel/framework": "^12"}}"#]))?.name, "Laravel")
        XCTAssertEqual(Frameworks.project(project(["package.json": vite, "Gemfile": "gem 'rails'"]))?.name, "Rails")
        XCTAssertEqual(Frameworks.project(project(["package.json": vite, "requirements.txt": "Django==5.2"]))?.name, "Django")
        // On their own, or beside a bare language (a Tauri app's Rust), they do say what the app is.
        XCTAssertEqual(Frameworks.project(project(["package.json": vite]))?.name, "React", "the library says more than the tool that builds it")
        XCTAssertEqual(Frameworks.project(project(["package.json": vite, "Cargo.toml": "[package]"]))?.name, "React")
        // A JavaScript server framework isn't an asset tool.
        XCTAssertEqual(Frameworks.project(project(["package.json": #"{"dependencies": {"next": "16"}}"#, "composer.json": #"{"require": {"laravel/framework": "^12"}}"#]))?.name, "Next.js")
    }

    func testTheLibraryIsNamedRatherThanVite() {
        let svelte = project(["package.json": #"{"devDependencies":{"svelte":"5","vite":"8"}}"#])
        XCTAssertEqual(Frameworks.project(svelte)?.name, "Svelte")
        XCTAssertEqual(Frameworks.of(proc("node", "Vite", "node /a/node_modules/.bin/vite --port 4990", root: svelte))?.name, "Svelte", "running, too")
        XCTAssertEqual(Frameworks.project(project(["package.json": #"{"devDependencies":{"vue":"3","vite":"8"}}"#]))?.name, "Vue")
        XCTAssertEqual(Frameworks.project(project(["package.json": #"{"devDependencies":{"vite":"8"}}"#]))?.name, "Vite")
        XCTAssertEqual(Frameworks.project(project(["package.json": #"{"devDependencies":{"wrangler":"4"}}"#]))?.name, "Cloudflare Workers")
    }

    func testWhatAProjectIsAlsoBuiltWith() throws {
        func names(_ files: [String: String], _ command: String = "npm run dev") -> [String] {
            Frameworks.of(Stack(root: project(files), parts: [StackPart(name: "web", folder: "", command: command, port: 4990)])).map(\.name)
        }
        XCTAssertEqual(names(["package.json": #"{"dependencies":{"next":"16","payload":"3"}}"#]), ["Next.js", "Payload"])
        XCTAssertEqual(names(["composer.json": #"{"require":{"laravel/framework":"12","filament/filament":"3"}}"#]), ["Laravel", "Filament"])
        XCTAssertEqual(names(["package.json": #"{"dependencies":{"express":"5","vue":"3","vite":"8"}}"#]), ["Express", "Vue"])
        XCTAssertEqual(names(["package.json": "{}"], "PORT=4990 npm start"), ["Node.js"], "settings in front of the command")
        let root = project([:])
        try FileManager.default.createDirectory(atPath: root + "/shop-tool", withIntermediateDirectories: true)
        try "<?php\n/* Plugin Name: Shop Tool */".write(toFile: root + "/shop-tool/shop-tool.php", atomically: true, encoding: .utf8)
        XCTAssertEqual(Frameworks.alongside(root).map(\.name), ["WordPress"])
    }

    func testAStoppedProjectIsNamedByItsParts() throws {
        let root = project([:])
        for (f, name, text) in [("shop-api", "composer.json", #"{"require":{"laravel/framework":"^12"}}"#), ("shop-web", "package.json", #"{"dependencies":{"next":"16","react":"^19"}}"#), ("tool", "package.json", "{}")] {
            try FileManager.default.createDirectory(atPath: root + "/" + f, withIntermediateDirectories: true)
            try text.write(toFile: root + "/" + f + "/" + name, atomically: true, encoding: .utf8)
        }
        let s = Stack(root: root, parts: [StackPart(name: "api", folder: "shop-api", command: "php artisan serve --port=8990", port: 8990), StackPart(name: "web", folder: "shop-web", command: "npm run dev", port: 4990),
                                          StackPart(name: "tool", folder: "tool", command: "pnpm tool", port: 4991)])
        XCTAssertEqual(Frameworks.of(s).map(\.name), ["Next.js", "Laravel"], "the site first, and no Node.js beside them")
        func at(_ port: UInt16, _ part: String? = nil) -> String? { Frameworks.of(port: port, part: part, project: root, stacks: [s])?.name }
        XCTAssertEqual(at(8990), "Laravel"); XCTAssertEqual(at(4990), "Next.js"); XCTAssertEqual(at(4991), "Node.js")
        XCTAssertEqual(at(4999, "web"), "Next.js", "a domain whose port moved keeps its part"); XCTAssertNil(at(4999))
    }
    /// A search server or database started with a project says nothing about what the project is.
    func testADataServiceNeverNamesTheProject() {
        let stack = Stack(root: "/nowhere/shop", parts: [StackPart(name: "web", command: "npm run dev", port: 4000), StackPart(name: "search", command: "docker compose up meilisearch"), StackPart(name: "cache", command: "redis-server")])
        XCTAssertEqual(Frameworks.of(stack).map(\.name), ["Node.js"])
    }
    func testAnAppsOwnFolderWinsOverItsProject() throws {
        let root = project(["package.json": #"{"dependencies":{"next":"16"}}"#])
        try FileManager.default.createDirectory(atPath: root + "/api", withIntermediateDirectories: true)
        try "fastapi==0.1\n".write(toFile: root + "/api/requirements.txt", atomically: true, encoding: .utf8)
        let p = Proc(key: ProcKey(pid: 1, start: 1), ppid: 0, uid: 501, name: "python3.12", label: "Python", command: "python3 -c spawn_main", cwd: root + "/api", projectRoot: root)
        XCTAssertEqual(Frameworks.of(p)?.name, "FastAPI")
    }
}
