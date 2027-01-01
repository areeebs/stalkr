import Foundation

/// Polls `lsof -i -P -n` every 2 seconds to find active outbound TCP connections
/// tied to a PID. No continuous-watch mode exists for lsof, hence polling
/// instead of streaming (this is the source of the ~1-2s detection delay).
public final class NetworkMonitor {
    public init() {}
    private var timer: Timer?
    public var onEvent: ((NetworkEvent) -> Void)?
    private var seenKeys: Set<String> = []

    public func start(interval: TimeInterval = 2.0) {
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.poll()
        }
        timer?.tolerance = 0.5
        poll()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func poll() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        task.arguments = ["-i", "-P", "-n"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe() // discard stderr (permission-denied lines for other users' procs)

        do {
            try task.run()
        } catch {
            print("[NetworkMonitor] failed to launch lsof: \(error)")
            return
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()

        guard let output = String(data: data, encoding: .utf8) else { return }
        for line in output.split(separator: "\n").dropFirst() {
            if let event = parseLine(String(line)) {
                let key = "\(event.pid)-\(event.remoteAddress)-\(event.remotePort)"
                if !seenKeys.contains(key) {
                    seenKeys.insert(key)
                    onEvent?(event)
                }
            }
        }
    }

    /// lsof's column layout isn't fixed-width reliably across macOS versions, so
    /// this reads from the END of the line (NAME is always last) instead of
    /// trusting column indices. Only captures active outbound (`->`) connections,
    /// skips listening sockets.
    private func parseLine(_ line: String) -> NetworkEvent? {
        let fields = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard fields.count >= 9 else { return nil }

        let processName = fields[0]
        guard let pid = Int32(fields[1]) else { return nil }
        let name = fields.last!

        guard name.contains("->") else { return nil } // skip LISTEN sockets
        let parts = name.split(separator: ">", maxSplits: 1).last.map(String.init) ?? ""
        let remotePart = parts.hasPrefix("-") ? String(parts.dropFirst()) : parts
        guard let lastColon = remotePart.range(of: ":", options: .backwards) else { return nil }

        let address = String(remotePart[remotePart.startIndex..<lastColon.lowerBound])
        let portString = String(remotePart[lastColon.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "()  ESTABLISHED".replacingOccurrences(of: " ", with: "")))
        let cleanPort = portString.prefix(while: { $0.isNumber })
        guard let port = Int(cleanPort) else { return nil }

        return NetworkEvent(timestamp: Date(), pid: pid, processName: processName, remoteAddress: address, remotePort: port)
    }
}
