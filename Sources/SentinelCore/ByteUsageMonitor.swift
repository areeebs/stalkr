import Foundation

/// Polls `nettop` for real, per-process cumulative network byte counters.
/// No sudo/FDA required — verified live: `nettop -x -P -L 1 -J bytes_in,bytes_out`
/// prints CSV rows like `Google Chrome H.85740,52438513,872621,`.
/// IMPORTANT, found by live testing: lowercase `-l 1` and uppercase `-L 1`
/// are NOT interchangeable — `-l` prints whitespace-padded human-readable
/// columns (not CSV), while `-L` prints true comma-separated output our
/// parser expects. Using the wrong one silently parses nothing. Both exit
/// after one sample at ~0% CPU, so `-L 1` keeps the earlier CPU fix intact.
///
/// IMPORTANT, found by live measurement: `nettop`'s continuous/logging mode
/// (`-L 0 -s N`, kept running as a persistent process) does NOT sleep
/// between prints — it does continuous deep connection monitoring the whole
/// time it's alive, measured at ~125% CPU sustained, independent of any bug
/// in this wrapper. macOS itself flagged the app as "Using Significant
/// Energy" as a direct result. One-shot mode (`-l 1`, exits after a single
/// sample) measured at ~0% CPU for the same data. So this monitor spawns a
/// fresh short-lived nettop process on a timer instead of keeping one alive.
///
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

    private var timer: DispatchSourceTimer?
    private var currentTask: Process?
    public var onSample: (([Sample]) -> Void)?
    public var onError: ((String) -> Void)?

    public init() {}

    public func start(intervalSeconds: Int = 15) {
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now(), repeating: .seconds(intervalSeconds))
        timer.setEventHandler { [weak self] in self?.runOneShot() }
        timer.resume()
        self.timer = timer
    }

    public func stop() {
        timer?.cancel()
        timer = nil
        currentTask?.terminate()
        currentTask = nil
    }

    private func runOneShot() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        task.arguments = ["-x", "-P", "-L", "1", "-J", "bytes_in,bytes_out"]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        currentTask = task

        do {
            try task.run()
        } catch {
            onError?("Failed to launch nettop: \(error.localizedDescription)")
            return
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        currentTask = nil

        guard let text = String(data: data, encoding: .utf8) else { return }
        parse(text)
    }

    private func parse(_ text: String) {
        var samples: [Sample] = []
        for line in text.split(separator: "\n") {
            guard !line.hasPrefix(",bytes_in"), !line.contains("bytes_in") else { continue }
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 3 else { continue }

            let nameAndPid = fields[0].trimmingCharacters(in: .whitespaces)
            guard let dotIndex = nameAndPid.lastIndex(of: ".") else { continue }
            let name = String(nameAndPid[nameAndPid.startIndex..<dotIndex])
            guard let pid = Int32(nameAndPid[nameAndPid.index(after: dotIndex)...]) else { continue }
            guard let bytesIn = Int64(fields[1].trimmingCharacters(in: .whitespaces)),
                  let bytesOut = Int64(fields[2].trimmingCharacters(in: .whitespaces)) else { continue }

            samples.append(Sample(processName: name, pid: pid, bytesIn: bytesIn, bytesOut: bytesOut))
        }

        if !samples.isEmpty {
            onSample?(samples)
        }
    }
}
