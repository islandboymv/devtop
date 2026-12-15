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
        XCTAssertEqual(Frameworks.project(project(["package.json": vite]))?.name, "Vite")
        XCTAssertEqual(Frameworks.project(project(["package.json": vite, "Cargo.toml": "[package]"]))?.name, "Vite")
        // A JavaScript server framework isn't an asset tool.
        XCTAssertEqual(Frameworks.project(project(["package.json": #"{"dependencies": {"next": "16"}}"#, "composer.json": #"{"require": {"laravel/framework": "^12"}}"#]))?.name, "Next.js")
    }
}
