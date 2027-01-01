import Foundation

/// Tails the JSON-lines log the root-privileged StalkrDNSHelper writes (it's
/// a separate process we launched elevated, so we read its output via a
/// shared file rather than a pipe). Each line is {"timestamp", "domain"} —
/// the real, unredacted domain the Mac is actually resolving.
public final class DNSProxyLogReader {
    public struct Entry {
        public let timestamp: Date
        public let domain: String
    }

    public var onEntry: ((Entry) -> Void)?

    private var timer: DispatchSourceTimer?
    private var offset: UInt64 = 0
    private let logPath: String
    private let formatter = ISO8601DateFormatter()

    public init(logPath: String) {
        self.logPath = logPath
    }

    public func start() {
        if !FileManager.default.fileExists(atPath: logPath) {
            FileManager.default.createFile(atPath: logPath, contents: nil)
        }
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + 1, repeating: 1.0)
        timer.setEventHandler { [weak self] in self?.poll() }
        timer.resume()
        self.timer = timer
    }

    public func stop() {
        timer?.cancel()
        timer = nil
    }

    private func poll() {
        guard let handle = FileHandle(forReadingAtPath: logPath) else { return }
        defer { try? handle.close() }
        handle.seek(toFileOffset: offset)
        let data = handle.readDataToEndOfFile()
        guard !data.isEmpty else { return }
        offset += UInt64(data.count)

        guard let text = String(data: data, encoding: .utf8) else { return }
        for line in text.split(separator: "\n") {
            guard let lineData = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: String],
                  let domain = json["domain"],
                  let timestampString = json["timestamp"],
                  let timestamp = formatter.date(from: timestampString) else { continue }
            let entry = Entry(timestamp: timestamp, domain: domain)
            DispatchQueue.main.async { [weak self] in self?.onEntry?(entry) }
        }
    }
}
