import Foundation

/// Polls `nettop` for real, per-process cumulative network byte counters.
/// No sudo/FDA required — verified live: `nettop -x -P -L 1 -J bytes_in,bytes_out`
/// prints CSV rows like `Google Chrome H.85740,52438513,872621,`.
/// Note: these are lifetime-since-process-launch counters, not calendar-day
/// totals — there is no persistent "today" boundary without on-disk storage,
/// which this monitor does not yet do.
public final class ByteUsageMonitor {
    public struct Sample {
        public let processName: String
        public let pid: Int32
        public let bytesIn: Int64
        public let bytesOut: Int64
    }

    private var process: Process?
    private var buffer = ""
    public var onSample: (([Sample]) -> Void)?
    public var onError: ((String) -> Void)?

    public init() {}

    public func start(intervalSeconds: Int = 3) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        task.arguments = ["-x", "-P", "-L", "0", "-s", String(intervalSeconds), "-J", "bytes_in,bytes_out"]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            guard let self else { return }
            let data = handle.availableData
            guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
            self.buffer += chunk
            self.flushCompleteBlock()
        }

        do {
            try task.run()
            self.process = task
        } catch {
            onError?("Failed to launch nettop: \(error.localizedDescription)")
        }
    }

    /// nettop's -L (logging) mode re-prints a full CSV header+rows block each
    /// interval; a header line (starts with ",bytes_in") marks a new block,
    /// so treat it as the boundary to parse and clear the buffer.
    private func flushCompleteBlock() {
        let lines = buffer.components(separatedBy: "\n")
        guard lines.count > 1 else { return }

        var samples: [Sample] = []
        for line in lines {
            guard !line.isEmpty, !line.hasPrefix(",bytes_in") else { continue }
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 3 else { continue }

            let nameAndPid = fields[0]
            guard let dotIndex = nameAndPid.lastIndex(of: ".") else { continue }
            let name = String(nameAndPid[nameAndPid.startIndex..<dotIndex])
            guard let pid = Int32(nameAndPid[nameAndPid.index(after: dotIndex)...]) else { continue }
            guard let bytesIn = Int64(fields[1]), let bytesOut = Int64(fields[2]) else { continue }

            samples.append(Sample(processName: name, pid: pid, bytesIn: bytesIn, bytesOut: bytesOut))
        }

        if !samples.isEmpty {
            onSample?(samples)
        }
        buffer = ""
    }

    public func stop() {
        process?.terminate()
        process = nil
    }
}
