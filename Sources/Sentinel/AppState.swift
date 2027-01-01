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

    private let networkMonitor = NetworkMonitor()
    private let dnsMonitor = DNSMonitor()
    private let fileWatcher = FileWatcher()
    private let eslMonitor = ESLoggerMonitor()
    private let rules = RulesEngine()

    private var processNameCache: [Int32: String] = [:]
    private let maxFeedLength = 200

    func startAll() {
        startNetwork()
        startFileWatcher()
        startDNS()
        startESLogger()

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
        networkStatus = .stopped
        dnsStatus = .stopped
        fileStatus = .stopped
        eslStatus = .stopped
    }

    private func startNetwork() {
        networkMonitor.onEvent = { [weak self] event in
            DispatchQueue.main.async {
                self?.processNameCache[event.pid] = event.processName
                self?.pushCapped(&(self!.networkEvents), event)
            }
        }
        networkMonitor.start()
        networkStatus = .running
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
                self?.pushCapped(&(self!.dnsEvents), event)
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
