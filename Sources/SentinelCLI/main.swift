import Foundation
import SentinelCore

setvbuf(stdout, nil, _IOLBF, 0) // line-buffer so piped/timeout output shows live

print("=== Sentinel CLI test harness ===")
print("Testing real monitor modules live on this machine. Ctrl+C to stop.\n")

let networkMonitor = NetworkMonitor()
networkMonitor.onEvent = { event in
    print("[NETWORK] \(event.processName) (pid \(event.pid)) -> \(event.remoteAddress):\(event.remotePort)")
}

let fileWatcher = FileWatcher()
fileWatcher.onEvent = { event in
    print("[FILE]    \(event.changeType): \(event.path)")
}

let dnsMonitor = DNSMonitor()
dnsMonitor.onEvent = { event in
    let who = event.requestingProcessName.map { "\($0) (pid \(event.requestingPid ?? -1))" } ?? "unknown app"
    print("[DNS]     \(who) looked up \(event.domain)")
}

let eslMonitor = ESLoggerMonitor()
eslMonitor.onEvent = { event in
    print("[BEHAVIOR] \(event.eventType) by \(event.processName) (pid \(event.pid))" + (event.targetPath.map { " -> \($0)" } ?? ""))
}
eslMonitor.onError = { message in
    print("[BEHAVIOR:ERROR] \(message)")
}

let args = CommandLine.arguments

if args.contains("--network") || args.contains("--all") {
    print("Starting NetworkMonitor (lsof polling)...")
    networkMonitor.start()
}
if args.contains("--files") || args.contains("--all") {
    print("Starting FileWatcher (FSEvents) on /Applications, ~/Library/Application Support ...")
    fileWatcher.start(paths: ["/Applications", "\(NSHomeDirectory())/Library/Application Support"])
}
if args.contains("--dns") || args.contains("--all") {
    print("Starting DNSMonitor (log stream)...")
    dnsMonitor.start()
}
if args.contains("--esl") || args.contains("--all") {
    print("Starting ESLoggerMonitor (requires root + Full Disk Access)...")
    eslMonitor.start()
}

if args.count <= 1 {
    print("Usage: SentinelCLI [--network] [--files] [--dns] [--esl] [--all]")
    print("Example: sudo .build/debug/SentinelCLI --esl")
    exit(0)
}

RunLoop.main.run()
