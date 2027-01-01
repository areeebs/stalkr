// Runs as root (launched by NetworkDNSConfigurator's elevated call) so it can
// bind UDP port 53. Logs every query's real domain name (unredacted — this
// machine IS the resolver now, so there's no privacy layer left to strip it)
// to a JSON-lines file the main app tails, then forwards the query untouched
// to the real upstream DNS server so the Mac's actual internet access is
// unaffected.
import Darwin
import Foundation
import SentinelCore

var upstreamServers: [String] = ["1.1.1.1"]
var logPath = "/tmp/stalkr_dns_log.jsonl"

var args = ArraySlice(CommandLine.arguments.dropFirst())
while let arg = args.first {
    args = args.dropFirst()
    switch arg {
    case "--upstream":
        if let v = args.first {
            upstreamServers = v.split(separator: ",").map(String.init)
            args = args.dropFirst()
        }
    case "--log":
        if let v = args.first {
            logPath = v
            args = args.dropFirst()
        }
    default:
        break
    }
}
let upstreamIP = upstreamServers.first ?? "1.1.1.1"

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}

let serverSock = socket(AF_INET, SOCK_DGRAM, 0)
guard serverSock >= 0 else { fail("Failed to create socket") }

var serverAddr = sockaddr_in()
serverAddr.sin_family = sa_family_t(AF_INET)
serverAddr.sin_port = in_port_t(53).bigEndian
serverAddr.sin_addr.s_addr = inet_addr("127.0.0.1")

let bindResult = withUnsafePointer(to: &serverAddr) { ptr in
    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
        bind(serverSock, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
    }
}
guard bindResult == 0 else {
    fail("Failed to bind 127.0.0.1:53 (needs root): \(String(cString: strerror(errno)))")
}

if !FileManager.default.fileExists(atPath: logPath) {
    FileManager.default.createFile(atPath: logPath, contents: nil)
}
let logHandle = try? FileHandle(forWritingTo: URL(fileURLWithPath: logPath))

func appendLog(domain: String) {
    guard let handle = logHandle else { return }
    let entry: [String: String] = ["timestamp": ISO8601DateFormatter().string(from: Date()), "domain": domain]
    guard var data = try? JSONSerialization.data(withJSONObject: entry) else { return }
    data.append(0x0A) // newline
    handle.seekToEndOfFile()
    handle.write(data)
}

print("StalkrDNSHelper listening on 127.0.0.1:53, forwarding to \(upstreamIP)")

var buffer = [UInt8](repeating: 0, count: 1024)

while true {
    var clientAddr = sockaddr_in()
    var clientAddrLen = socklen_t(MemoryLayout<sockaddr_in>.size)

    let bytesRead = withUnsafeMutablePointer(to: &clientAddr) { addrPtr -> Int in
        addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
            recvfrom(serverSock, &buffer, buffer.count, 0, sockPtr, &clientAddrLen)
        }
    }
    guard bytesRead > 0 else { continue }

    if let domain = DNSWireFormat.parseQueryName(Data(buffer[0..<bytesRead])) {
        appendLog(domain: domain)
    }

    let upstreamSock = socket(AF_INET, SOCK_DGRAM, 0)
    guard upstreamSock >= 0 else { continue }
    defer { close(upstreamSock) }

    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    setsockopt(upstreamSock, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

    var upstreamAddr = sockaddr_in()
    upstreamAddr.sin_family = sa_family_t(AF_INET)
    upstreamAddr.sin_port = in_port_t(53).bigEndian
    upstreamAddr.sin_addr.s_addr = inet_addr(upstreamIP)

    let sent = withUnsafePointer(to: &upstreamAddr) { ptr -> Int in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
            sendto(upstreamSock, buffer, bytesRead, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    guard sent > 0 else { continue }

    var responseBuffer = [UInt8](repeating: 0, count: 1024)
    let respLen = recv(upstreamSock, &responseBuffer, responseBuffer.count, 0)
    guard respLen > 0 else { continue }

    _ = withUnsafePointer(to: &clientAddr) { ptr -> Int in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
            sendto(serverSock, responseBuffer, respLen, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
}
