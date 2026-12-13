import Foundation

/// Services a project can be given in one click: installed with Homebrew if needed, started as a Homebrew service,
/// and written into the project's .env.
public struct ProjectService: Sendable, Identifiable, Equatable {
    public let id: String, name: String, detail: String, icon: String
    public let formula: String
    public let port: UInt16
    public static let all: [ProjectService] = [
        .init(id: "redis", name: "Redis", detail: "Cache, queues and sessions", icon: "bolt.horizontal", formula: "redis", port: 6379),
        .init(id: "meilisearch", name: "Meilisearch", detail: "Fast full-text search (Laravel Scout, InstantSearch)", icon: "magnifyingglass", formula: "meilisearch", port: 7700),
        .init(id: "minio", name: "MinIO", detail: "S3-compatible file storage, with a bucket for the project", icon: "externaldrive.connected.to.line.below", formula: "minio", port: 9000),
    ]

    /// Lines for the project's .env. `everything` also switches Laravel's cache, queue and sessions to Redis.
    public func env(laravel: Bool, bucket: String, everything: Bool = false) -> [String] {
        switch id {
        case "redis":
            return ["REDIS_HOST=127.0.0.1", "REDIS_PORT=\(port)"] + (laravel && everything ? ["CACHE_STORE=redis", "QUEUE_CONNECTION=redis", "SESSION_DRIVER=redis"] : [])
                + (laravel ? [] : ["REDIS_URL=redis://127.0.0.1:\(port)"])
        case "meilisearch":
            return ["MEILISEARCH_HOST=http://127.0.0.1:\(port)"] + (laravel ? ["SCOUT_DRIVER=meilisearch"] : [])
        case "minio":
            return ["AWS_ACCESS_KEY_ID=minioadmin", "AWS_SECRET_ACCESS_KEY=minioadmin", "AWS_DEFAULT_REGION=us-east-1", "AWS_BUCKET=\(bucket)",
                    "AWS_ENDPOINT=http://127.0.0.1:\(port)", "AWS_USE_PATH_STYLE_ENDPOINT=true"] + (laravel ? ["FILESYSTEM_DISK=s3"] : [])
        default: return []
        }
    }
    /// What runs after it starts: MinIO gets the project's bucket.
    public func afterStart(bucket: String) -> String? {
        guard id == "minio" else { return nil }
        let mc = "\"$(brew --prefix)/opt/minio-mc/bin/mc\""
        return "(brew list minio-mc >/dev/null 2>&1 || brew install minio-mc) && \(mc) alias set devtop http://127.0.0.1:\(port) minioadmin minioadmin >/dev/null && \(mc) mb --ignore-existing devtop/\(bucket)"
    }
    /// A bucket name S3 accepts, from the project's folder name.
    public static func bucket(for root: String) -> String {
        let s = (root as NSString).lastPathComponent.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let b = String(s).split(separator: "-").joined(separator: "-")
        return b.count >= 3 ? String(b.prefix(63)) : "app-" + b
    }
}

extension ProjectService {
    /// Whether something accepts connections on 127.0.0.1 at this port.
    public static func listening(_ port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 } }
    }
}
