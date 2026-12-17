import Engine
import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL

/// What every proxied connection needs: the routes, certificates, settings and the activity log.
final class ProxyContext: @unchecked Sendable {
    let store: RouteStore
    let authority: Authority
    let log: AccessLog
    let group: EventLoopGroup
    var settings: LocalDomainsSettings
    /// Ports 80 and 443 on the alias are forwarded, so links leave the port out.
    var forwarded: () -> Bool = { false }
    let verifying: NIOSSLContext
    let trusting: NIOSSLContext

    init(store: RouteStore, authority: Authority, log: AccessLog, group: EventLoopGroup, settings: LocalDomainsSettings) throws {
        self.store = store; self.authority = authority; self.log = log; self.group = group; self.settings = settings
        verifying = try NIOSSLContext(configuration: .makeClientConfiguration())
        var insecure = TLSConfiguration.makeClientConfiguration()
        insecure.certificateVerification = .none
        trusting = try NIOSSLContext(configuration: insecure)
    }

    /// The HTTPS server's TLS setup: the certificate is chosen from the name the browser asks for (SNI).
    func serverTLS() throws -> NIOSSLContext {
        let status = try authority.local(LocalDomainsConfig.statusDomain)
        var c = TLSConfiguration.makeServerConfiguration(certificateChain: status.chain.map { .certificate($0) }, privateKey: .privateKey(status.key))
        c.minimumTLSVersion = .tlsv12
        c.applicationProtocols = ["http/1.1"]
        c.sslContextCallback = { [weak self] values, promise in
            guard let self, let name = values.serverHostname.map(DomainName.normalize) else { promise.succeed(.noChanges); return }
            if name == LocalDomainsConfig.statusDomain { promise.succeed(.noChanges); return }
            // A switched-off domain still gets its certificate, so the browser can show the "switched off" page.
            let any = self.store.match(name) ?? DomainName.match(name, in: self.store.all.map { var x = $0; x.enabled = true; return x })
            guard let r = any, r.secure else {
                promise.fail(Authority.Failure.custom("no HTTPS domain \(name)")); return
            }
            do {
                let c = try self.authority.certificate(for: r)
                var o = NIOSSLContextConfigurationOverride()
                o.certificateChain = c.chain.map { .certificate($0) }
                o.privateKey = .privateKey(c.key)
                promise.succeed(o)
            } catch { promise.fail(error) }
        }
        return try NIOSSLContext(configuration: c)
    }
}

/// The newest requests through the proxy, in memory only.
final class AccessLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [AccessEntry] = []
    /// Full exchanges for the newest requests only, so memory stays small.
    private var exchanges: [String: Exchange] = [:], order: [String] = []
    let capacity: Int, detailed: Int
    init(capacity: Int = 3000, detailed: Int = 100) { self.capacity = capacity; self.detailed = detailed }
    func add(_ e: AccessEntry, exchange: Exchange? = nil) {
        lock.lock(); defer { lock.unlock() }
        entries.append(e); if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
        if let x = exchange, let id = e.id {
            exchanges[id] = x; order.append(id)
            while order.count > detailed { exchanges[order.removeFirst()] = nil }
        }
    }
    func exchange(_ id: String) -> Exchange? { lock.lock(); defer { lock.unlock() }; return exchanges[id] }
    /// Newest last.
    func recent(limit: Int, domain: String?) -> [AccessEntry] {
        lock.lock(); defer { lock.unlock() }
        let f = domain.map { d in entries.filter { $0.domain == d } } ?? entries
        return Array(f.suffix(max(1, min(limit, capacity))))
    }
}

enum Proxy {
    /// Headers that describe one connection and must not be passed along.
    static let hopByHop: Set<String> = ["connection", "keep-alive", "proxy-connection", "te", "trailer", "upgrade", "proxy-authenticate", "proxy-authorization"]

