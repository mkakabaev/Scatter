import Darwin
import Foundation

/// Shared ephemeral session + capped downloads for web-link enrichment.
enum WebLinkHTTP {
    /// Hosts enrichment may contact for one pasted link. Page HTML, manifests and redirects choose
    /// the follow-up URLs, so local and private addresses are reachable only when the pasted link
    /// is itself local (dev servers keep their favicon). Public-looking names are resolved; any
    /// loopback / private / link-local answer is refused unless the pasted link is itself local.
    struct FetchPolicy: Sendable {
        let allowsLocalHosts: Bool
        private let resolveAddresses: @Sendable (String) -> [String]

        init(
            pageURL: URL,
            resolveAddresses: @escaping @Sendable (String) -> [String] = FetchPolicy.systemResolvedAddresses
        ) {
            allowsLocalHosts = Self.isLocal(host: pageURL.host)
            self.resolveAddresses = resolveAddresses
        }

        func permits(_ url: URL) -> Bool {
            guard url.isHTTP, let host = url.host, !host.isEmpty else { return false }
            if allowsLocalHosts { return true }
            if Self.isLocal(host: host) { return false }
            return !resolvesToLocal(host)
        }

        /// Literal local names skip DNS. A lookup that fails or returns no address is refused.
        private func resolvesToLocal(_ host: String) -> Bool {
            if Self.isLiteralAddress(host) { return false }
            let addresses = resolveAddresses(host)
            guard !addresses.isEmpty else { return true }
            return addresses.contains { Self.isLocal(host: $0) }
        }

        static func isLiteralAddress(_ host: String) -> Bool {
            var name = host.lowercased()
            if name.hasPrefix("["), name.hasSuffix("]") {
                name = String(name.dropFirst().dropLast())
            }
            var v4 = in_addr()
            if inet_pton(AF_INET, name, &v4) == 1 { return true }
            var v6 = in6_addr()
            return inet_pton(AF_INET6, name, &v6) == 1
        }

        static func systemResolvedAddresses(of host: String) -> [String] {
            var hints = addrinfo()
            hints.ai_family = AF_UNSPEC
            hints.ai_socktype = SOCK_STREAM
            var result: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return [] }
            defer { freeaddrinfo(first) }
            var addresses: [String] = []
            var ptr: UnsafeMutablePointer<addrinfo>? = first
            while let info = ptr {
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let length = socklen_t(info.pointee.ai_addrlen)
                if getnameinfo(
                    info.pointee.ai_addr,
                    length,
                    &buffer,
                    socklen_t(buffer.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                ) == 0 {
                    let end = buffer.firstIndex(of: 0) ?? buffer.endIndex
                    let utf8 = buffer[..<end].map { UInt8(bitPattern: $0) }
                    addresses.append(String(decoding: utf8, as: UTF8.self))
                }
                ptr = info.pointee.ai_next
            }
            return addresses
        }

        /// Never https → http, never off http(s), never into a host `permits` refuses.
        func permitsRedirect(from source: URL?, to target: URL) -> Bool {
            if source?.scheme?.lowercased() == "https", target.scheme?.lowercased() != "https" {
                return false
            }
            return permits(target)
        }

        /// Loopback, link-local, private / unique-local, CGNAT, unspecified, multicast addresses;
        /// `localhost`, mDNS / home-network suffixes, and single-label intranet names.
        static func isLocal(host: String?) -> Bool {
            guard var name = host?.lowercased(), !name.isEmpty else { return false }
            if name.hasPrefix("["), name.hasSuffix("]") {
                name = String(name.dropFirst().dropLast())
            }
            if name.hasSuffix(".") { name.removeLast() }
            var v4 = in_addr()
            if inet_pton(AF_INET, name, &v4) == 1 {
                return isLocalIPv4(UInt32(bigEndian: v4.s_addr))
            }
            var v6 = in6_addr()
            if inet_pton(AF_INET6, name, &v6) == 1 {
                return isLocalIPv6(withUnsafeBytes(of: &v6) { Array($0) })
            }
            // Shorthand numeric forms (`2130706433`, `0x7f.1`) still reach an address.
            if name.first?.isNumber == true, name.allSatisfy({ $0.isHexDigit || $0 == "." || $0 == "x" }) {
                return true
            }
            if !name.contains(".") { return true }
            let localSuffixes = [".localhost", ".local", ".internal", ".lan", ".home.arpa"]
            return name == "localhost" || localSuffixes.contains { name.hasSuffix($0) }
        }

        private static func isLocalIPv4(_ address: UInt32) -> Bool {
            let a = address >> 24, b = (address >> 16) & 0xFF
            return a == 0 || a == 10 || a == 127 || a >= 224
                || (a == 169 && b == 254)
                || (a == 172 && (16...31).contains(b))
                || (a == 192 && b == 168)
                || (a == 100 && (64...127).contains(b))
        }

