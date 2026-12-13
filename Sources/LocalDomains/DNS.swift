import Darwin
import Engine
import Foundation
import NIOCore
import NIOPosix

/// Answers DNS queries for devtopd.
final class DNSServer: @unchecked Sendable {
    let store: RouteStore
    var settings: LocalDomainsSettings
    /// The address to answer with right now: the alias once the helper has added it, else 127.0.0.1.
    var address: () -> String
    private let queue = DispatchQueue(label: "devtopd.dns.forward", attributes: .concurrent)

    init(store: RouteStore, settings: LocalDomainsSettings, address: @escaping () -> String) {
        self.store = store; self.settings = settings; self.address = address
    }

    /// The reply for a query; `done` may be called on another thread when the query is passed on.
    func handle(_ query: [UInt8], done: @escaping @Sendable ([UInt8]) -> Void) {
        guard let q = DNS.question(query) else { done(DNS.failure(query, rcode: 1)); return }
        if q.name == LocalDomainsConfig.statusDomain || store.match(q.name) != nil {
            done(DNS.answer(query, q, ipv4: DNS.ipv4(address()))); return
        }
        let upstreams = settings.upstreams.isEmpty ? DNS.systemUpstreams() : settings.upstreams
        queue.async {
            for u in upstreams {
                let parts = u.split(separator: "#")
                let host = String(parts[0]), port = parts.count > 1 ? UInt16(parts[1]) ?? 53 : 53
                if DomainName.isLoopback(host) && port == self.settings.dnsPort { continue }
                if let r = DNS.exchange(query, server: host, port: port) { done(r); return }
            }
            done(DNS.failure(query, rcode: 3)) // NXDOMAIN when nobody else knows it either
        }
    }

    func start(group: EventLoopGroup) throws -> [Channel] {
        let udp = try DatagramBootstrap(group: group)
            .channelOption(.socketOption(.so_reuseaddr), value: 1)
            .channelInitializer { ch in ch.pipeline.addHandler(UDPHandler(self)) }
            .bind(host: "127.0.0.1", port: Int(settings.dnsPort)).wait()
        let tcp = try ServerBootstrap(group: group)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { ch in ch.eventLoop.makeCompletedFuture { try ch.pipeline.syncOperations.addHandlers([ByteToMessageHandler(TCPFrame()), TCPHandler(self)]) } }
            .bind(host: "127.0.0.1", port: Int(settings.dnsPort)).wait()
        return [udp, tcp]
    }

    final class UDPHandler: ChannelInboundHandler {
        typealias InboundIn = AddressedEnvelope<ByteBuffer>
        typealias OutboundOut = AddressedEnvelope<ByteBuffer>
        let server: DNSServer
        init(_ s: DNSServer) { server = s }
        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            let env = unwrapInboundIn(data)
            let q = Array(env.data.readableBytesView), ch = context.channel, remote = env.remoteAddress
            server.handle(q) { reply in
                ch.eventLoop.execute {
                    ch.writeAndFlush((AddressedEnvelope(remoteAddress: remote, data: ch.allocator.buffer(bytes: reply))), promise: nil)
                }
            }
        }
    }
    struct TCPFrame: ByteToMessageDecoder {
        typealias InboundOut = ByteBuffer
        mutating func decode(context: ChannelHandlerContext, buffer: inout ByteBuffer) throws -> DecodingState {
            guard let len = buffer.getInteger(at: buffer.readerIndex, as: UInt16.self), buffer.readableBytes >= 2 + Int(len) else { return .needMoreData }
            buffer.moveReaderIndex(forwardBy: 2)
            context.fireChannelRead(wrapInboundOut(buffer.readSlice(length: Int(len))!))
            return .continue
        }
    }
    final class TCPHandler: ChannelInboundHandler {
        typealias InboundIn = ByteBuffer
        let server: DNSServer
        init(_ s: DNSServer) { server = s }
        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            let q = Array(unwrapInboundIn(data).readableBytesView), ch = context.channel
            server.handle(q) { reply in
                ch.eventLoop.execute {
                    var b = ch.allocator.buffer(capacity: reply.count + 2)
                    b.writeInteger(UInt16(reply.count)); b.writeBytes(reply)
                    ch.writeAndFlush((b), promise: nil)
                }
            }
        }
    }
}
