import Engine
import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix

/// The control API: small JSON requests over a Unix socket that only this user can open (the socket is 0600 in a 0700 folder).
/// There is no TCP listener, so nothing else on the network or on this Mac can change routes.
final class API: @unchecked Sendable {
    struct Request { var method: HTTPMethod; var path: String; var query: [String: String]; var body: Data }
    struct Reply { var status: HTTPResponseStatus; var body: Data }
    let daemon: Daemon
    init(_ d: Daemon) { daemon = d }

    func serve(group: EventLoopGroup, socket path: String) throws -> Channel {
        let dir = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(dir, 0o700)
        let old = umask(0o077)
        defer { umask(old) }
        let ch = try ServerBootstrap(group: group)
            .childChannelInitializer { ch in
                ch.pipeline.configureHTTPServerPipeline(withErrorHandling: true).flatMap { ch.pipeline.addHandler(Handler(self)) }
            }
            .bind(unixDomainSocketPath: path, cleanupExistingSocketFile: true).wait()
        chmod(path, 0o600)
        return ch
    }

    static func json<T: Encodable>(_ v: T, _ s: HTTPResponseStatus = .ok) -> Reply { Reply(status: s, body: (try? JSONEncoder.devtop.encode(v)) ?? Data("{}".utf8)) }
    static func error(_ m: String, _ s: HTTPResponseStatus) -> Reply { json(["error": m], s) }

    /// Runs off the event loop: some calls (tests, renewals) take seconds.
    func route(_ r: Request) -> Reply {
        let parts = r.path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        let store = daemon.store
        do {
            switch (r.method, parts.first ?? "", parts.count) {
            case (.GET, "status", 1), (.GET, "health", 1): return Self.json(daemon.status())
            case (.GET, "routes", 1): return Self.json(store.all)
            case (.POST, "routes", 1):
                let route = try JSONDecoder.devtop.decode(DomainRoute.self, from: r.body)
                return Self.json(try store.add(route), .created)
            case (.GET, "routes", 2):
                guard let x = store.get(parts[1]) else { return Self.error("That domain no longer exists.", .notFound) }
                return Self.json(x)
            case (.PUT, "routes", 2):
                var route = try JSONDecoder.devtop.decode(DomainRoute.self, from: r.body)
                route.id = parts[1]
                return Self.json(try store.update(route))
            case (.DELETE, "routes", 2):
                try store.remove(parts[1]); return Self.json(["ok": true])
            case (.GET, "test", 2): return Self.json(daemon.test(parts[1]))
            case (.GET, "logs", 1):
                return Self.json(daemon.log.recent(limit: Int(r.query["limit"] ?? "") ?? 200, domain: r.query["domain"].map(DomainName.normalize)))
            case (.GET, "logs", 2):
                guard let x = daemon.log.exchange(parts[1]) else { return Self.error("That request is no longer kept.", .notFound) }
                return Self.json(x)
            case (.GET, "certificates", 1): return Self.json(daemon.authority.list(store.all))
            case (.POST, "certificates", 2) where parts[1] == "renew":
                daemon.authority.forgetAll(); _ = daemon.authority.list(store.all); return Self.json(["ok": true])
            case (.POST, "reload", 1): daemon.syncHelper(); return Self.json(["ok": true])
            case (.GET, "lan", 1): return Self.json(daemon.lanList())
            case (.POST, "lan", 2):
                let ips = (r.query["ips"] ?? "").split(separator: ",").map(String.init)
                return Self.json(try daemon.lanOpen(parts[1], ips: ips))
            case (.DELETE, "lan", 2): daemon.lanClose(parts[1]); return Self.json(["ok": true])
            case (.POST, "shutdown", 1):
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { self.daemon.stop() }
                return Self.json(["ok": true])
            default: return Self.error("Unknown request \(r.method) \(r.path).", .notFound)
            }
        } catch let e as RouteStore.Failure {
            switch e {
            case .missing: return Self.error(e.localizedDescription, .notFound)
            case .duplicate: return Self.error(e.localizedDescription, .conflict)
            default: return Self.error(e.localizedDescription, .badRequest)
            }
        } catch is DecodingError {
            return Self.error("The request wasn't valid JSON for a domain.", .badRequest)
        } catch {
            return Self.error(error.localizedDescription, .internalServerError)
        }
    }

    final class Handler: ChannelInboundHandler {
        typealias InboundIn = HTTPServerRequestPart
        typealias OutboundOut = HTTPServerResponsePart
        let api: API
        private var head: HTTPRequestHead?
        private var body = Data()
        init(_ a: API) { api = a }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            switch unwrapInboundIn(data) {
            case .head(let h): head = h; body = Data()
            case .body(var b):
                body.append(contentsOf: b.readBytes(length: b.readableBytes) ?? [])
                if body.count > 4 << 20 { context.close(promise: nil) }
            case .end:
                guard let h = head else { return }
                let comps = URLComponents(string: "http://x" + h.uri)
                var q: [String: String] = [:]
                for i in comps?.queryItems ?? [] { q[i.name] = i.value ?? "" }
                let req = Request(method: h.method, path: comps?.percentEncodedPath ?? h.uri, query: q, body: body)
                let ch = context.channel, keep = h.isKeepAlive
                DispatchQueue.global(qos: .userInitiated).async {
                    let reply = self.api.route(req)
                    ch.eventLoop.execute {
                        var rh = HTTPResponseHead(version: h.version, status: reply.status)
                        rh.headers.add(name: "content-type", value: "application/json")
                        rh.headers.add(name: "content-length", value: "\(reply.body.count)")
                        if !keep { rh.headers.add(name: "connection", value: "close") }
                        ch.write((HTTPServerResponsePart.head(rh)), promise: nil)
                        ch.write((HTTPServerResponsePart.body(.byteBuffer(ch.allocator.buffer(bytes: reply.body)))), promise: nil)
                        ch.writeAndFlush((HTTPServerResponsePart.end(nil))).whenComplete { _ in if !keep { ch.close(promise: nil) } }
                    }
                }
            }
        }
    }
}