        private static func isLocalIPv6(_ bytes: [UInt8]) -> Bool {
            guard bytes.count == 16 else { return true }
            if bytes[0..<15].allSatisfy({ $0 == 0 }) { return true } // :: and ::1
            if bytes[0] == 0xFE, bytes[1] & 0xC0 == 0x80 { return true } // fe80::/10
            if bytes[0] & 0xFE == 0xFC { return true } // fc00::/7
            if bytes[0] == 0xFF { return true } // multicast
            if bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF { // ::ffff:a.b.c.d
                return isLocalIPv4(ipv4(from: bytes, offset: 12))
            }
            // IPv4-compatible ::a.b.c.d (deprecated), including ::127.0.0.1.
            if bytes[0..<12].allSatisfy({ $0 == 0 }) {
                return isLocalIPv4(ipv4(from: bytes, offset: 12))
            }
            // NAT64 well-known prefix 64:ff9b::/96
            if bytes[0] == 0x00, bytes[1] == 0x64, bytes[2] == 0xFF, bytes[3] == 0x9B,
               bytes[4..<12].allSatisfy({ $0 == 0 }) {
                return isLocalIPv4(ipv4(from: bytes, offset: 12))
            }
            // 6to4 2002::/16 — the next 32 bits are the embedded IPv4.
            if bytes[0] == 0x20, bytes[1] == 0x02 {
                return isLocalIPv4(ipv4(from: bytes, offset: 2))
            }
            return false
        }

        private static func ipv4(from bytes: [UInt8], offset: Int) -> UInt32 {
            bytes[offset..<(offset + 4)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        }
    }

    private final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
        let policy: FetchPolicy

        init(policy: FetchPolicy) {
            self.policy = policy
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            guard let target = request.url, policy.permitsRedirect(from: response.url, to: target) else {
                return nil
            }
            return request
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.urlCache = nil
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
        ]
        return URLSession(configuration: config)
    }()

    static let htmlByteLimit = 256 * 1024
    static let manifestByteLimit = 64 * 1024
    static let imageByteLimit = 1_500_000

    struct PagePrefix {
        var data: Data
        var finalURL: URL
        var charset: String?
        /// False when the body was cut at `limit` or by a stream error.
        var isComplete: Bool
    }

    /// The pasted page itself is always fetched; `policy` guards its redirects.
    static func fetchPrefix(from url: URL, limit: Int, policy: FetchPolicy) async -> PagePrefix? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("text/html,application/xhtml+xml;q=0.9,image/*;q=0.8,*/*;q=0.5", forHTTPHeaderField: "Accept")
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: RedirectGuard(policy: policy))
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            var data = Data()
            data.reserveCapacity(min(limit, 64 * 1024))
            var isComplete = true
            do {
                for try await byte in bytes {
                    data.append(byte)
                    if data.count >= limit {
                        bytes.task.cancel()
                        isComplete = false
                        break
                    }
                }
            } catch {
                if data.isEmpty { return nil }
                isComplete = false
            }
            return PagePrefix(
                data: data,
                finalURL: response.url ?? url,
                charset: charsetFromContentType(http.value(forHTTPHeaderField: "Content-Type")),
                isComplete: isComplete
            )
        } catch {
            return nil
        }
    }

    static func downloadImage(_ url: URL, policy: FetchPolicy) async -> Data? {
        guard policy.permits(url) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("image/png,image/jpeg,image/x-icon,image/*;q=0.8,*/*;q=0.5", forHTTPHeaderField: "Accept")
        do {
            return try await downloadCapped(request, limit: imageByteLimit, policy: policy) { http in
                http.mimeType?.lowercased().hasPrefix("text/") != true
            }
        } catch {
            return nil
        }
    }

    static func downloadManifest(_ url: URL, policy: FetchPolicy) async -> Data? {
        guard policy.permits(url) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue(
            "application/manifest+json,application/json;q=0.9,*/*;q=0.5",
            forHTTPHeaderField: "Accept"
        )
        do {
            return try await downloadCapped(request, limit: manifestByteLimit, policy: policy)
        } catch {
            Feedback.report("manifest obtain failed", error: error)
            return nil
        }
    }

    /// Whole 2xx body, or nil when it is empty, rejected by `accept`, or larger than `limit` (declared or streamed).
    private static func downloadCapped(
        _ request: URLRequest,
        limit: Int,
        policy: FetchPolicy,
        accept: (HTTPURLResponse) -> Bool = { _ in true }
    ) async throws -> Data? {
        let (bytes, response) = try await session.bytes(for: request, delegate: RedirectGuard(policy: policy))
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              http.expectedContentLength <= Int64(limit),
              accept(http) else {
            bytes.task.cancel()
            return nil
        }
        guard let data = try await collect(bytes, limit: limit) else {
            bytes.task.cancel()
            return nil
        }
        return data.isEmpty ? nil : data
    }

    /// All bytes of `bytes`, or nil as soon as more than `limit` arrive (never a truncated body).
    static func collect<Bytes: AsyncSequence>(_ bytes: Bytes, limit: Int) async throws -> Data?
    where Bytes.Element == UInt8 {
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { return nil }
            data.append(byte)
        }
        return data
    }

    private static func charsetFromContentType(_ contentType: String?) -> String? {
        guard let contentType else { return nil }
        guard let regex = try? NSRegularExpression(pattern: #"charset\s*=\s*["']?\s*([A-Za-z0-9._-]+)"#, options: [.caseInsensitive]) else {
            return nil
        }
        let ns = contentType as NSString
        guard let match = regex.firstMatch(in: contentType, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }
}
