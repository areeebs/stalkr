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

    public init(timestamp: Date, title: String, detail: String, severity: Severity, processName: String) {
        self.id = UUID()
        self.timestamp = timestamp
        self.title = title
        self.detail = detail
        self.severity = severity
        self.processName = processName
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
