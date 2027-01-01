import Foundation
import Combine
import SentinelCore
import UserNotifications
import AppKit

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

    @Published var blockErrorMessage: String?
    @Published var xprotectSummary: String?
    @Published var kryptikStatus = KryptikFeed.Status(indicatorCount: 0, lastRefreshed: nil, lastRefreshFailed: false)

    // Real domain-name visibility via our own local DNS proxy.
    @Published var domainVisibilityOn: Bool = false
    @Published var domainVisibilityBusy: Bool = false
    @Published var domainVisibilityError: String?

    private let networkMonitor = NetworkMonitor()
    private let dnsMonitor = DNSMonitor()
    private let fileWatcher = FileWatcher()
    // Watches only the handful of places software registers itself to run
    // automatically forever (the same technique Objective-See's BlockBlock
    // uses) — almost all persistent malware has to write here, so this is a
    // narrow, high-signal check rather than a broad file scan.
    private let persistenceWatcher = FileWatcher()
    private let downloadsScanner = DownloadsScanner()
    private let eslMonitor = ESLoggerMonitor()
    // No-permission substitute for eslogger's exec-level hardware-fingerprinting
    // rule — polls `ps` instead, which needs no special access at all.
    private let hardwareProbeMonitor = HardwareProbeMonitor()
    private let byteMonitor = ByteUsageMonitor()
    private let micMonitor = MicCameraMonitor()
    private let rules = RulesEngine()
    let dailyUsage = DailyUsageStore()

    private var proxyLogReader: DNSProxyLogReader?
    private let helperBinaryName = "StalkrDNSHelper"
    private let proxyLogPath = "/tmp/stalkr_dns_log.jsonl"
    // Recent (timestamp, processName) pairs from the redacted mDNSResponder
    // log — paired against the proxy's real-domain entries by nearest
    // timestamp, since neither source alone has both the domain and the app.
    private var recentDNSAttribution: [(Date, String)] = []

    @Published var micActive: Bool = false

    private var processNameCache: [Int32: String] = [:]
    private let maxFeedLength = 200
    // key: "processName|host"
    private var connectionIndex: [String: Int] = [:]
    private var senderIndex: [String: Int] = [:]

    private var hasStarted = false

    func startAll() {
        guard !hasStarted else { return }
        hasStarted = true
        startNetwork()
        startFileWatcher()
        startPersistenceWatcher()
        startDownloadsScanner()
        startDNS()
        startESLogger()
        startHardwareProbeMonitor()
        startByteUsage()
        startMicMonitor()
        requestNotificationPermission()
        repairDNSIfNeeded()
        kryptikStatus = KryptikFeed.shared.status
        KryptikFeed.shared.onStatusChange = { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async { self.kryptikStatus = KryptikFeed.shared.status }
        }
        KryptikFeed.shared.start()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let info = XProtectStatus.current() else { return }
            DispatchQueue.main.async {
                self?.xprotectSummary = "v\(info.version) (\(info.lastUpdated))"
            }
        }

        rules.onAlert = { [weak self] alert in
            DispatchQueue.main.async {
                self?.pushAlert(alert)
            }
        }
    }

    /// Self-heal at launch: if STALKR crashed last time while the proxy was
    /// on, the Mac could be stuck pointed at 127.0.0.1 with nothing actually
    /// listening. Silently restore the real DNS rather than leave that.
    private func repairDNSIfNeeded() {
        NetworkDNSConfigurator.repairIfNeeded(helperBinaryName: helperBinaryName) { repaired in
            if repaired {
                DispatchQueue.main.async {
                    self.sendNotification(
                        title: "STALKR restored your DNS",
                        body: "It looked like domain-visibility mode didn't shut down cleanly last time — your normal DNS is back."
                    )
                }
            }
        }
    }

    /// Turns on real domain-name visibility: one admin prompt backs up the
    /// current DNS, points the Mac at STALKR's own proxy, and launches it as
    /// root so it can bind port 53. From then on, every DNS query's real
    /// domain (not the redacted `<private>` the system log shows) flows into
    /// `connections`, correlated against the existing pid-attribution stream.
    func enableDomainVisibility() {
        guard !domainVisibilityOn, !domainVisibilityBusy else { return }
        domainVisibilityBusy = true
        domainVisibilityError = nil

        guard let service = NetworkDNSConfigurator.primaryActiveService() else {
            domainVisibilityBusy = false
            domainVisibilityError = "Couldn't find an active network service."
            return
        }
        let upstream = NetworkDNSConfigurator.currentDNSServers(for: service)
        NetworkDNSConfigurator.backupCurrentConfig(service: service)

        guard let helperPath = Bundle.main.executableURL?
            .deletingLastPathComponent().appendingPathComponent(helperBinaryName).path else {
            domainVisibilityBusy = false
            domainVisibilityError = "Couldn't locate the proxy helper binary."
            return
        }

        NetworkDNSConfigurator.enableProxy(
            service: service, upstreamServers: upstream, helperPath: helperPath, logPath: proxyLogPath
        ) { [weak self] success, error in
            guard let self else { return }
            self.domainVisibilityBusy = false
            if success {
                self.domainVisibilityOn = true
                self.startProxyLogReader()
            } else {
                self.domainVisibilityError = error ?? "Couldn't enable domain visibility."
                NetworkDNSConfigurator.clearBackup()
            }
        }
    }

    func disableDomainVisibility() {
        guard domainVisibilityOn, !domainVisibilityBusy else { return }
        domainVisibilityBusy = true
        domainVisibilityError = nil

        let backup = NetworkDNSConfigurator.readBackup()
        let service = backup?.service ?? NetworkDNSConfigurator.primaryActiveService() ?? "Wi-Fi"
        let servers = backup?.servers ?? []

        NetworkDNSConfigurator.disableProxy(
            service: service, originalServers: servers, helperBinaryName: helperBinaryName
        ) { [weak self] success, error in
            guard let self else { return }
            self.domainVisibilityBusy = false
            if success {
                self.domainVisibilityOn = false
                self.proxyLogReader?.stop()
                self.proxyLogReader = nil
                NetworkDNSConfigurator.clearBackup()
            } else {
                self.domainVisibilityError = error ?? "Couldn't disable domain visibility."
            }
        }
    }

    private func startProxyLogReader() {
        let reader = DNSProxyLogReader(logPath: proxyLogPath)
        reader.onEntry = { [weak self] entry in
            self?.applyRealDomain(entry)
        }
        reader.start()
        proxyLogReader = reader
    }

    /// Matches a real (unredacted) domain from our own proxy against the
    /// nearest recent pid-attribution event from the existing DNS monitor —
    /// neither source alone has both the domain and the requesting app.
    private func applyRealDomain(_ entry: DNSProxyLogReader.Entry) {
        let window: TimeInterval = 0.75
        recentDNSAttribution.removeAll { entry.timestamp.timeIntervalSince($0.0) > 5 }

        let match = recentDNSAttribution
            .filter { abs($0.0.timeIntervalSince(entry.timestamp)) <= window }
            .min { abs($0.0.timeIntervalSince(entry.timestamp)) < abs($1.0.timeIntervalSince(entry.timestamp)) }

        recordConnection(processName: match?.1 ?? "Unknown app", host: entry.domain)
    }

    func stopAll() {
        networkMonitor.stop()
        dnsMonitor.stop()
        fileWatcher.stop()
        eslMonitor.stop()
        hardwareProbeMonitor.stop()
        byteMonitor.stop()
        networkStatus = .stopped
        dnsStatus = .stopped
        fileStatus = .stopped
        eslStatus = .stopped
    }

    /// Calls HostsBlocker for real: this triggers macOS's own administrator
    /// password/Touch ID prompt, and only flips `isBlocked` once that
    /// elevated /etc/hosts edit actually succeeds (or reverts it on failure).
    func toggleBlock(for connectionId: UUID) {
        guard let idx = connections.firstIndex(where: { $0.id == connectionId }) else { return }
        let record = connections[idx]
        blockErrorMessage = nil

        if record.isBlocked {
            HostsBlocker.unblock(host: record.host) { [weak self] success, error in
                guard let self, let i = self.connections.firstIndex(where: { $0.id == connectionId }) else { return }
                if success {
                    self.connections[i].isBlocked = false
                } else {
                    self.blockErrorMessage = error
                }
            }
        } else {
            HostsBlocker.block(host: record.host) { [weak self] success, error in
                guard let self, let i = self.connections.firstIndex(where: { $0.id == connectionId }) else { return }
                if success {
                    self.connections[i].isBlocked = true
                } else {
                    self.blockErrorMessage = error
                }
            }
        }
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

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func sendNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// Mic/camera usage can't be attributed to a specific process without
    /// exec-level visibility (the FDA-gated eslogger path) — the frontmost
    /// app at the moment of activation is a reasonable best-effort guess,
    /// surfaced honestly as a guess, not a certainty.
    private func likelyResponsibleApp() -> String {
        NSWorkspace.shared.frontmostApplication?.localizedName ?? "an unknown app"
    }

    // Apps the user trusts enough not to be bothered about — defaults to
    // Claude itself, since using voice with this very app is the most common
    // false-positive-feeling case. Persisted so it's remembered across launches.
    @Published var mutedMicApps: Set<String> = {
        if let saved = UserDefaults.standard.array(forKey: "stalkr.mutedMicApps") as? [String] {
            return Set(saved)
        }
        return ["Claude"]
    }() {
        didSet { UserDefaults.standard.set(Array(mutedMicApps), forKey: "stalkr.mutedMicApps") }
    }

    // Apps STALKR has already seen make an outbound connection at least once.
    // The same idea LuLu (Objective-See's firewall) uses: the moment is a
    // brand-new process's *first-ever* network connection, not every new
    // destination an already-known app visits (which would just be noise).
    private var knownConnectingApps: Set<String> = {
        if let saved = UserDefaults.standard.array(forKey: "stalkr.knownConnectingApps") as? [String] {
            return Set(saved)
        }
        return []
    }() {
        didSet { UserDefaults.standard.set(Array(knownConnectingApps), forKey: "stalkr.knownConnectingApps") }
    }

    func setMicAppMuted(_ app: String, muted: Bool) {
        if muted { mutedMicApps.insert(app) } else { mutedMicApps.remove(app) }
    }

    private var micDebounceWorkItem: DispatchWorkItem?

    private func startMicMonitor() {
        micMonitor.onMicActive = { [weak self] active in
            guard let self else { return }
            self.micDebounceWorkItem?.cancel()
            guard active != self.micActive else { return }

            // Rapid on/off flapping (common with short voice utterances)
            // otherwise produces a duplicate alert per flicker — only act
            // once the new state has actually held for a moment.
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.micActive = active
                guard active else { return }

                let guessedApp = self.likelyResponsibleApp()
                guard !self.mutedMicApps.contains(guessedApp) else { return }

                self.sendNotification(
                    title: "Microphone turned on",
                    body: "Likely by \(guessedApp) — verify if this wasn't something you started."
                )
                self.pushAlert(SentinelAlert(
                    timestamp: Date(),
                    title: "Microphone activated",
                    detail: "Best-effort attribution: \(guessedApp)",
                    severity: .warning,
                    processName: guessedApp
                ))
            }
            self.micDebounceWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
        }
        micMonitor.start()
    }

    func clearAlerts() {
        alerts.removeAll()
    }

    private func startByteUsage() {
        byteMonitor.onSample = { [weak self] samples in
            DispatchQueue.main.async {
                guard let self else { return }
                for sample in samples {
                    self.applyByteSample(sample)
                }
                self.recordDailyTotalAfterSample()
            }
        }
        byteMonitor.start()
    }

    private func applyByteSample(_ sample: ByteUsageMonitor.Sample) {
        // nettop (this sample) and lsof (recordConnection, below) can each
        // truncate or spell the same process's name differently, which used
        // to split one real process into two sender rows — one with byte
        // totals, one with the actual connections, so selecting either
        // looked broken. Prefer whatever lsof has already resolved for this
        // exact pid so both paths agree on one name.
        let name = processNameCache[sample.pid] ?? sample.processName
        if let idx = senderIndex[name] {
            senders[idx].bytesSent = sample.bytesOut
            senders[idx].bytesReceived = sample.bytesIn
        } else {
            var summary = SenderSummary(processName: name)
            summary.bytesSent = sample.bytesOut
            summary.bytesReceived = sample.bytesIn
            senderIndex[name] = senders.count
            senders.append(summary)
        }
    }

    /// nettop reports one line per process; this is called once per full
    /// sample round (see ByteUsageMonitor), so summing the just-applied
    /// senders array gives this moment's true combined system total.
    private func recordDailyTotalAfterSample() {
        let total = senders.reduce(Int64(0)) { $0 + $1.bytesSent + $1.bytesReceived }
        dailyUsage.recordRawTotal(total)
    }

    private let launchTime = Date()

    private func recordConnection(processName: String, host: String) {
        let trackerCompany = TrackerDatabase.lookup(domain: host)
        let threatMatch = KryptikFeed.shared.match(host: host)
        let key = "\(processName)|\(host)"

        // First 20s after launch is a silent grace window: everything already
        // running gets "seen" without alerting, so the very first launch
        // doesn't fire an alert for every app already connected. After that,
        // a process connecting for the very first time gets flagged — the
        // moment freshly-installed software (or malware) first phones home.
        if !knownConnectingApps.contains(processName) {
            if Date().timeIntervalSince(launchTime) > 20 {
                sendNotification(
                    title: "New app is connecting to the internet",
                    body: "\(processName) just made its first network connection (to \(host))."
                )
                pushAlert(SentinelAlert(
                    timestamp: Date(),
                    title: "First-time network connection",
                    detail: "\(processName) → \(host)",
                    severity: .warning,
                    processName: processName,
                    fullDetail: "\(processName) has never been seen connecting to anything before this. First destination: \(host)."
                ))
            }
            knownConnectingApps.insert(processName)
        }

        if let idx = connectionIndex[key] {
            connections[idx].connectionCount += 1
            connections[idx].lastSeen = Date()
        } else {
            let record = ConnectionRecord(
                host: host,
                processName: processName,
                trackerCompany: trackerCompany,
                threatBand: threatMatch?.band,
                threatSources: threatMatch?.sources ?? []
            )
            connectionIndex[key] = connections.count
            connections.append(record)

            if let threatMatch {
                let sourceList = threatMatch.sources.joined(separator: ", ")
                sendNotification(
                    title: "Known malicious connection",
                    body: "\(processName) connected to \(host) — reported by \(sourceList)."
                )
                pushAlert(SentinelAlert(
                    timestamp: Date(),
                    title: "Known malicious host contacted",
                    detail: "\(processName) → \(host) (\(threatMatch.band))",
                    severity: .critical,
                    processName: processName,
                    fullDetail: "\(processName) → \(host) (\(threatMatch.band), score \(threatMatch.score)/100, sources: \(sourceList))"
                ))
            }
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
        // The "new module dropped into an app bundle" pattern (the exact
        // shape of the Umber Finch incident) doesn't actually need
        // eslogger/root/Full Disk Access to catch — it's just a file
        // CREATED under an already-installed .app's Frameworks/PlugIns/
        // XPCServices folder, which this same FSEvents watcher on
        // /Applications already sees for free. Checking for that pattern
        // here instead of needing exec-level visibility.
        let bundleMarkers = [".app/Contents/Frameworks", ".app/Contents/PlugIns", ".app/Contents/XPCServices"]
        fileWatcher.onEvent = { [weak self] event in
            DispatchQueue.main.async {
                guard let self else { return }
                self.pushCapped(&self.fileEvents, event)
                guard event.changeType == "created", bundleMarkers.contains(where: { event.path.contains($0) }) else { return }
                let appName = Self.appBundleName(in: event.path) ?? "An installed app"
                self.sendNotification(
                    title: "New file added inside an installed app",
                    body: "\(appName) gained a new file post-install — worth a look if you didn't just update it."
                )
                self.pushAlert(SentinelAlert(
                    timestamp: Date(),
                    title: "New module dropped into app bundle",
                    detail: "\(appName)",
                    severity: .critical,
                    processName: appName,
                    fullDetail: "\(event.path) — a new file appeared post-install, the exact pattern that hid the undisclosed Umber Finch scanner inside Claude Desktop."
                ))
            }
        }
        fileWatcher.start(paths: paths)
        fileStatus = .running
    }

    private static func appBundleName(in path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        let upToApp = path[path.startIndex..<range.lowerBound]
        return (String(upToApp) as NSString).lastPathComponent
    }

    private func startPersistenceWatcher() {
        let home = NSHomeDirectory()
        let paths = [
            "\(home)/Library/LaunchAgents",
            "/Library/LaunchAgents",
            "/Library/LaunchDaemons"
        ]
        persistenceWatcher.onEvent = { [weak self] event in
            guard let self, event.changeType == "created" || event.changeType == "renamed" else { return }
            DispatchQueue.main.async {
                let fileName = (event.path as NSString).lastPathComponent
                self.sendNotification(
                    title: "New startup item",
                    body: "\(fileName) was just added to \(event.path.contains(home) ? "your" : "the system's") auto-start locations."
                )
                self.pushAlert(SentinelAlert(
                    timestamp: Date(),
                    title: "New startup item registered",
                    detail: fileName,
                    severity: .critical,
                    processName: fileName,
                    fullDetail: "\(event.path) — software that adds itself here runs automatically every login or boot. Review it in Finder before trusting it."
                ))
            }
        }
        persistenceWatcher.start(paths: paths)
    }

    private func startDownloadsScanner() {
        downloadsScanner.onMatch = { [weak self] path, hash, band, sources in
            guard let self else { return }
            let fileName = (path as NSString).lastPathComponent
            DispatchQueue.main.async {
                self.sendNotification(
                    title: "Downloaded file matches known malware",
                    body: "\(fileName) matches a confirmed-malware hash (\(band))."
                )
                self.pushAlert(SentinelAlert(
                    timestamp: Date(),
                    title: "Downloaded file matches known malware",
                    detail: "\(fileName) (\(band))",
                    severity: .critical,
                    processName: fileName,
                    fullDetail: "\(path)\nSHA-256: \(hash)\nReported by: \(sources.joined(separator: ", "))"
                ))
            }
        }
        downloadsScanner.start()
    }

    // mDNSResponder on this machine produces ~15 events/second continuously
    // (verified live, independent of this app) — dispatching each one to the
    // main thread individually was the real cause of sustained high CPU/fan
    // noise, by forcing that many SwiftUI updates a second. Buffer off the
    // main thread and flush in small batches instead.
    private var pendingDNSEvents: [DNSEvent] = []
    private var dnsFlushTimer: DispatchSourceTimer?

    private func startDNS() {
        dnsMonitor.onEvent = { [weak self] event in
            guard let self else { return }
            self.dnsQueue.async {
                self.pendingDNSEvents.append(event)
            }
        }
        dnsMonitor.start()
        dnsStatus = .running

        let timer = DispatchSource.makeTimerSource(queue: dnsQueue)
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25)
        timer.setEventHandler { [weak self] in self?.flushPendingDNSEvents() }
        timer.resume()
        dnsFlushTimer = timer
    }

    private let dnsQueue = DispatchQueue(label: "stalkr.dns.buffer")

    private func flushPendingDNSEvents() {
        guard !pendingDNSEvents.isEmpty else { return }
        let batch = pendingDNSEvents
        pendingDNSEvents.removeAll(keepingCapacity: true)

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for event in batch {
                self.pushCapped(&self.dnsEvents, event)
                // Domain names (not raw IPs) are what the tracker lookup needs,
                // and what's shown to the user, so resolved lookups feed the
                // same connection table network events do.
                if event.domain != "<private>", let name = event.requestingProcessName {
                    self.recordConnection(processName: name, host: event.domain)
                }
                // Even when the domain itself is redacted, the pid/app
                // attribution is real — keep it around briefly so the DNS
                // proxy's unredacted domains can be matched against it.
                if let name = event.requestingProcessName {
                    self.recentDNSAttribution.append((event.timestamp, name))
                }
            }
            // Always prune regardless of whether the proxy correlation path
            // runs — previously this array only shrank inside
            // applyRealDomain(), so with the proxy off it grew forever.
            let cutoff = Date().addingTimeInterval(-5)
            self.recentDNSAttribution.removeAll { $0.0 < cutoff }
        }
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

    private func startHardwareProbeMonitor() {
        hardwareProbeMonitor.onThreshold = { [weak self] hit in
            DispatchQueue.main.async {
                guard let self else { return }
                self.sendNotification(
                    title: "Possible hardware fingerprinting",
                    body: "\(hit.parentName) has repeatedly queried hardware/device info."
                )
                self.pushAlert(SentinelAlert(
                    timestamp: Date(),
                    title: "Possible hardware fingerprinting",
                    detail: hit.parentName,
                    severity: .warning,
                    processName: hit.parentName,
                    fullDetail: "\(hit.parentName) (pid \(hit.parentPid)) has had \(hit.count)+ ioreg/system_profiler queries running — matches the pattern seen in the Umber Finch incident."
                ))
            }
        }
        hardwareProbeMonitor.start()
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
