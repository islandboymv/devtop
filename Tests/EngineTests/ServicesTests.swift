import XCTest
@testable import Engine

final class ServicesTests: XCTestCase {
    func testBrewServicesInfo() throws {
        let json = """
        [{"name":"redis","running":false,"loaded":false,"pid":null,"exit_code":null,"user":null,"status":"none","file":"/opt/homebrew/opt/redis/homebrew.mxcl.redis.plist","command":"/opt/homebrew/opt/redis/bin/redis-server /opt/homebrew/etc/redis.conf","log_path":"/opt/homebrew/var/log/redis.log","error_log_path":"/opt/homebrew/var/log/redis.log"},
         {"name":"postgresql@16","running":true,"loaded":true,"pid":812,"exit_code":0,"user":"dev","status":"started","command":"/opt/homebrew/opt/postgresql@16/bin/postgres -D /opt/homebrew/var/postgresql@16","log_path":"/opt/homebrew/var/log/postgresql@16.log"},
         {"name":"dnsmasq","running":true,"pid":90,"user":"root","status":"started"},
         {"name":"mongodb-community","running":false,"pid":null,"exit_code":48,"user":"dev","status":"error"}]
        """
        let s = try XCTUnwrap(Brew.parse(Data(json.utf8)))
        XCTAssertEqual(s.map(\.name), ["dnsmasq", "postgresql@16", "mongodb-community", "redis"], "running first, then by name")
        XCTAssertEqual(s[1].pid, 812); XCTAssertEqual(s[1].log, "/opt/homebrew/var/log/postgresql@16.log")
        XCTAssertTrue(s[0].asRoot); XCTAssertFalse(s[1].asRoot)
        XCTAssertTrue(s[2].failed); XCTAssertEqual(s[2].exitCode, 48)
        XCTAssertNil(Brew.parse(Data("Error: not json".utf8)))
    }

    func testOllamaLoadedModels() throws {
        let soon = ISO8601DateFormatter().string(from: Date().addingTimeInterval(300)).replacingOccurrences(of: "Z", with: ".837531+00:00")
        let json = """
        {"models":[{"name":"llama3.2:3b","model":"llama3.2:3b","size":2400000000,"size_vram":2400000000,"details":{"parameter_size":"3.2B","quantization_level":"Q4_K_M"},"expires_at":"2318-11-14T07:00:00.000000+00:00","context_length":4096},
                   {"name":"qwen2.5-coder:7b","size":5100000000,"size_vram":2550000000,"details":{"parameter_size":"7.6B"},"expires_at":"\(soon)"}]}
        """
        let m = try XCTUnwrap(Ollama.parse(Data(json.utf8)))
        XCTAssertEqual(m.map(\.name), ["qwen2.5-coder:7b", "llama3.2:3b"], "largest first")
        XCTAssertEqual(m[0].bytes, 5_100_000_000); XCTAssertEqual(m[0].gpuBytes, 2_550_000_000); XCTAssertEqual(m[0].parameters, "7.6B")
        XCTAssertEqual(try XCTUnwrap(m[0].unloads).timeIntervalSinceNow, 300, accuracy: 5, "fraction digits Go writes don't break the date")
        XCTAssertNil(m[1].unloads, "kept loaded for good"); XCTAssertEqual(m[1].context, 4096)
        XCTAssertEqual(Ollama.parse(Data(#"{"models":[]}"#.utf8)), [])
        XCTAssertNil(Ollama.parse(Data("404 page not found".utf8)))
    }

    func testOllamaServerButNotItsRunners() {
        func p(_ pid: Int32, _ cmd: String, port: UInt16) -> Proc {
            Proc(key: .init(pid: pid, start: 1), ppid: 1, uid: 501, name: "ollama", label: "ollama", command: cmd, path: "/Applications/Ollama.app/Contents/Resources/ollama",
                 listeners: [Listener(port: port, address: "127.0.0.1")])
        }
        let server = p(10, "/Applications/Ollama.app/Contents/Resources/ollama serve", port: 11434)
        let runner = p(11, "/Applications/Ollama.app/Contents/Resources/ollama runner --model x --port 52817", port: 52817)
        XCTAssertTrue(Ollama.isServer(server)); XCTAssertTrue(DevServer.matches(server))
        XCTAssertFalse(Ollama.isServer(runner)); XCTAssertFalse(DevServer.matches(runner), "a runner's random port isn't a server")
        let ollama = "/Applications/Ollama.app/Contents/Resources/ollama"
        XCTAssertEqual(RuntimeLabel.label(name: "ollama", args: [ollama, "serve"], path: ollama), "ollama serve")
        XCTAssertEqual(RuntimeLabel.label(name: "ollama", args: [ollama, "runner", "--model", "/x/blobs/sha256-1"], path: ollama), "ollama runner")
    }

    func testReverseDomainHelpersReadAsWords() {
        let web = "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent"
        XCTAssertEqual(RuntimeLabel.label(name: "com.apple.WebKit.WebContent", args: [web], path: web), "WebKit Web Content")
        XCTAssertEqual(RuntimeLabel.label(name: "com.docker.backend", args: []), "docker backend")
        XCTAssertEqual(RuntimeLabel.label(name: "fake-ollama.py", args: []), "fake-ollama.py", "a file name isn't a reverse domain")
        XCTAssertEqual(RuntimeLabel.label(name: "node", args: ["node", "server.js"]), "node server.js")
    }
}
