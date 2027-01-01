import Foundation
import CoreServices

/// Watches filesystem paths for new/changed files using FSEvents.
/// FSEventStreamCreate's callback must be a non-capturing C function pointer,
/// not a Swift closure, so state is recovered via Unmanaged<FileWatcher> from
/// the context's `info` pointer.
public final class FileWatcher {
    public init() {}
    private var stream: FSEventStreamRef?
    public var onEvent: ((FileEvent) -> Void)?

    public func start(paths: [String]) {
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes)

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            fsEventCallback,
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            1.0, // latency in seconds
            flags
        ) else {
            print("[FileWatcher] failed to create FSEventStream")
            return
        }

        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.global(qos: .utility))
        FSEventStreamStart(stream)
    }

    public func stop() {
        guard let stream = stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    fileprivate func handleEvent(path: String, flags: FSEventStreamEventFlags) {
        let changeType: String
        if flags & UInt32(kFSEventStreamEventFlagItemCreated) != 0 {
            changeType = "created"
        } else if flags & UInt32(kFSEventStreamEventFlagItemRemoved) != 0 {
            changeType = "removed"
        } else if flags & UInt32(kFSEventStreamEventFlagItemRenamed) != 0 {
            changeType = "renamed"
        } else {
            changeType = "modified"
        }
        onEvent?(FileEvent(timestamp: Date(), path: path, changeType: changeType))
    }
}

/// Top-level, non-capturing C callback required by FSEventStreamCreate's signature.
private func fsEventCallback(
    streamRef: ConstFSEventStreamRef,
    clientCallBackInfo: UnsafeMutableRawPointer?,
    numEvents: Int,
    eventPaths: UnsafeMutableRawPointer,
    eventFlags: UnsafePointer<FSEventStreamEventFlags>,
    eventIds: UnsafePointer<FSEventStreamEventId>
) {
    guard let info = clientCallBackInfo else { return }
    let watcher = Unmanaged<FileWatcher>.fromOpaque(info).takeUnretainedValue()
    guard let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] else { return }

    for i in 0..<numEvents {
        watcher.handleEvent(path: paths[i], flags: eventFlags[i])
    }
}
