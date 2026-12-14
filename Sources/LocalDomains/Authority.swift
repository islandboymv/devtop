import Crypto
import Engine
import Foundation
import NIOSSL
import SwiftASN1
import X509

/// Devtop's own certificate authority, made on first use and kept in the domains folder (the key is readable only by this user).
/// It signs a certificate for each local-HTTPS domain; certificates are renewed when they have less than 30 days left.
public final class Authority: @unchecked Sendable {
    public enum Failure: Error, LocalizedError {
        case custom(String)
        public var errorDescription: String? { if case .custom(let m) = self { m } else { nil } }
    }
    struct Issued { let chain: [NIOSSLCertificate]; let key: NIOSSLPrivateKey; let notAfter: Date; let issuer: String; let path: String? }

    let folder: String
    private let lock = NSLock()
    private var ca: (cert: Certificate, key: P256.Signing.PrivateKey)?
    private var cache: [String: (fingerprint: String, issued: Issued)] = [:]

    public init(folder: String = LocalDomainsConfig.certificates) { self.folder = folder }
    var caPath: String { folder + "/devtop-local-ca.pem" }
    var caKeyPath: String { folder + "/devtop-local-ca-key.pem" }

    // MARK: The authority

    /// Loads the authority, or makes one: ECDSA P-256, valid for 10 years, allowed to sign server certificates only.
    @discardableResult
    func authority() throws -> (cert: Certificate, key: P256.Signing.PrivateKey) {
        lock.lock(); defer { lock.unlock() }
        if let ca { return ca }
        let fm = FileManager.default
        if let c = try? String(contentsOfFile: caPath, encoding: .utf8), let k = try? String(contentsOfFile: caKeyPath, encoding: .utf8),
           let cert = try? Certificate(pemEncoded: c), let key = try? P256.Signing.PrivateKey(pemRepresentation: k), cert.notValidAfter > Date() {
            ca = (cert, key); return (cert, key)
        }
        try fm.createDirectory(atPath: folder + "/issued", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(folder, 0o700)
        let key = P256.Signing.PrivateKey()
        let host = (Host.current().localizedName ?? ProcessInfo.processInfo.hostName).replacingOccurrences(of: ".local", with: "")
        let name = try DistinguishedName {
            CommonName(LocalDomainsConfig.caName)
            OrganizationName("Devtop")
            OrganizationalUnitName("\(NSUserName())@\(host)")
        }
        let now = Date()
        let pub = Certificate.PublicKey(key.publicKey)
        let ext = try Certificate.Extensions {
            Critical(BasicConstraints.isCertificateAuthority(maxPathLength: 0))
            Critical(KeyUsage(keyCertSign: true, cRLSign: true))
            SubjectKeyIdentifier(hash: pub)
        }
        let cert = try Certificate(version: .v3, serialNumber: .init(), publicKey: pub, notValidBefore: now - 3600,
                                   notValidAfter: now + 10 * 365 * 86400, issuer: name, subject: name,
                                   signatureAlgorithm: .ecdsaWithSHA256, extensions: ext, issuerPrivateKey: .init(key))
        try write(try cert.serializeAsPEM().pemString, to: caPath, mode: 0o644)
        try write(key.pemRepresentation, to: caKeyPath, mode: 0o600)
        // Certificates from an earlier authority are no use now.
        try? fm.removeItem(atPath: folder + "/issued")
        try? fm.createDirectory(atPath: folder + "/issued", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        cache = [:]
        ca = (cert, key)
        // Parts that trust Devtop for PHP or Python read a bundle with the authority in it: bring it up to date.
        if caPath == LocalDomainsConfig.caCertificate { DevtopTrust.refreshIfUsed() }
        return (cert, key)
    }

    public func info() -> CAInfo? {
        guard let c = try? authority().cert, let der = try? c.serializeAsPEM().derBytes else { return nil }
        let sha = SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined()
        return CAInfo(path: caPath, name: LocalDomainsConfig.caName, notAfter: c.notValidAfter, sha256: sha)
    }

    /// A certificate for `domain` signed by the authority. A wildcard certificate also covers the name without the `*.`.
    func issue(_ domain: String, ips: [String] = []) throws -> (pem: String, key: String, notAfter: Date) {
        let (caCert, caKey) = try authority()
        let key = P256.Signing.PrivateKey()
        let pub = Certificate.PublicKey(key.publicKey)
        var names: [GeneralName] = [.dnsName(domain)]
        if domain.hasPrefix("*.") { names.append(.dnsName(String(domain.dropFirst(2)))) }
        // The Mac's addresses on the local network, for opening a project from a phone over HTTPS.
        for ip in ips {
            var a = in_addr()
            if inet_pton(AF_INET, ip, &a) == 1 { names.append(.ipAddress(ASN1OctetString(contentBytes: ArraySlice(withUnsafeBytes(of: a.s_addr) { Array($0) })))) }
        }
        let now = Date(), notAfter = now + 365 * 86400
        let ext = try Certificate.Extensions {
            Critical(BasicConstraints.notCertificateAuthority)
            Critical(KeyUsage(digitalSignature: true))
            try ExtendedKeyUsage([.serverAuth])
            SubjectAlternativeNames(names)
            SubjectKeyIdentifier(hash: pub)
            AuthorityKeyIdentifier(keyIdentifier: try caCert.extensions.subjectKeyIdentifier?.keyIdentifier)
        }
        let cert = try Certificate(version: .v3, serialNumber: .init(), publicKey: pub, notValidBefore: now - 3600, notValidAfter: notAfter,
                                   issuer: caCert.subject, subject: try DistinguishedName { CommonName(domain); OrganizationName("Devtop") },
                                   signatureAlgorithm: .ecdsaWithSHA256, extensions: ext, issuerPrivateKey: .init(caKey))
        return (try cert.serializeAsPEM().pemString, key.pemRepresentation, cert.notValidAfter)
    }

    // MARK: Certificates for routes

    static func safe(_ domain: String) -> String {
        domain.replacingOccurrences(of: "*", with: "wildcard").map { "./\\: ".contains($0) ? "_" : $0 }.map(String.init).joined()
    }

    /// The certificate to serve for a route, from memory, from disk, or newly issued.
    func certificate(for r: DomainRoute) throws -> Issued {
        let fp = "\(r.domain)|\(r.tls.rawValue)|\(r.certPath ?? "")|\(r.keyPath ?? "")"
        lock.lock()
        if let c = cache[r.id], c.fingerprint == fp, c.issued.notAfter > Date() + 30 * 86400 || (r.tls == .custom && c.issued.notAfter > Date()) {
            lock.unlock(); return c.issued
        }
        lock.unlock()
        let issued: Issued
        switch r.tls {
        case .none: throw Failure.custom("\(r.domain) is HTTP only.")
        case .custom: issued = try custom(r)
        case .local: issued = try local(r.domain)
        }
        lock.lock(); cache[r.id] = (fp, issued); lock.unlock()
        return issued
    }

    func local(_ domain: String) throws -> Issued {
        try authority()
        let base = folder + "/issued/" + Self.safe(domain)
        if let pem = try? String(contentsOfFile: base + ".pem", encoding: .utf8), let k = try? String(contentsOfFile: base + "-key.pem", encoding: .utf8),
           let c = try? Certificate(pemEncoded: pem), c.notValidAfter > Date() + 30 * 86400, c.issuer == (try? authority().cert.subject),
           let chain = try? NIOSSLCertificate.fromPEMBytes(Array(pem.utf8)), let key = try? NIOSSLPrivateKey(bytes: Array(k.utf8), format: .pem) {
            return Issued(chain: chain, key: key, notAfter: c.notValidAfter, issuer: LocalDomainsConfig.caName, path: base + ".pem")
        }
        let made = try issue(domain)
        try write(made.pem, to: base + ".pem", mode: 0o644)
        try write(made.key, to: base + "-key.pem", mode: 0o600)
        return Issued(chain: try NIOSSLCertificate.fromPEMBytes(Array(made.pem.utf8)), key: try NIOSSLPrivateKey(bytes: Array(made.key.utf8), format: .pem),
                      notAfter: made.notAfter, issuer: LocalDomainsConfig.caName, path: base + ".pem")
    }

    /// The person's own certificate: it must not have expired, must match its key and must cover the domain.
    func custom(_ r: DomainRoute) throws -> Issued {
        guard let cp = r.certPath, let kp = r.keyPath,
              let pem = try? String(contentsOfFile: (cp as NSString).expandingTildeInPath, encoding: .utf8),
              let kpem = try? String(contentsOfFile: (kp as NSString).expandingTildeInPath, encoding: .utf8) else {
            throw Failure.custom("Devtop can't read the certificate or key for \(r.domain).")
        }
        try Self.validate(certificate: pem, key: kpem, domain: r.domain)
        let leaf = try Certificate(pemEncoded: pem)
        return Issued(chain: try NIOSSLCertificate.fromPEMBytes(Array(pem.utf8)), key: try NIOSSLPrivateKey(bytes: Array(kpem.utf8), format: .pem),
                      notAfter: leaf.notValidAfter, issuer: leaf.issuer.description, path: cp)
    }

    public static func validate(certificate pem: String, key: String, domain: String) throws {
        guard let leaf = try? Certificate(pemEncoded: pem) else { throw Failure.custom("The certificate isn't a PEM certificate.") }
        guard leaf.notValidAfter > Date() else { throw Failure.custom("The certificate expired on \(leaf.notValidAfter.formatted(date: .abbreviated, time: .omitted)).") }
        guard let k = try? Certificate.PrivateKey(pemEncoded: key) else { throw Failure.custom("The key isn't a PEM private key.") }
        guard k.publicKey == leaf.publicKey else { throw Failure.custom("The key doesn't belong to the certificate.") }
        let names = (try? leaf.extensions.subjectAlternativeNames)??.compactMap { n -> String? in if case .dnsName(let d) = n { d.lowercased() } else { nil } } ?? []
        guard covers(names, domain) else { throw Failure.custom("The certificate doesn't cover \(domain) (it covers \(names.joined(separator: ", "))).") }
    }
    static func covers(_ names: [String], _ domain: String) -> Bool {
        let d = domain.lowercased()
        if names.contains(d) { return true }
        if d.hasPrefix("*.") { return false }
        return names.contains { n in
            guard n.hasPrefix("*.") else { return false }
            let suffix = n.dropFirst(1)
            return d.hasSuffix(suffix) && !d.dropLast(suffix.count).contains(".") && !d.dropLast(suffix.count).isEmpty
        }
    }

    /// Every certificate devtopd has served or would serve, for HTTPS in the app.
    func list(_ routes: [DomainRoute]) -> [CertificateInfo] {
        routes.filter(\.secure).compactMap { r in
            guard let c = try? certificate(for: r) else { return nil }
            return CertificateInfo(domain: r.domain, issuer: c.issuer, notAfter: c.notAfter, path: c.path)
        }
    }

    func forgetAll() {
        lock.lock(); cache = [:]; lock.unlock()
        try? FileManager.default.removeItem(atPath: folder + "/issued")
        try? FileManager.default.createDirectory(atPath: folder + "/issued", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private func write(_ s: String, to path: String, mode: Int) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard FileManager.default.createFile(atPath: path + ".tmp", contents: Data(s.utf8), attributes: [.posixPermissions: mode]),
              rename(path + ".tmp", path) == 0 else { throw Failure.custom("Devtop couldn't write \(path).") }
    }
}
