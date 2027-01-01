import Foundation

/// Wraps Apple's pre-signed `eslogger` CLI (free, no Endpoint Security
/// entitlement needed) to get real exec/create/open behavior events.
/// Requires root (sudo) + Full Disk Access, both free/user-granted.
/// Apple does not guarantee eslogger's JSON schema is stable across macOS
/// releases, so field extraction below is defensive (optional chaining,
/// silently skips lines it can't parse) rather than assuming a fixed shape.
public final class ESLoggerMonitor {
    public init() {}
    private var task: Process?
    private var buffer: String = ""
    public var onEvent: ((BehaviorEvent) -> Void)?
    public var onError: ((String) -> Void)?

    public func start(eventTypes: [String] = ["exec", "create", "open"]) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/eslogger")
        task.arguments = eventTypes

        let outPipe = Pipe()
        let errPipe = Pipe()
        task.standardOutput = outPipe
        task.standardError = errPipe

        // CRITICAL: empty data from `availableData` means the pipe hit EOF
        // (the subprocess exited) — if the handler isn't torn down here,
        // Foundation calls it again immediately, forever, in a tight loop
        // (confirmed by profiling: ~100% CPU sustained on this one thread).
        // eslogger exits the instant it starts without root, so this fired
        // continuously from the moment the app launched.
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            guard let chunk = String(data: data, encoding: .utf8) else { return }
            self?.handle(chunk: chunk)
        }

        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            guard let msg = String(data: data, encoding: .utf8) else { return }
            self?.onError?(msg)
        }

        do {
            try task.run()
            self.task = task
        } catch {
            onError?("Failed to launch eslogger: \(error.localizedDescription). " +
                     "This must run as root (sudo) with Full Disk Access granted to the terminal/app.")
        }
    }

    public func stop() {
        task?.terminate()
        task = nil
    }

    private func handle(chunk: String) {
        buffer += chunk
        while let newlineIndex = buffer.firstIndex(of: "\n") {
            let line = String(buffer[buffer.startIndex..<newlineIndex])
            buffer.removeSubrange(buffer.startIndex...newlineIndex)
            guard !line.isEmpty else { continue }
            parseLine(line)
        }
    }

    private func parseLine(_ line: String) {
        guard let data = line.data(using: .utf8) else { return }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

        guard let event = json["event"] as? [String: Any] else { return }
        let eventType = event.keys.first ?? "unknown"
        guard let eventBody = event[eventType] as? [String: Any] else { return }

        guard let process = eventBody["process"] as? [String: Any] ?? (json["process"] as? [String: Any]) else { return }
        guard let executable = process["executable"] as? [String: Any] else { return }
        guard let procPath = executable["path"] as? String else { return }
        let pid = (process["audit_token"] as? [String: Any])?["pid"] as? Int32 ?? 0

        let targetPath = ((eventBody["target"] as? [String: Any])?["path"] as? String)

        onEvent?(BehaviorEvent(
            timestamp: Date(),
            eventType: eventType,
            processName: (procPath as NSString).lastPathComponent,
            pid: pid,
            targetPath: targetPath
        ))
    }
}