    /// `fixed` serves one route whatever name the request uses (a phone opening the Mac's address), with `certificate`.
    static func serve(_ ctx: ProxyContext, host: String, port: Int, secure: Bool, fixed: String? = nil, certificate: NIOSSLContext? = nil) throws -> Channel {
        let tls = secure ? try certificate ?? ctx.serverTLS() : nil
        return try ServerBootstrap(group: ctx.group)
            .serverChannelOption(.backlog, value: 256)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(.socketOption(.tcp_nodelay), value: 1)
            .childChannelOption(.allowRemoteHalfClosure, value: false)
            .childChannelInitializer { ch in
                ch.eventLoop.makeCompletedFuture {
                    let ops = ch.pipeline.syncOperations
                    if let tls { try ops.addHandler(NIOSSLServerHandler(context: tls)) }
                    try ops.addHandler(HTTPResponseEncoder())
                    try ops.addHandler(ByteToMessageHandler(HTTPRequestDecoder(leftOverBytesStrategy: .forwardBytes)))
                    try ops.addHandler(HTTPServerPipelineHandler())
                    try ops.addHandler(HTTPServerProtocolErrorHandler())
                    try ops.addHandler(ProxyHandler(ctx, secure: secure, fixed: fixed))
                }
            }
            .bind(host: host, port: port).wait()
    }

    /// `target` path joined with the request's path, and both queries kept.
    static func upstreamURI(target: URLComponents, request uri: String) -> String {
        let (path, query): (String, String?) = {
            guard let q = uri.firstIndex(of: "?") else { return (uri, nil) }
            return (String(uri[..<q]), String(uri[uri.index(after: q)...]))
        }()
        var base = target.percentEncodedPath
        if base.isEmpty { base = "/" }
        let joined: String
        switch (base.hasSuffix("/"), path.hasPrefix("/")) {
        case (true, true): joined = base + path.dropFirst()
        case (false, false): joined = base + "/" + path
        default: joined = base + path
        }
        let qs = [target.percentEncodedQuery, query].compactMap { $0 }.filter { !$0.isEmpty }
        return (joined.isEmpty ? "/" : joined) + (qs.isEmpty ? "" : "?" + qs.joined(separator: "&"))
    }
}

