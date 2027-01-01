import Foundation

/// Persists real day-by-day byte totals to disk, so "Today" / "Yesterday" /
/// "All time" survive app restarts — nettop's own counters reset whenever a
/// process restarts, so this tracks deltas between samples itself rather
/// than trusting nettop's raw cumulative number across time.
public final class DailyUsageStore {
    private let fileURL: URL
    private var dayTotals: [String: Int64] = [:]  // "yyyy-MM-dd" -> bytes
    private var lastRawTotal: Int64 = 0
    private var hasBaseline = false

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = .current
        return f
    }()

    public init(appSupportSubpath: String = "STALKR/daily-usage.json") {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        fileURL = base.appendingPathComponent(appSupportSubpath)
        load()
    }

    /// Feed the current combined raw total (sum of all processes' bytesIn+bytesOut
    /// from the latest nettop sample). Clamps negative jumps (a process restart
    /// resetting its own counter) to 0 rather than letting totals go backwards.
    public func recordRawTotal(_ rawTotal: Int64) {
        defer { lastRawTotal = rawTotal }
        guard hasBaseline else {
            hasBaseline = true
            return
        }
        let delta = max(0, rawTotal - lastRawTotal)
        guard delta > 0 else { return }

        let key = Self.dayFormatter.string(from: Date())
        dayTotals[key, default: 0] += delta
        save()
    }

    public func today() -> Int64 {
        dayTotals[Self.dayFormatter.string(from: Date())] ?? 0
    }

    public func yesterday() -> Int64 {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        return dayTotals[Self.dayFormatter.string(from: yesterday)] ?? 0
    }

    public func allTime() -> Int64 {
        dayTotals.values.reduce(0, +)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: Int64].self, from: data) else { return }
        dayTotals = decoded
    }

    private func save() {
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        guard let data = try? JSONEncoder().encode(dayTotals) else { return }
        try? data.write(to: fileURL)
    }
}
