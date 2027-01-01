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
        // +c0 disables lsof's default COMMAND-column truncation (otherwise
        // "Google Chrome Helper (Renderer)" gets cut to a handful of chars) —
        // without it, the name here could silently stop matching the
        // untruncated name nettop reports for the same process in
        // ByteUsageMonitor, splitting one real process into two sender rows.
        task.arguments = ["-i", "-P", "-n", "+c0"]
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

        // +c0 (unlimited COMMAND width) makes lsof escape any space inside a
        // process name as the literal text "\x20" instead of a real space,
        // to keep the name from being misread as a field separator — undo
        // that here rather than showing "Google\x20Chrome\x20Helper".
        let processName = Self.unescapeLsofName(fields[0])
        guard let pid = Int32(fields[1]) else { return nil }

        // Any TCP socket with a known state (ESTABLISHED, SYN_SENT, CLOSE_WAIT,
        // etc.) gets that state printed as its OWN trailing field, e.g.
        // "...443 (ESTABLISHED)" — two fields, not one. Only UDP sockets (which
        // have no TCP state) leave the address pair as the true last field.
        // Grabbing fields.last unconditionally silently dropped every TCP
        // connection here (it contains no "->"), which was most of them —
        // found by testing a real, deliberately-made TCP connection that
        // never showed up anywhere in the app despite lsof clearly seeing it.
        let isStateSuffix = fields.last!.hasPrefix("(") && fields.last!.hasSuffix(")")
        let name = isStateSuffix ? fields[fields.count - 2] : fields.last!

        guard name.contains("->") else { return nil } // skip LISTEN sockets
        let parts = name.split(separator: ">", maxSplits: 1).last.map(String.init) ?? ""
        let remotePart = parts.hasPrefix("-") ? String(parts.dropFirst()) : parts
        guard let lastColon = remotePart.range(of: ":", options: .backwards) else { return nil }

        let address = String(remotePart[remotePart.startIndex..<lastColon.lowerBound])
        let cleanPort = remotePart[lastColon.upperBound...].prefix(while: { $0.isNumber })
        guard let port = Int(cleanPort) else { return nil }

        return NetworkEvent(timestamp: Date(), pid: pid, processName: processName, remoteAddress: address, remotePort: port)
    }

    private static func unescapeLsofName(_ s: String) -> String {
        guard s.contains("\\x") else { return s }
        var result = ""
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            if chars[i] == "\\", i + 3 < chars.count, chars[i + 1] == "x",
               let byte = UInt8(String(chars[i + 2...i + 3]), radix: 16) {
                result.append(Character(UnicodeScalar(byte)))
                i += 4
            } else {
                result.append(chars[i])
                i += 1
            }
        }
        return result
    }
}
