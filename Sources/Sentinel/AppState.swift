import Foundation
import Combine
import SentinelCore

enum MonitorStatus: String {
    case stopped, running, permissionDenied, error
}

final class AppState: ObservableObject {
    @Published var networkEvents: [NetworkEvent] = []
    @Published var dnsEvents: [DNSEvent] = []
    @Published var fileEvents: [FileEvent] = []
    @Published var behaviorEvents: [BehaviorEvent] = []
    @Published var alerts: [SentinelAlert] = []

    @Published var networkStatus: MonitorStatus = .stopped
    @Published var dnsStatus: MonitorStatus = .stopped
    @Published var fileStatus: MonitorStatus = .stopped
    @Published var eslStatus: MonitorStatus = .stopped
    @Published var eslErrorMessage: String?

    // Sender/connection view (the "Customs"-style window)
    @Published var connections: [ConnectionRecord] = []
    @Published var senders: [SenderSummary] = []

    private let networkMonitor = NetworkMonitor()
    private let dnsMonitor = DNSMonitor()
    private let fileWatcher = FileWatcher()
    private let eslMonitor = ESLoggerMonitor()
    private let byteMonitor = ByteUsageMonitor()
    private let rules = RulesEngine()

    private var processNameCache: [Int32: String] = [:]
    private let maxFeedLength = 200
    // key: "processName|host"
    private var connectionIndex: [String: Int] = [:]
    private var senderIndex: [String: Int] = [:]

    func startAll() {
        startNetwork()
        startFileWatcher()
        startDNS()
        startESLogger()
        startByteUsage()

        rules.onAlert = { [weak self] alert in
            DispatchQueue.main.async {
                self?.pushAlert(alert)
            }
        }
    }

    func stopAll() {
        networkMonitor.stop()
        dnsMonitor.stop()
        fileWatcher.stop()
        eslMonitor.stop()
        byteMonitor.stop()
        networkStatus = .stopped
        dnsStatus = .stopped
        fileStatus = .stopped
        eslStatus = .stopped
    }

    func toggleBlock(for connectionId: UUID) {
        guard let idx = connections.firstIndex(where: { $0.id == connectionId }) else { return }
        connections[idx].isBlocked.toggle()
        // Real network-level enforcement (a firewall rule or packet filter) is
        // not implemented yet — this only marks the record for the UI.
    }

    private func startNetwork() {
        networkMonitor.onEvent = { [weak self] event in
            DispatchQueue.main.async {
                guard let self else { return }
                self.processNameCache[event.pid] = event.processName
                self.pushCapped(&self.networkEvents, event)
                self.recordConnection(processName: event.processName, host: event.remoteAddress)
            }
        }
        networkMonitor.start()
        networkStatus = .running
    }

    private func startByteUsage() {
        byteMonitor.onSample = { [weak self] samples in
            DispatchQueue.main.async {
                guard let self else { return }
                for sample in samples {
                    self.applyByteSample(sample)
                }
            }
        }
        byteMonitor.start()
    }

    private func applyByteSample(_ sample: ByteUsageMonitor.Sample) {
        if let idx = senderIndex[sample.processName] {
            senders[idx].bytesSent = sample.bytesOut
            senders[idx].bytesReceived = sample.bytesIn
        } else {
            var summary = SenderSummary(processName: sample.processName)
            summary.bytesSent = sample.bytesOut
            summary.bytesReceived = sample.bytesIn
            senderIndex[sample.processName] = senders.count
            senders.append(summary)
        }
    }

    private func recordConnection(processName: String, host: String) {
        let trackerCompany = TrackerDatabase.lookup(domain: host)
        let key = "\(processName)|\(host)"

        if let idx = connectionIndex[key] {
            connections[idx].connectionCount += 1
            connections[idx].lastSeen = Date()
        } else {
            let record = ConnectionRecord(
                host: host,
                processName: processName,
                trackerCompany: trackerCompany
            )
            connectionIndex[key] = connections.count
            connections.append(record)
        }

        if let senderIdx = senderIndex[processName] {
            senders[senderIdx].hostCount = Set(connections.filter { $0.processName == processName }.map(\.host)).count
            if trackerCompany != nil {
                senders[senderIdx].flaggedCount += 1
            }
        } else {
            var summary = SenderSummary(processName: processName)
            summary.hostCount = 1
            summary.flaggedCount = trackerCompany != nil ? 1 : 0
            senderIndex[processName] = senders.count
            senders.append(summary)
        }
    }

    private func startFileWatcher() {
        let home = NSHomeDirectory()
        let paths = [
            "/Applications",
            "\(home)/Library/Application Support"
        ]
        fileWatcher.onEvent = { [weak self] event in
            DispatchQueue.main.async {
                self?.pushCapped(&(self!.fileEvents), event)
            }
        }
        fileWatcher.start(paths: paths)
        fileStatus = .running
    }

    private func startDNS() {
        dnsMonitor.onEvent = { [weak self] event in
            DispatchQueue.main.async {
                guard let self else { return }
                self.pushCapped(&self.dnsEvents, event)
                // Domain names (not raw IPs) are what the tracker lookup needs,
                // and what's shown to the user, so resolved lookups feed the
                // same connection table network events do.
                if event.domain != "<private>", let name = event.requestingProcessName {
                    self.recordConnection(processName: name, host: event.domain)
                }
            }
        }
        dnsMonitor.start()
        dnsStatus = .running
    }

    private func startESLogger() {
        eslMonitor.onEvent = { [weak self] event in
            DispatchQueue.main.async {
                self?.pushCapped(&(self!.behaviorEvents), event)
                self?.rules.evaluate(behavior: event)
            }
        }
        eslMonitor.onError = { [weak self] message in
            DispatchQueue.main.async {
                self?.eslStatus = message.contains("Operation not permitted") || message.contains("root") ? .permissionDenied : .error
                self?.eslErrorMessage = message
            }
        }
        eslMonitor.start()
        eslStatus = .running
    }

    private func pushCapped<T>(_ array: inout [T], _ element: T) {
        array.append(element)
        if array.count > maxFeedLength {
            array.removeFirst(array.count - maxFeedLength)
        }
    }

    private func pushAlert(_ alert: SentinelAlert) {
        alerts.insert(alert, at: 0)
        if alerts.count > 500 {
            alerts.removeLast(alerts.count - 500)
        }
    }
}
