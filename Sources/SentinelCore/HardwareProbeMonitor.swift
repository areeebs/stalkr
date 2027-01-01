import Foundation

/// A no-permission substitute for the real exec-level hardware-fingerprinting
/// rule, which needs eslogger (root + Full Disk Access). This instead polls
/// `ps`, which needs no special permission at all for the user's own
/// processes, and counts how many times each parent process currently has
/// an `ioreg` or `system_profiler` child running.
///
/// Honest limitation, unlike the eslogger version: this only sees a process
/// that is ALIVE at the moment of a poll. A script that launches and exits
/// `ioreg` in a fraction of a second, faster than the poll interval, can be
/// missed entirely between polls. This catches a sustained or slow pattern,
/// not a fast burst — still strictly better than the dead code it replaces,
/// but not equivalent to it.
public final class HardwareProbeMonitor {
    public struct Hit {
        public let parentPid: Int32
        public let parentName: String
        public let count: Int
    }

    public init() {}
    private var timer: Timer?
    private var countsByParent: [Int32: (name: String, count: Int)] = [:]
    private var seenProbePids: Set<Int32> = []
    public var onThreshold: ((Hit) -> Void)?
    private let threshold = 5

    public func start(interval: TimeInterval = 2.0) {
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func poll() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-axo", "pid=,ppid=,comm="]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()

        guard (try? task.run()) != nil else { return }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return }

        var parentNames: [Int32: String] = [:]
        var probePids: [(pid: Int32, ppid: Int32)] = []

        for line in output.split(separator: "\n") {
            let fields = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
            guard fields.count >= 3, let pid = Int32(fields[0]), let ppid = Int32(fields[1]) else { continue }
            let comm = (fields[2] as NSString).lastPathComponent
            parentNames[pid] = comm
            if comm == "ioreg" || comm == "system_profiler" {
                probePids.append((pid, ppid))
            }
        }

        // Dedup against the SAME process still being alive at the next poll
        // (it would otherwise get counted again every tick it survives,
        // inflating the count without a real new invocation happening).
        var stillAlive: Set<Int32> = []
        for (pid, ppid) in probePids {
            stillAlive.insert(pid)
            guard !seenProbePids.contains(pid) else { continue }
            let parentName = parentNames[ppid] ?? "pid \(ppid)"
            var entry = countsByParent[ppid] ?? (name: parentName, count: 0)
            entry.count += 1
            countsByParent[ppid] = entry
            if entry.count == threshold {
                onThreshold?(Hit(parentPid: ppid, parentName: parentName, count: entry.count))
            }
        }
        seenProbePids = stillAlive
    }
}
