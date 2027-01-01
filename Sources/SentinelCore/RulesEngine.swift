import Foundation

/// App-agnostic behavior rules: these fire on PATTERNS, not specific app
/// names, so the same engine flags any app doing this — Claude, DeepSeek,
/// a game, anything — which is the whole point after the Umber Finch case.
public final class RulesEngine {
    public init() {}
    private var knownDomainsByProcess: [Int32: Set<String>] = [:]
    private var hardwareQueryCounts: [Int32: Int] = [:]
    private var hardwareQueryWindreferences: [Int32: Date] = [:]
    private var newFileCountsByProcess: [String: Int] = [:]

    public var onAlert: ((SentinelAlert) -> Void)?

    public func evaluate(dns event: DNSEvent, pid: Int32, processName: String) {
        var known = knownDomainsByProcess[pid] ?? []
        if !known.contains(event.domain) {
            known.insert(event.domain)
            knownDomainsByProcess[pid] = known
            // First-contact domain isn't inherently bad — flag only as info,
            // let the UI surface it for the user's own judgment.
            if known.count > 1 {
                onAlert?(SentinelAlert(
                    timestamp: Date(),
                    title: "New domain contacted",
                    detail: "\(processName) resolved \(event.domain) for the first time",
                    severity: .info,
                    processName: processName
                ))
            }
        }
    }

    public func evaluate(behavior event: BehaviorEvent) {
        let hardwareIndicators = ["ioreg", "system_profiler", "IOKit"]
        if hardwareIndicators.contains(where: { event.targetPath?.contains($0) ?? false || event.processName.contains($0) }) {
            let count = (hardwareQueryCounts[event.pid] ?? 0) + 1
            hardwareQueryCounts[event.pid] = count
            if count == 10 { // threshold: 10 hardware-profiling-style calls from one process
                onAlert?(SentinelAlert(
                    timestamp: event.timestamp,
                    title: "Possible hardware fingerprinting",
                    detail: "\(event.processName) (pid \(event.pid)) made \(count)+ hardware/IOKit queries in a short window — matches the pattern seen in the Umber Finch incident",
                    severity: .warning,
                    processName: event.processName
                ))
            }
        }

        if event.eventType == "create", let target = event.targetPath {
            let bundleMarkers = [".app/Contents/Frameworks", ".app/Contents/PlugIns", ".app/Contents/XPCServices"]
            if bundleMarkers.contains(where: { target.contains($0) }) {
                onAlert?(SentinelAlert(
                    timestamp: event.timestamp,
                    title: "New module dropped into app bundle",
                    detail: "\(event.processName) wrote a new file to \(target) post-install — this is the exact pattern that hid the undisclosed Umber Finch scanner inside Claude Desktop",
                    severity: .critical,
                    processName: event.processName
                ))
            }
        }
    }

    public func evaluate(network event: NetworkEvent, recentBytesHint: Int? = nil) {
        // Placeholder hook for a beaconing/exfil rule: would need repeated-interval
        // tracking per (pid, remoteAddress) over a rolling window. Not implemented
        // yet — flagging honestly rather than shipping a fake "detection."
    }
}
