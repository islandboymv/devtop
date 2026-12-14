import Engine
import NIOCore
import NIOHTTP1
import NIOPosix
import XCTest
@testable import LocalDomains

/// The proxy really sends a path prefix to its own target: two made-up apps on spare ports behind one domain.
final class PathRoutingTests: XCTestCase {
    /// Answers every request with its own name and the path it was asked for.
    final class Echo: ChannelInboundHandler, @unchecked Sendable {
        typealias InboundIn = HTTPServerRequestPart
        typealias OutboundOut = HTTPServerResponsePart
        let name: String
        var uri = ""
        init(_ name: String) { self.name = name }
        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            switch unwrapInboundIn(data) {
            case .head(let h): uri = h.uri
            case .body: break
            case .end:
                let body = "\(name) \(uri)"
                var head = HTTPResponseHead(version: .http1_1, status: .ok)
                head.headers.add(name: "content-length", value: "\(body.utf8.count)")
                head.headers.add(name: "connection", value: "close")
                context.write(wrapOutboundOut(.head(head)), promise: nil)
                context.write(wrapOutboundOut(.body(.byteBuffer(context.channel.allocator.buffer(string: body)))), promise: nil)
                context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in context.close(promise: nil) }
            }
        }
    }

    func echo(_ name: String, _ group: EventLoopGroup) throws -> Channel {
        try ServerBootstrap(group: group)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { ch in
                ch.eventLoop.makeCompletedFuture {
                    try ch.pipeline.syncOperations.configureHTTPServerPipeline()
                    try ch.pipeline.syncOperations.addHandler(Echo(name))
                }
            }
            .bind(host: "127.0.0.1", port: 0).wait()
    }

    func get(_ port: Int, host: String, path: String) -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        p.arguments = ["-s", "--max-time", "5", "-H", "Host: \(host)", "http://127.0.0.1:\(port)\(path)"]
        p.standardOutput = out; p.standardError = Pipe()
        try? p.run()
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: d, as: UTF8.self)
    }

    func testRequestsUnderAPathGoToThatPathsTarget() throws {
        let dir = NSTemporaryDirectory() + "pathroutes-\(UUID().uuidString.prefix(8))"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 2)
        defer { try? group.syncShutdownGracefully() }
        let main = try echo("main", group), logout = try echo("logout", group)
        defer { try? main.close().wait(); try? logout.close().wait() }
        let store = RouteStore(path: dir + "/routes.json")
        try store.add(DomainRoute(domain: "auth.example.test", target: "http://127.0.0.1:\(main.localAddress!.port!)",
                                  paths: [PathRoute(prefix: "/efaas/logout", target: "http://127.0.0.1:\(logout.localAddress!.port!)")], tls: .none, preserveHost: true))
        let ctx = try ProxyContext(store: store, authority: Authority(folder: dir + "/certs"), log: AccessLog(), group: group, settings: LocalDomainsSettings())
        let proxy = try Proxy.serve(ctx, host: "127.0.0.1", port: 0, secure: false)
        defer { try? proxy.close().wait() }
        let port = proxy.localAddress!.port!
        XCTAssertEqual(get(port, host: "auth.example.test", path: "/"), "main /")
        XCTAssertEqual(get(port, host: "auth.example.test", path: "/efaas/logout"), "logout /efaas/logout")
        XCTAssertEqual(get(port, host: "auth.example.test", path: "/efaas/logout/callback?x=1"), "logout /efaas/logout/callback?x=1")
        XCTAssertEqual(get(port, host: "auth.example.test", path: "/efaas/logoutx"), "main /efaas/logoutx")
        XCTAssertEqual(get(port, host: "auth.example.test", path: "/sign-in"), "main /sign-in")
    }

    func testRedirectToAnotherLocalDomainIsNotedAndLocalhostFails() {
        let local: (String) -> Bool = { $0 == "auth.example.test" }
        let other = DomainTest.redirectCheck("https://auth.example.test/oidc/auth?client_id=abc&state=s", host: "id.example.test", local: local)
        XCTAssertEqual(other?.state, .ok)
        XCTAssertTrue(other?.message.contains("https://auth.example.test/oidc/auth?…") == true, other?.message ?? "")
        XCTAssertTrue(other?.message.contains("another of Devtop's local domains") == true)
        XCTAssertFalse(other?.message.contains("state=") == true, "the query isn't shown")
        let away = DomainTest.redirectCheck("http://localhost:3001/sign-in", host: "id.example.test", local: local)
        XCTAssertEqual(away?.state, .failed)
        XCTAssertEqual(DomainTest(domain: "id.example.test", target: nil, checks: [away!]).redirectPort, 3001)
        XCTAssertEqual(DomainTest.redirectCheck("https://accounts.example.com/x", host: "id.example.test", local: local)?.state, .ok)
        XCTAssertNil(DomainTest.redirectCheck("https://id.example.test/sign-in", host: "id.example.test", local: local))
        XCTAssertNil(DomainTest.redirectCheck("", host: "id.example.test", local: local))
        XCTAssertNil(DomainTest(domain: "id.example.test", target: nil, checks: [other!]).redirectPort)
    }
}
