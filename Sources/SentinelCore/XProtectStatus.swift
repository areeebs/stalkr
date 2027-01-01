import Foundation

/// Reads the version of Apple's own built-in malware scanner (XProtect),
/// already running system-wide on every Mac for free. We don't replace it —
/// we just surface that it's there and current, since STALKR has no
/// signature-based scanner of its own.
public enum XProtectStatus {
    public struct Info {
        public let version: String
        public let lastUpdated: String
    }

    public static func current() -> Info? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        task.arguments = ["SPInstallHistoryDataType"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()

        guard (try? task.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return nil }

        // Find the most recent "XProtectPayloads:" block (the signature
        // engine itself, distinct from its config/cloudkit-update siblings)
        // and read the version + date printed right above/below it.
        let lines = output.components(separatedBy: "\n")
        for (i, line) in lines.enumerated() where line.trimmingCharacters(in: .whitespaces) == "XProtectPayloads:" {
            var version = "unknown"
            var date = "unknown"
            for j in (i + 1)...(min(i + 4, lines.count - 1)) {
                let l = lines[j].trimmingCharacters(in: .whitespaces)
                if l.hasPrefix("Version:") { version = l.replacingOccurrences(of: "Version: ", with: "") }
            }
            // The install date is on the line above the block's own name in this output.
            if i > 0 {
                let above = lines[i - 1].trimmingCharacters(in: .whitespaces)
                if above.hasSuffix(":") == false, !above.isEmpty { date = above }
            }
            return Info(version: version, lastUpdated: date)
        }
        return nil
    }
}
