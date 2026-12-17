import Engine
import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import XCTest
@testable import LocalDomains

/// A public link must show the site as it is now: Cloudflare keeps stylesheets and scripts for hours unless told not to.
final class PublicCachingTests: XCTestCase {
    private final class App: ChannelInboundHandler {
        typealias InboundIn = HTTPServerRequestPart
        typealias OutboundOut = HTTPServerResponsePart
        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            guard case .head(let h) = unwrapInboundIn(data) else { return }
            var head = HTTPResponseHead(version: .http1_1, status: .ok, headers: ["content-length": "0"])
            if h.uri == "/own.css" { head.headers.add(name: "cache-control", value: "max-age=60") }
            context.write(wrapOutboundOut(.head(head)), promise: nil)
            context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
        }
    }
    func testVisitorsThroughATunnelNeverGetYesterdaysFiles() async throws {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let app = try await ServerBootstrap(group: group).childChannelInitializer { c in c.pipeline.configureHTTPServerPipeline().flatMapThrowing { try c.pipeline.syncOperations.addHandler(App()) } }.bind(host: "127.0.0.1", port: 0).get()
        let dir = NSTemporaryDirectory() + UUID().uuidString
        let store = RouteStore(path: dir + "/routes.json")
        var r = DomainRoute(domain: "shop.test", target: "http://127.0.0.1:\(app.localAddress!.port!)"); r.tls = .none
        _ = try store.add(r)
        let log = AccessLog()
        let ctx = try ProxyContext(store: store, authority: Authority(folder: dir), log: log, group: group, settings: LocalDomainsSettings())
        let proxy = try Proxy.serve(ctx, host: "127.0.0.1", port: 0, secure: false, fixed: nil)
        func caching(_ path: String, tunnel: Bool) async throws -> [String?] {
            let s = URLSession(configuration: .ephemeral)
            var q = URLRequest(url: URL(string: "http://127.0.0.1:\(proxy.localAddress!.port!)\(path)")!)
            q.setValue("shop.test", forHTTPHeaderField: "Host")
            if tunnel { q.setValue("203.0.113.7", forHTTPHeaderField: "Cf-Connecting-Ip"); q.setValue("shop.example.com", forHTTPHeaderField: "X-Forwarded-Host") }
            let answer = try await s.data(for: q).1, h = try XCTUnwrap(answer as? HTTPURLResponse)
            XCTAssertEqual(h.statusCode, 200)
            return [h.value(forHTTPHeaderField: "Cache-Control"), h.value(forHTTPHeaderField: "CDN-Cache-Control")]
        }
        let shared = try await caching("/site.css", tunnel: true), own = try await caching("/own.css", tunnel: true), local = try await caching("/site.css", tunnel: false)
        XCTAssertEqual(shared, ["no-cache", "no-store"])
        XCTAssertEqual(own, ["max-age=60", nil], "what the app says stands")
        XCTAssertEqual(local, [nil, nil], "nothing changes on this Mac")
        // The list of requests names the public address the visitor used.
        XCTAssertEqual(log.recent(limit: 10, domain: nil).map(\.asked), ["shop.example.com", "shop.example.com", "shop.test"])
        try await proxy.close(); try await app.close(); try await group.shutdownGracefully()
    }
}