/// One browser connection: each request is matched to a route and sent to its target on a new upstream connection.
/// WebSocket upgrades become a plain byte pipe between the two.
final class ProxyHandler: ChannelInboundHandler, RemovableChannelHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    let ctx: ProxyContext
    let secure: Bool
    private var upstream: Channel?
    private var pending: [HTTPClientRequestPart] = []
    private var requestEnded = false
    private var responseStarted = false
    private var keepAlive = true
    private var upgrading = false
    private var context: ChannelHandlerContext?
    // For the activity log.
    private var started = Date(), host = "", method = "", path = "", route: DomainRoute?, status = 0, error: String?
    private var viaTunnel = false
    // For the request inspector: headers, and the start of each body when it is text.
    static let bodyLimit = 32 * 1024
    private var reqHeaders: [[String]] = [], resHeaders: [[String]] = []
    private var reqBody = ByteBuffer(), resBody = ByteBuffer(), reqBytes = 0, resBytes = 0
    private var reqType: String?, resType: String?
    private func keep(_ b: ByteBuffer, in buf: inout ByteBuffer, count: inout Int, type: String?) {
        count += b.readableBytes
        guard Exchange.textual(type), buf.readableBytes < Self.bodyLimit else { return }
        var slice = b; if let part = slice.readSlice(length: min(slice.readableBytes, Self.bodyLimit - buf.readableBytes)) { var p = part; buf.writeBuffer(&p) }
    }

    /// A route served whatever the Host header says.
    let fixed: String?
    init(_ ctx: ProxyContext, secure: Bool, fixed: String? = nil) { self.ctx = ctx; self.secure = secure; self.fixed = fixed }

    func handlerAdded(context: ChannelHandlerContext) { self.context = context }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head(let h): begin(context, h)
        case .body(let b): keep(b, in: &reqBody, count: &reqBytes, type: reqType); forward(.body(.byteBuffer(b)))
        case .end(let t): requestEnded = true; forward(.end(t))
        }
    }

    private func begin(_ context: ChannelHandlerContext, _ h: HTTPRequestHead) {
        var h = h
        // On the network listener for a phone: the request names the Mac's address; the app expects its own domain.
        if let fixed, let r = ctx.store.all.first(where: { $0.id == fixed }) {
            h.headers.replaceOrAdd(name: "host", value: r.sampleHost)
            h.headers.replaceOrAdd(name: "x-forwarded-proto", value: "https")
        }
        started = Date(); method = h.method.rawValue; path = h.uri; status = 0; error = nil; route = nil
        reqHeaders = h.headers.map { [$0.name, $0.value] }; resHeaders = []; reqType = h.headers["content-type"].first; resType = nil
        reqBody.clear(); resBody.clear(); reqBytes = 0; resBytes = 0
        requestEnded = false; responseStarted = false; pending = []; upgrading = false
        keepAlive = h.isKeepAlive
        // Cloudflare and ngrok say so in headers; the visitor already used HTTPS on the public address.
        viaTunnel = h.headers.contains(name: "cf-connecting-ip") || h.headers.contains(name: "x-forwarded-proto")
        let rawHost = h.headers["host"].first ?? ""
        host = DomainName.normalize(rawHost)
        if host == LocalDomainsConfig.statusDomain {
            return page(context, .ok, Pages.status(host: host, secure: secure, routes: ctx.store.all.count))
        }
        guard let r = ctx.store.match(host) else {
            // A domain that is switched off: say so, rather than that it doesn't exist.
            let all = ctx.store.all.map { var x = $0; x.enabled = true; return x }
            if let off = DomainName.match(host, in: all) {
                error = "switched off"
                return page(context, .serviceUnavailable, Pages.off(route: off))
            }
            error = "no matching domain"
            return page(context, .notFound, Pages.unknown(host: host))
        }
        route = r
        if !secure, r.secure, !viaTunnel, h.method == .GET || h.method == .HEAD {
            // A secure domain opened over HTTP: send the browser to the HTTPS address.
            let explicitPort = rawHost.contains(":") && !rawHost.hasSuffix("]")
            let port = explicitPort ? ":\(ctx.settings.httpsPort)" : ""
            var head = HTTPResponseHead(version: h.version, status: .temporaryRedirect)
            head.headers.add(name: "location", value: "https://\(host)\(port)\(h.uri)")
            head.headers.add(name: "content-length", value: "0")
            status = 307
            context.write(wrapOutboundOut(.head(head)), promise: nil)
            context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in self.finish(context) }
            return
        }
        let targetString = r.target(forPath: String(h.uri.prefix { $0 != "?" }))
        guard let target = URLComponents(string: targetString), let thost = target.host, let scheme = target.scheme?.lowercased() else {
            error = "invalid target"
            return page(context, .badGateway, Pages.unreachable(route: r, target: targetString, reason: "The target address isn't valid."))
        }
        let tls = scheme == "https"
        let tport = target.port ?? (tls ? 443 : 80)

        var up = HTTPRequestHead(version: .http1_1, method: h.method, uri: Proxy.upstreamURI(target: target, request: h.uri))
        let isUpgrade = h.headers["connection"].contains { $0.lowercased().contains("upgrade") } && h.headers.contains(name: "upgrade")
        for (n, v) in h.headers where !Proxy.hopByHop.contains(n.lowercased()) { up.headers.add(name: n, value: v) }
        if let c = h.headers["connection"].first {
            // Headers named in Connection are hop-by-hop too.
            for name in c.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) where name != "upgrade" { up.headers.remove(name: name) }
        }
        if isUpgrade {
            upgrading = true
            up.headers.replaceOrAdd(name: "connection", value: "Upgrade")
            up.headers.replaceOrAdd(name: "upgrade", value: h.headers["upgrade"].first ?? "websocket")
        } else {
            up.headers.replaceOrAdd(name: "connection", value: "close")
        }
        if !(r.preserveHost || DomainName.isLoopback(thost)) {
            up.headers.replaceOrAdd(name: "host", value: target.port.map { "\(thost):\($0)" } ?? thost)
        }
        let client = context.channel.remoteAddress?.ipAddress ?? "127.0.0.1"
        let xff = h.headers["x-forwarded-for"].first.map { $0 + ", " + client } ?? client
        up.headers.replaceOrAdd(name: "x-forwarded-for", value: xff)
        up.headers.replaceOrAdd(name: "x-forwarded-host", value: rawHost)
        up.headers.replaceOrAdd(name: "x-forwarded-proto", value: secure ? "https" : "http")
        up.headers.replaceOrAdd(name: "x-real-ip", value: client)
        // Next.js (15+) serves its dev resources (/_next/: hot reload, assets) only to localhost unless the project lists the
        // domain in allowedDevOrigins. Requests from the app's own page are the same origin, so they are presented as
        // localhost; any other site keeps its real origin and Next still refuses it.
        if DomainName.isLoopback(thost), h.uri.hasPrefix("/_next/"), let o = h.headers["origin"].first,
           let oh = URLComponents(string: o)?.host, DomainName.normalize(oh) == host {
            up.headers.replaceOrAdd(name: "origin", value: "http://localhost:\(tport)")
        }
        pending = [.head(up)]

        let tlsContext = tls ? (r.insecureUpstream ? ctx.trusting : ctx.verifying) : nil
        let sni = thost.first?.isNumber == true || thost.contains(":") ? nil : thost
        ClientBootstrap(group: context.eventLoop)
            .connectTimeout(.seconds(5))
            .channelOption(.socketOption(.tcp_nodelay), value: 1)
            .channelInitializer { ch in
                ch.eventLoop.makeCompletedFuture {
                    let ops = ch.pipeline.syncOperations
                    if let tlsContext { try ops.addHandler(NIOSSLClientHandler(context: tlsContext, serverHostname: sni)) }
                    if isUpgrade {
                        // WebSockets never go through an HTTP parser on this side: apps (Next.js, Vite) send their first frames
                        // in the same packet as the 101, which a parser would try to read as HTTP.
                        try ops.addHandler(RawUpgradeHandler(self))
                    } else {
                        try ops.addHTTPClientHandlers(leftOverBytesStrategy: .forwardBytes)
                        try ops.addHandler(UpstreamHandler(self))
                    }
                }
            }
            .connect(host: thost, port: tport)
            .whenComplete { result in
                switch result {
                case .success(let ch):
                    self.upstream = ch
                    if isUpgrade {
                        ch.writeAndFlush(ch.allocator.buffer(string: Self.serialize(up)), promise: nil)
                    } else {
                        for p in self.pending { ch.write((p), promise: nil) }
                        ch.flush()
                    }
                    self.pending = []
                case .failure(let e):
                    let reason = DomainName.isLoopback(thost) ? "Nothing is listening on port \(tport)." : "Devtop couldn't connect to \(thost):\(tport)."
                    self.error = reason
                    _ = e
                    self.page(context, .badGateway, Pages.unreachable(route: r, target: targetString, reason: reason))
                }
            }
    }

    private func forward(_ part: HTTPClientRequestPart) {
        if upgrading { return } // an upgrade request has no body; its head was written as bytes
        if let upstream { upstream.writeAndFlush((part), promise: nil) } else if route != nil, !pending.isEmpty { pending.append(part) }
    }

    /// A request head as HTTP/1.1 bytes.
    static func serialize(_ h: HTTPRequestHead) -> String {
        var t = "\(h.method.rawValue) \(h.uri) HTTP/1.1\r\n"
        for (n, v) in h.headers { t += "\(n): \(v)\r\n" }
        return t + "\r\n"
    }

    /// The upstream answered an upgrade: from here on both sides are a byte pipe. `first` is everything read so far
    /// (the response head and any frames after it), passed to the browser as it is.
    func upgraded(status code: Int, first: ByteBuffer) {
        guard let context, let upstream else { return }
        status = code
        responseStarted = true
        let (a, b) = GlueHandler.pair()
        let up = upstream.pipeline.syncOperations, inbound = context.pipeline.syncOperations
        do {
            if let tls = try? up.handler(type: NIOSSLClientHandler.self) { try up.addHandler(b, position: .after(tls)) } else { try up.addHandler(b, position: .first) }
            if let tls = try? inbound.handler(type: NIOSSLServerHandler.self) { try inbound.addHandler(a, position: .after(tls)) } else { try inbound.addHandler(a, position: .first) }
        } catch { context.close(promise: nil); upstream.close(promise: nil); return }
        if let h = try? up.handler(type: RawUpgradeHandler.self) { up.removeHandler(h, promise: nil) }
        for remove in [{ try? inbound.handler(type: HTTPServerPipelineHandler.self) as RemovableChannelHandler? },
                       { try? inbound.handler(type: HTTPServerProtocolErrorHandler.self) },
                       { try? inbound.handler(type: HTTPResponseEncoder.self) }] {
            if let h = remove() { inbound.removeHandler(h, promise: nil) }
        }
        self.upstream = nil
        log()
        inbound.removeHandler(self, promise: nil)
        if let h = try? inbound.handler(type: ByteToMessageHandler<HTTPRequestDecoder>.self) { inbound.removeHandler(h, promise: nil) }
        context.channel.writeAndFlush(first, promise: nil)
        context.channel.read()
        upstream.read()
    }

    // MARK: From upstream

    func upstreamHead(_ h: HTTPResponseHead) {
        guard let context else { return }
        status = Int(h.status.code)
        if upgrading, h.status == .switchingProtocols, let upstream {
            var head = HTTPResponseHead(version: .http1_1, status: .switchingProtocols)
            for (n, v) in h.headers { head.headers.add(name: n, value: v) }
            responseStarted = true
            // The decoder follows a 101 with an end; the two sides are joined when it arrives (upstreamEnd).
            context.writeAndFlush(wrapOutboundOut(.head(head)), promise: nil)
            _ = upstream
            return
        }
        resHeaders = h.headers.map { [$0.name, $0.value] }; resType = h.headers["content-type"].first
        var head = HTTPResponseHead(version: .http1_1, status: h.status)
        for (n, v) in h.headers where !Proxy.hopByHop.contains(n.lowercased()) && n.lowercased() != "transfer-encoding" { head.headers.add(name: n, value: v) }
        if method == "HEAD" && !head.headers.contains(name: "content-length") { head.headers.add(name: "content-length", value: "0") }
        // Cloudflare keeps stylesheets and scripts for hours unless told otherwise, so a visitor to a public link would
        // get a new page with old files. What the app itself says about caching stands.
        if viaTunnel, !head.headers.contains(name: "cache-control") {
            head.headers.add(name: "cache-control", value: "no-cache")
            if !head.headers.contains(name: "cdn-cache-control") { head.headers.add(name: "cdn-cache-control", value: "no-store") }
        }
        if !keepAlive { head.headers.replaceOrAdd(name: "connection", value: "close") }
        responseStarted = true
        context.write(wrapOutboundOut(.head(head)), promise: nil)
    }
    func upstreamBody(_ b: ByteBuffer) {
        guard let context else { return }
        keep(b, in: &resBody, count: &resBytes, type: resType)
        context.writeAndFlush(wrapOutboundOut(.body(.byteBuffer(b))), promise: nil)
        if !context.channel.isWritable { upstream?.setOption(.autoRead, value: false).whenComplete { _ in } }
    }
    func upstreamEnd() {
        guard let context else { return }
        if upgrading && status == 101, let upstream { glue(context, upstream); return }
        let up = upstream
        upstream = nil
        context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in self.finish(context) }
        up?.close(promise: nil)
    }
    func upstreamClosed(_ error: Error?) {
        guard let context, upstream != nil else { return }
        upstream = nil
        if let error { self.error = error is NIOSSLError ? "The app's TLS handshake failed." : "\(error)".contains("HTTPParserError") ? "The app didn't answer with HTTP." : "The app closed the connection." }
        if !responseStarted, let r = route {
            page(context, .badGateway, Pages.unreachable(route: r, target: r.target, reason: "The app closed the connection before answering."))
        } else {
            log(); context.close(promise: nil)
        }
    }

    func channelWritabilityChanged(context: ChannelHandlerContext) {
        if context.channel.isWritable { upstream?.setOption(.autoRead, value: true).whenComplete { _ in } }
        context.fireChannelWritabilityChanged()
    }
    func channelInactive(context: ChannelHandlerContext) {
        upstream?.close(promise: nil); upstream = nil
        context.fireChannelInactive()
    }
    func errorCaught(context: ChannelHandlerContext, error: Error) {
        upstream?.close(promise: nil); upstream = nil
        context.close(promise: nil)
    }

    // MARK: Helpers

    private func page(_ context: ChannelHandlerContext, _ s: HTTPResponseStatus, _ html: String) {
        status = Int(s.code)
        var head = HTTPResponseHead(version: .http1_1, status: s)
        let body = context.channel.allocator.buffer(string: html)
        head.headers.add(name: "content-type", value: "text/html; charset=utf-8")
        head.headers.add(name: "content-length", value: "\(method == "HEAD" ? 0 : body.readableBytes)")
        head.headers.add(name: "cache-control", value: "no-store")
        if !keepAlive { head.headers.add(name: "connection", value: "close") }
        responseStarted = true
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        if method != "HEAD" { context.write(wrapOutboundOut(.body(.byteBuffer(body))), promise: nil) }
        context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in self.finish(context) }
    }

    private func finish(_ context: ChannelHandlerContext) {
        log()
        if !keepAlive { context.close(promise: nil) }
    }
    private func log() {
        guard !method.isEmpty else { return }
        let id = UUID().uuidString
        var entry = AccessEntry(time: started, domain: host, route: route?.id, method: method, path: path, status: status,
                                millis: Int(Date().timeIntervalSince(started) * 1000), error: error, secure: secure, id: id)
        if viaTunnel {
            entry.tunnel = true
            let said = reqHeaders.first { $0[0].lowercased() == "x-forwarded-host" }.map { DomainName.normalize($0[1]) }
            if let said, said != host, DomainName.valid(said) { entry.publicHost = said }
        }
        func body(_ b: ByteBuffer, _ n: Int, _ type: String?) -> Exchange.Body? {
            n == 0 ? nil : Exchange.Body(text: Exchange.textual(type) ? b.getString(at: b.readerIndex, length: b.readableBytes) : nil, bytes: n, contentType: type)
        }
        let x = Exchange(entry: entry, upstream: route?.target, requestHeaders: reqHeaders, responseHeaders: resHeaders,
                         requestBody: body(reqBody, reqBytes, reqType), responseBody: body(resBody, resBytes, resType))
        ctx.log.add(entry, exchange: x)
        method = ""
    }

    /// After a 101: drop the HTTP handlers on both sides and pass bytes straight through.
    private func glue(_ context: ChannelHandlerContext, _ upstream: Channel) {
        // Both channels share this event loop (the upstream was connected on it), so the pipelines can change right here.
        let (a, b) = GlueHandler.pair()
        let up = upstream.pipeline.syncOperations, inbound = context.pipeline.syncOperations
        // The pipes go right after TLS (or first), ahead of the HTTP handlers, whose removal NIO may finish only later.
        do {
            if let tls = try? up.handler(type: NIOSSLClientHandler.self) { try up.addHandler(b, position: .after(tls)) } else { try up.addHandler(b, position: .first) }
            if let tls = try? inbound.handler(type: NIOSSLServerHandler.self) { try inbound.addHandler(a, position: .after(tls)) } else { try inbound.addHandler(a, position: .first) }
        } catch { context.close(promise: nil); upstream.close(promise: nil); return }
        if let h = try? up.handler(type: UpstreamHandler.self) { up.removeHandler(h, promise: nil) }
        if let h = try? up.handler(type: HTTPRequestEncoder.self) { up.removeHandler(h, promise: nil) }
        if let h = try? up.handler(type: ByteToMessageHandler<HTTPResponseDecoder>.self) { up.removeHandler(h, promise: nil) }
        if let h = try? inbound.handler(type: HTTPServerPipelineHandler.self) { inbound.removeHandler(h, promise: nil) }
        if let h = try? inbound.handler(type: HTTPServerProtocolErrorHandler.self) { inbound.removeHandler(h, promise: nil) }
        if let h = try? inbound.handler(type: HTTPResponseEncoder.self) { inbound.removeHandler(h, promise: nil) }
        self.upstream = nil
        log()
        inbound.removeHandler(self, promise: nil)
        if let h = try? inbound.handler(type: ByteToMessageHandler<HTTPRequestDecoder>.self) { inbound.removeHandler(h, promise: nil) }
        context.channel.read()
        upstream.read()
    }
}

