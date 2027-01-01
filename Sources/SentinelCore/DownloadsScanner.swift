import Foundation
import CryptoKit

/// Watches ~/Downloads for newly-finished downloads and checks each one's
/// SHA-256 against the user's own KRYPTIK threat feed's confirmed-malware
/// hash list. Every file macOS downloads from the internet gets a
/// `com.apple.quarantine` extended attribute automatically, so that's used
/// to confirm a file really came from the internet (not just moved here).
public final class DownloadsScanner {
    public init() {}

    private let watcher = FileWatcher()
    public var onMatch: ((_ path: String, _ sha256: String, _ band: String, _ sources: [String]) -> Void)?

    /// Files above this size are skipped for hashing — reading a multi-GB
    /// disk image synchronously on the file-event thread isn't worth the
    /// CPU/time for what's usually a large legitimate installer anyway.
    private let maxHashableBytes: UInt64 = 200 * 1024 * 1024

    public func start() {
        let downloads = "\(NSHomeDirectory())/Downloads"
        watcher.onEvent = { [weak self] event in
            guard event.changeType == "created" || event.changeType == "renamed" else { return }
            self?.handlePossibleDownload(path: event.path)
        }
        watcher.start(paths: [downloads])
    }

    private func handlePossibleDownload(path: String) {
        // In-progress downloads carry a temp extension until the browser
        // renames them on completion — skip those, the rename event catches
        // the finished file.
        let lower = (path as NSString).pathExtension.lowercased()
        guard !["crdownload", "download", "part"].contains(lower) else { return }

        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else { return }
            guard self.isQuarantined(path: path) else { return }

            guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                  let size = attrs[.size] as? UInt64, size <= self.maxHashableBytes,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else { return }

            let digest = SHA256.hash(data: data)
            let hex = digest.map { String(format: "%02x", $0) }.joined()

            if let match = KryptikFeed.shared.matchHash(sha256: hex) {
                self.onMatch?(path, hex, match.band, match.sources)
            }
        }
    }

    private func isQuarantined(path: String) -> Bool {
        let result = getxattr(path, "com.apple.quarantine", nil, 0, 0, 0)
        return result >= 0
    }
}
