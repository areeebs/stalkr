import Foundation

public enum Severity: String, Codable {
    case info, warning, critical
}

public struct BehaviorEvent: Identifiable, Codable {
    public let id: UUID
    public let timestamp: Date
    public let eventType: String
    public let processName: String
    public let pid: Int32
    public let targetPath: String?

    public init(timestamp: Date, eventType: String, processName: String, pid: Int32, targetPath: String?) {
        self.id = UUID()
        self.timestamp = timestamp
        self.eventType = eventType
        self.processName = processName
        self.pid = pid
        self.targetPath = targetPath
    }
}

public struct NetworkEvent: Identifiable, Codable {
    public let id: UUID
    public let timestamp: Date
    public let pid: Int32
    public let processName: String
    public let remoteAddress: String
    public let remotePort: Int

    public init(timestamp: Date, pid: Int32, processName: String, remoteAddress: String, remotePort: Int) {
        self.id = UUID()
        self.timestamp = timestamp
        self.pid = pid
        self.processName = processName
        self.remoteAddress = remoteAddress
        self.remotePort = remotePort
    }
}

public struct DNSEvent: Identifiable, Codable {
    public let id: UUID
    public let timestamp: Date
    public let domain: String
    public let requestingProcessName: String?
    public let requestingPid: Int32?
    public let rawMessage: String

    public init(timestamp: Date, domain: String, requestingProcessName: String? = nil, requestingPid: Int32? = nil, rawMessage: String) {
        self.id = UUID()
        self.timestamp = timestamp
        self.domain = domain
        self.requestingProcessName = requestingProcessName
        self.requestingPid = requestingPid
        self.rawMessage = rawMessage
    }
}

public struct FileEvent: Identifiable, Codable {
    public let id: UUID
    public let timestamp: Date
    public let path: String
    public let changeType: String

    public init(timestamp: Date, path: String, changeType: String) {
        self.id = UUID()
        self.timestamp = timestamp
        self.path = path
        self.changeType = changeType
    }
}

public struct SentinelAlert: Identifiable, Codable {
    public let id: UUID
    public let timestamp: Date
    public let title: String
    public let detail: String
    public let severity: Severity
    public let processName: String
    /// The forensic specifics (full path, hash, sources) — kept out of the
    /// card itself so the card stays a title + one short line, but still
    /// available on hover for anyone who wants it.
    public let fullDetail: String?

    public init(timestamp: Date, title: String, detail: String, severity: Severity, processName: String, fullDetail: String? = nil) {
        self.id = UUID()
        self.timestamp = timestamp
        self.title = title
        self.detail = detail
        self.severity = severity
        self.processName = processName
        self.fullDetail = fullDetail
    }
}

/// A static lookup of known analytics/tracking domains, used only to flag
/// connections for the user's review — not a live, updated threat feed.
public enum TrackerDatabase {
    public static let knownTrackers: [String: String] = [
        "omtrdc.net": "Adobe Analytics",
        "2o7.net": "Adobe Analytics",
        "threatmetrix.com": "LexisNexis ThreatMetrix",
        "dynatrace.com": "Dynatrace",
        "clarity.ms": "Microsoft Clarity",
        "newrelic.com": "New Relic",
        "nr-data.net": "New Relic",
        "datadoghq.com": "Datadog",
        "mailgun.org": "Mailgun",
        "segment.io": "Segment",
        "mixpanel.com": "Mixpanel",
        "amplitude.com": "Amplitude",
        "fullstory.com": "FullStory",
        "hotjar.com": "Hotjar",
        "sentry.io": "Sentry",
        "bugsnag.com": "Bugsnag",
        "doubleclick.net": "Google Ads",
        "google-analytics.com": "Google Analytics"
    ]

    /// Returns the matched company name if `domain` belongs to (or is a
    /// subdomain of) a known tracker, else nil.
    public static func lookup(domain: String) -> String? {
        let lower = domain.lowercased()
        for (suffix, company) in knownTrackers where lower == suffix || lower.hasSuffix("." + suffix) {
            return company
        }
        return nil
    }
}

public struct ConnectionRecord: Identifiable, Codable {
    public let id: UUID
    public let host: String
    public let processName: String
    public var bytesSent: Int64
    public var bytesReceived: Int64
    public var connectionCount: Int
    public var firstSeen: Date
    public var lastSeen: Date
    public var trackerCompany: String?
    public var isBlocked: Bool
    /// Set when the host matched a live entry in the user's own KRYPTIK
    /// threat-intel feed (github.com/areeebs/kryptik) — a reported-malicious
    /// IP/CIDR/domain, not just a privacy-concern tracker.
    public var threatBand: String?
    public var threatSources: [String]

    public var isFlagged: Bool { trackerCompany != nil }
    public var isThreat: Bool { threatBand != nil }

    public init(
        host: String,
        processName: String,
        bytesSent: Int64 = 0,
        bytesReceived: Int64 = 0,
        connectionCount: Int = 1,
        firstSeen: Date = Date(),
        lastSeen: Date = Date(),
        trackerCompany: String? = nil,
        isBlocked: Bool = false,
        threatBand: String? = nil,
        threatSources: [String] = []
    ) {
        self.id = UUID()
        self.host = host
        self.processName = processName
        self.bytesSent = bytesSent
        self.bytesReceived = bytesReceived
        self.connectionCount = connectionCount
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
        self.trackerCompany = trackerCompany
        self.isBlocked = isBlocked
        self.threatBand = threatBand
        self.threatSources = threatSources
    }
}

public struct SenderSummary: Identifiable, Codable {
    public let id: String
    public let processName: String
    public var bytesSent: Int64
    public var bytesReceived: Int64
    public var hostCount: Int
    public var flaggedCount: Int

    public init(processName: String, bytesSent: Int64 = 0, bytesReceived: Int64 = 0, hostCount: Int = 0, flaggedCount: Int = 0) {
        self.id = processName
        self.processName = processName
        self.bytesSent = bytesSent
        self.bytesReceived = bytesReceived
        self.hostCount = hostCount
        self.flaggedCount = flaggedCount
    }
}

public final class CorrelatedProcess: Identifiable, ObservableObject {
    public let id: Int32
    public let processName: String
    @Published public var connections: [NetworkEvent] = []
    @Published public var dnsQueries: [DNSEvent] = []
    @Published public var fileChanges: [FileEvent] = []
    @Published public var behaviorEvents: [BehaviorEvent] = []
    @Published public var alerts: [SentinelAlert] = []
    var lastSeen: Date = Date()

    public init(pid: Int32, processName: String) {
        self.id = pid
        self.processName = processName
    }
}
