import Foundation
import Network

/// Lets a phone trust Devtop's certificate authority once: a configuration profile for iPhone and iPad, and the plain
/// certificate for Android, served over the local network for as long as the phone sheet is open.
public final class PhoneTrust: @unchecked Sendable {
    private var listener: NWListener?
    public private(set) var port: UInt16 = 0
    let pem: String

    public init?(caPath: String = LocalDomainsConfig.caCertificate) {
        guard let p = try? String(contentsOfFile: caPath, encoding: .utf8) else { return nil }
        pem = p
    }

    /// The certificate's DER bytes, from its PEM text.
    public static func der(_ pem: String) -> Data? {
        let body = pem.components(separatedBy: "\n").filter { !$0.hasPrefix("-----") }.joined()
        return Data(base64Encoded: body)
    }

    /// A profile that installs the certificate as a trusted root (the phone still asks the person to turn on full trust).
    public static func profile(der: Data, uuid: String = UUID().uuidString) -> Data {
        let payload: [String: Any] = [
            "PayloadType": "com.apple.security.root", "PayloadVersion": 1, "PayloadIdentifier": "app.devtop.local-ca.cert",
            "PayloadUUID": UUID().uuidString, "PayloadDisplayName": "Devtop Local CA", "PayloadContent": der,
        ]
        let root: [String: Any] = [
            "PayloadType": "Configuration", "PayloadVersion": 1, "PayloadIdentifier": "app.devtop.local-ca", "PayloadUUID": uuid,
            "PayloadDisplayName": "Devtop Local CA", "PayloadDescription": "Lets this device open projects from your Mac over HTTPS. Remove it in Settings when you no longer need it.",
            "PayloadOrganization": "Devtop", "PayloadContent": [payload],
        ]
        return (try? PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)) ?? Data()
    }

    public func start() throws -> UInt16 {
        guard let der = Self.der(pem) else { throw NSError(domain: "PhoneTrust", code: 1) }
        let profile = Self.profile(der: der)
        let page = """
        <!doctype html><meta name=viewport content="width=device-width,initial-scale=1"><title>Devtop</title>
        <body style="font:17px -apple-system,system-ui;padding:24px;max-width:520px;margin:auto">
        <h2>Trust your Mac's projects</h2>
        <p><b>iPhone or iPad:</b> <a href="/devtop.mobileconfig">download the profile</a>, open Settings › Profile Downloaded and install it, then turn it on in Settings › General › About › Certificate Trust Settings.</p>
        <p><b>Android:</b> <a href="/devtop-local-ca.crt">download the certificate</a> and install it in Settings › Security › Encryption &amp; credentials › Install a certificate › CA certificate.</p>
        <p style="color:#666">Only needed once per device. Remove it in the same place when you're done.</p>
        """
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let l = try NWListener(using: params, on: .any)
        let ready = DispatchSemaphore(value: 0)
        l.stateUpdateHandler = { s in if case .ready = s { ready.signal() } else if case .failed = s { ready.signal() } }
        l.newConnectionHandler = { c in
            c.start(queue: .global())
            c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { d, _, _, _ in
                let first = String(decoding: d ?? Data(), as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
                let path = first.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                let (type, body): (String, Data) =
                    path.hasPrefix("/devtop.mobileconfig") ? ("application/x-apple-aspen-config", profile)
                    : path.hasPrefix("/devtop-local-ca.crt") ? ("application/x-x509-ca-cert", der)
                    : ("text/html; charset=utf-8", Data(page.utf8))
                let head = "HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
                c.send(content: Data(head.utf8) + body, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
            }
        }
        l.start(queue: .global())
        _ = ready.wait(timeout: .now() + 5)
        guard let p = l.port?.rawValue, p != 0 else { l.cancel(); throw NSError(domain: "PhoneTrust", code: 2) }
        listener = l; port = p
        return p
    }
    public func stop() { listener?.cancel(); listener = nil }
}
