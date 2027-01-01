import Foundation

/// Streams `log stream --style ndjson` and extracts mDNSResponder DNS query
/// log lines. Requires `sudo log config --mode "private_data:on"` beforehand,
/// otherwise queried domains show as <private>.
public final class DNSMonitor {
    public init() {}
    private var task: Process?
    private var buffer: String = ""
    public var onEvent: ((DNSEvent) -> Void)?

    public func start() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        task.arguments = ["stream", "--style", "ndjson", "--predicate", "process == \"mDNSResponder\""]
        let pipe = Pipe()
        task.standardOutput = pipe

        // Same EOF-busy-loop hazard fixed in ESLoggerMonitor: if the handler
        // isn't torn down once the pipe is empty/closed, Foundation re-calls
        // it immediately forever. `log stream` normally stays alive, but
        // this guards against it exiting unexpectedly too.
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            guard let chunk = String(data: data, encoding: .utf8) else { return }
            self?.handle(chunk: chunk)
        }

        do {
            try task.run()
            self.task = task
        } catch {
            print("[DNSMonitor] failed to launch log stream: \(error)")
        }
    }

    public func stop() {
        task?.terminate()
        task = nil
    }

    /// ndjson lines can split mid-read across Pipe reads, so buffer until a
    /// full newline-terminated line is available before parsing as JSON.
    private func handle(chunk: String) {
        buffer += chunk
        while let newlineIndex = buffer.firstIndex(of: "\n") {
            let line = String(buffer[buffer.startIndex..<newlineIndex])
            buffer.removeSubrange(buffer.startIndex...newlineIndex)
            guard !line.isEmpty else { continue }
            parseLine(line)
        }
    }

    /// VERIFIED against a live `log stream` run on this machine (2027-01-01,
    /// macOS 27.3). Real lines look like:
    ///   "[R549487] getaddrinfo start -- ... hostname: <private> <dn:/IT2Yw> ...
    ///    client pid: 86982 (Betternet VPN)"
    /// Two things the original design got wrong, now fixed:
    /// 1. The domain itself is redacted as "<private>" by default — it only
    ///    shows real text after `sudo log config --mode "private_data:on"`
    ///    is run (a one-time, user-initiated step; not something this code
    ///    can do itself without the user's own sudo password).
    /// 2. The original regex matched the wrong word ("for question") because
    ///    it didn't account for the <private> token. Fixed below.
    /// The genuinely useful field this format gives for free, regardless of
    /// the privacy setting, is "client pid: N (AppName)" — which ties the
    /// DNS lookup to a requesting app/PID directly, without needing the
    /// domain to be unredacted at all.
    private func parseLine(_ line: String) {
        guard let data = line.data(using: .utf8) else { return }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        guard let message = json["eventMessage"] as? String else { return }

        var domain: String?
        if let range = message.range(of: #"hostname:\s+(\S+)"#, options: .regularExpression) {
            let raw = String(message[range]).replacingOccurrences(of: "hostname: ", with: "")
            domain = raw
        } else if let range = message.range(of: #"Question for\s+(\S+)"#, options: .regularExpression) {
            domain = String(message[range]).replacingOccurrences(of: "Question for ", with: "")
        }

        var pid: Int32?
        var procName: String?
        if let range = message.range(of: #"client pid:\s+(\d+)\s+\(([^)]+)\)"#, options: .regularExpression) {
            let match = String(message[range])
            if let pidRange = match.range(of: #"\d+"#, options: .regularExpression) {
                pid = Int32(match[pidRange])
            }
            if let nameRange = match.range(of: #"\(([^)]+)\)"#, options: .regularExpression) {
                procName = String(match[nameRange]).trimmingCharacters(in: CharacterSet(charactersIn: "()"))
            }
        }

        guard let finalDomain = domain else { return }
        onEvent?(DNSEvent(
            timestamp: Date(),
            domain: finalDomain,
            requestingProcessName: procName,
            requestingPid: pid,
            rawMessage: message
        ))
    }
}