/// The upstream side of an upgrade: collects bytes until the response head is complete, then hands over.
final class RawUpgradeHandler: ChannelInboundHandler, RemovableChannelHandler {
    typealias InboundIn = ByteBuffer
    let proxy: ProxyHandler
    private var buffer: ByteBuffer?
    private var done = false
    init(_ proxy: ProxyHandler) { self.proxy = proxy }
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var b = unwrapInboundIn(data)
        if buffer == nil { buffer = b } else { buffer!.writeBuffer(&b) }
        guard !done, let all = buffer, let text = all.getString(at: all.readerIndex, length: min(all.readableBytes, 16384)),
              let end = text.range(of: "\r\n\r\n") else {
            if (buffer?.readableBytes ?? 0) > 65536 { context.close(promise: nil) }
            return
        }
        _ = end
        done = true
        let code = text.split(separator: " ", maxSplits: 2).dropFirst().first.flatMap { Int($0) } ?? 502
        proxy.upgraded(status: code, first: all)
    }
    func channelInactive(context: ChannelHandlerContext) { if !done { proxy.upstreamClosed(nil) }; context.fireChannelInactive() }
    func errorCaught(context: ChannelHandlerContext, error: Error) { context.close(promise: nil) }
}

/// The upstream side of one request: hands everything back to the ProxyHandler on the same event loop.
final class UpstreamHandler: ChannelInboundHandler, RemovableChannelHandler {
    typealias InboundIn = HTTPClientResponsePart
    let proxy: ProxyHandler
    private var failure: Error?
    init(_ proxy: ProxyHandler) { self.proxy = proxy }
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head(let h): proxy.upstreamHead(h)
        case .body(let b): proxy.upstreamBody(b)
        case .end: proxy.upstreamEnd()
        }
    }
    func channelInactive(context: ChannelHandlerContext) { proxy.upstreamClosed(failure); context.fireChannelInactive() }
    func errorCaught(context: ChannelHandlerContext, error: Error) { failure = error; context.close(promise: nil) }
}

