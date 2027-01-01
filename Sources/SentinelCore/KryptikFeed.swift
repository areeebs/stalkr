import Foundation

/// Reads the scored IOC feed already published by the user's own KRYPTIK
/// project (https://github.com/areeebs/kryptik), a static, client-side,
/// no-server threat-intel site. Its GitHub Pages build republishes
/// docs/data/iocs.json on a schedule — no key, no signup, already theirs.
/// We fetch it periodically, cache it to disk so lookups work offline
/// between refreshes, and match outbound hosts against it locally.
public final class KryptikFeed {
    nonisolated(unsafe) public static let shared = KryptikFeed()

    public struct Match {
        public let score: Int
        public let band: String
        public let sources: [String]
    }

    private struct Entry: Codable {
        let v: String   // value: ip, cidr, domain, or sha256
        let t: String   // type
        let s: Int      // score 0-100
        let b: String   // band: critical/high/medium
        let src: [String]
    }

    private let feedURL = URL(string: "https://areeebs.github.io/kryptik/data/iocs.json")!
    private let cachePath: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("STALKR", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("kryptik-iocs-cache.json")
    }()

    private var exactIPs: [String: Entry] = [:]
    private var domains: [String: Entry] = [:]
    private var cidrs: [(network: UInt32, maskBits: Int, entry: Entry)] = []
    private var hashes: [String: Entry] = [:]
    private let queue = DispatchQueue(label: "stalkr.kryptikfeed")

    /// Surfaced in the UI so it's never a silent background fetch — shows
    /// whether the live KRYPTIK feed has actually been reached, how many
    /// indicators are loaded, and when they were last refreshed.
    public struct Status {
        public let indicatorCount: Int
        public let lastRefreshed: Date?
        public let lastRefreshFailed: Bool
        public init(indicatorCount: Int, lastRefreshed: Date?, lastRefreshFailed: Bool) {
            self.indicatorCount = indicatorCount
            self.lastRefreshed = lastRefreshed
            self.lastRefreshFailed = lastRefreshFailed
        }
    }
    nonisolated(unsafe) public private(set) var status = Status(indicatorCount: 0, lastRefreshed: nil, lastRefreshFailed: false)
    public var onStatusChange: (() -> Void)?

    private init() {
        loadFromCache()
    }

    public func start(refreshEvery seconds: TimeInterval = 30 * 60) {
        refresh()
        Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    public func refresh() {
        URLSession.shared.dataTask(with: feedURL) { [weak self] data, _, error in
            guard let self else { return }
            guard let data else {
                self.status = Status(indicatorCount: self.status.indicatorCount, lastRefreshed: self.status.lastRefreshed, lastRefreshFailed: true)
                self.onStatusChange?()
                return
            }
            self.queue.async {
                self.ingest(data)
                try? data.write(to: self.cachePath)
                DispatchQueue.main.async {
                    self.status = Status(indicatorCount: self.exactIPs.count + self.domains.count + self.cidrs.count + self.hashes.count, lastRefreshed: Date(), lastRefreshFailed: false)
                    self.onStatusChange?()
                }
            }
        }.resume()
    }

    private func loadFromCache() {
        guard let data = try? Data(contentsOf: cachePath) else { return }
        ingest(data)
        status = Status(indicatorCount: exactIPs.count + domains.count + cidrs.count + hashes.count, lastRefreshed: nil, lastRefreshFailed: false)
    }

    private func ingest(_ data: Data) {
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return }
        var ips: [String: Entry] = [:]
        var doms: [String: Entry] = [:]
        var ranges: [(UInt32, Int, Entry)] = []
        var hashMap: [String: Entry] = [:]

        for e in entries {
            switch e.t {
            case "ip":
                ips[e.v] = e
            case "domain":
                doms[e.v.lowercased()] = e
            case "cidr":
                if let parsed = Self.parseCIDR(e.v) {
                    ranges.append((parsed.network, parsed.maskBits, e))
                }
            case "sha256", "md5", "sha1":
                hashMap[e.v.lowercased()] = e
            default:
                break
            }
        }

        exactIPs = ips
        domains = doms
        cidrs = ranges
        hashes = hashMap
    }

    /// Checks a connection's remote host (an IP, or a domain) against the feed.
    public func match(host: String) -> Match? {
        var result: Match?
        queue.sync {
            let lower = host.lowercased()
            if let e = exactIPs[host] {
                result = Match(score: e.s, band: e.b, sources: e.src)
                return
            }
            if let e = domains[lower] ?? domains.first(where: { lower == $0.key || lower.hasSuffix("." + $0.key) })?.value {
                result = Match(score: e.s, band: e.b, sources: e.src)
                return
            }
            if let ip = Self.ipv4ToUInt32(host) {
                for (network, maskBits, e) in cidrs {
                    let mask: UInt32 = maskBits == 0 ? 0 : ~UInt32(0) << (32 - maskBits)
                    if (ip & mask) == (network & mask) {
                        result = Match(score: e.s, band: e.b, sources: e.src)
                        return
                    }
                }
            }
        }
        return result
    }

    /// Checks a downloaded file's hash against the feed's known-malware list.
    public func matchHash(sha256: String) -> Match? {
        var result: Match?
        queue.sync {
            if let e = hashes[sha256.lowercased()] {
                result = Match(score: e.s, band: e.b, sources: e.src)
            }
        }
        return result
    }

    private static func ipv4ToUInt32(_ s: String) -> UInt32? {
        let parts = s.split(separator: ".").compactMap { UInt32($0) }
        guard parts.count == 4, parts.allSatisfy({ $0 <= 255 }) else { return nil }
        return (parts[0] << 24) | (parts[1] << 16) | (parts[2] << 8) | parts[3]
    }

    private static func parseCIDR(_ s: String) -> (network: UInt32, maskBits: Int)? {
        let parts = s.split(separator: "/")
        guard parts.count == 2, let bits = Int(parts[1]), let ip = ipv4ToUInt32(String(parts[0])) else { return nil }
        return (ip, bits)
    }
}