/// Two handlers that forward everything one channel reads to the other (from SwiftNIO's connect-proxy example).
final class GlueHandler: ChannelDuplexHandler, RemovableChannelHandler {
    typealias InboundIn = NIOAny
    typealias OutboundIn = NIOAny
    typealias OutboundOut = NIOAny
    private var partner: GlueHandler?
    private var context: ChannelHandlerContext?
    private var pendingRead = false

    static func pair() -> (GlueHandler, GlueHandler) {
        let a = GlueHandler(), b = GlueHandler()
        a.partner = b; b.partner = a
        return (a, b)
    }
    private func partnerWrite(_ data: NIOAny) {
        guard let c = context else { return }
        c.eventLoop.execute { c.write(data, promise: nil) }
    }
    private func partnerFlush() { guard let c = context else { return }; c.eventLoop.execute { c.flush() } }
    private func partnerClose() { guard let c = context else { return }; c.eventLoop.execute { c.close(promise: nil) } }
    private var partnerWritable: Bool { context?.channel.isWritable ?? false }
    private func partnerBecameWritable() { if pendingRead { pendingRead = false; context?.eventLoop.execute { self.context?.read() } } }

    func handlerAdded(context: ChannelHandlerContext) { self.context = context; partner?.partnerBecameWritable() }
    func handlerRemoved(context: ChannelHandlerContext) { self.context = nil; partner = nil }
    func channelRead(context: ChannelHandlerContext, data: NIOAny) { partner?.partnerWrite(data) }
    func channelReadComplete(context: ChannelHandlerContext) { partner?.partnerFlush() }
    func channelInactive(context: ChannelHandlerContext) { partner?.partnerClose() }
    func errorCaught(context: ChannelHandlerContext, error: Error) { context.close(promise: nil) }
    func channelWritabilityChanged(context: ChannelHandlerContext) { if context.channel.isWritable { partner?.partnerBecameWritable() } }
    func read(context: ChannelHandlerContext) {
        if let p = partner, p.partnerWritable { context.read() } else { pendingRead = true }
    }
}
