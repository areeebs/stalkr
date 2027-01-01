import Foundation

/// Points the Mac's DNS at STALKR's own local proxy (127.0.0.1) and back —
/// the one piece of this feature that touches real network configuration,
/// so safety matters more here than anywhere else in the app:
/// - The original DNS servers are saved to disk BEFORE anything changes,
///   so a crash doesn't strand the Mac on a DNS that no longer resolves.
/// - `repairIfNeeded()` runs at every launch and self-heals: if DNS is still
///   pointed at 127.0.0.1 but the proxy helper isn't actually running
///   (e.g. STALKR crashed last time), it restores the saved original
///   automatically, without asking.
public enum NetworkDNSConfigurator {
    private static var backupFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("STALKR/dns-backup.json")
    }

    public static func primaryActiveService() -> String? {
        guard let output = run("/usr/sbin/networksetup", ["-listallnetworkservices"]) else { return nil }
        let services = output.split(separator: "\n").dropFirst().map(String.init)
            .filter { !$0.hasPrefix("*") } // a leading * means the service is disabled
        for service in services {
            guard let info = run("/usr/sbin/networksetup", ["-getinfo", service]) else { continue }
            if info.contains("IP address:") && !info.contains("IP address: none") {
                return service
            }
        }
        return services.first
    }

    public static func currentDNSServers(for service: String) -> [String] {
        guard let output = run("/usr/sbin/networksetup", ["-getdnsservers", service]) else { return [] }
        if output.contains("aren't any DNS Servers") { return [] }
        return output.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    /// Saves the real, current DNS config to disk before anything is changed.
    public static func backupCurrentConfig(service: String) {
        let servers = currentDNSServers(for: service)
        let backup: [String: Any] = ["service": service, "servers": servers]
        guard let data = try? JSONSerialization.data(withJSONObject: backup) else { return }
        try? FileManager.default.createDirectory(
            at: backupFileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? data.write(to: backupFileURL)
    }

    public static func readBackup() -> (service: String, servers: [String])? {
        guard let data = try? Data(contentsOf: backupFileURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let service = json["service"] as? String,
              let servers = json["servers"] as? [String] else { return nil }
        return (service, servers)
    }

    public static func clearBackup() {
        try? FileManager.default.removeItem(at: backupFileURL)
    }

    /// One elevated call that does everything enabling domain visibility needs:
    /// backs up the real DNS (from the caller, already captured), points this
    /// Mac at 127.0.0.1, and launches the proxy helper as root so it can bind
    /// port 53. A single administrator prompt covers the whole action.
    public static func enableProxy(
        service: String,
        upstreamServers: [String],
        helperPath: String,
        logPath: String,
        completion: @escaping (Bool, String?) -> Void
    ) {
        let upstream = upstreamServers.isEmpty ? ["1.1.1.1"] : upstreamServers
        let script = """
        nohup \(shQuote(helperPath)) --upstream \(shQuote(upstream.joined(separator: ","))) --log \(shQuote(logPath)) > /tmp/stalkr_dns_helper_stdout.log 2>&1 &
        disown
        sleep 1
        /usr/sbin/networksetup -setdnsservers \(shQuote(service)) 127.0.0.1
        """
        runElevated(shellScript: script, completion: completion)
    }

    /// Kills the proxy helper and restores the original DNS servers —
    /// "empty" tells networksetup to go back to automatic/DHCP, matching
    /// what an empty `servers` backup means.
    public static func disableProxy(
        service: String,
        originalServers: [String],
        helperBinaryName: String,
        completion: @escaping (Bool, String?) -> Void
    ) {
        let serversArg = originalServers.isEmpty ? "empty" : originalServers.map(shQuote).joined(separator: " ")
        let script = """
        pkill -f \(shQuote(helperBinaryName)) || true
        /usr/sbin/networksetup -setdnsservers \(shQuote(service)) \(serversArg)
        """
        runElevated(shellScript: script, completion: completion)
    }

    /// Call at every launch: if DNS is currently 127.0.0.1 but nothing is
    /// actually listening as our helper, something crashed last time —
    /// silently restore from the backup rather than leave the Mac stuck.
    public static func repairIfNeeded(helperBinaryName: String, completion: @escaping (Bool) -> Void) {
        guard let service = primaryActiveService() else { completion(false); return }
        let servers = currentDNSServers(for: service)
        guard servers.contains("127.0.0.1") else { completion(false); return }

        let helperRunning = (run("/usr/bin/pgrep", ["-f", helperBinaryName]) ?? "").isEmpty == false
        guard !helperRunning, let backup = readBackup() else { completion(false); return }

        disableProxy(service: backup.service, originalServers: backup.servers, helperBinaryName: helperBinaryName) { success, _ in
            if success { clearBackup() }
            completion(success)
        }
    }

    private static func shQuote(_ s: String) -> String {
        "'\(s.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private static func run(_ path: String, _ args: [String]) -> String? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    private static func runElevated(shellScript: String, completion: @escaping (Bool, String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let scriptPath = "/tmp/stalkr_dns_op_\(UUID().uuidString).sh"
            do {
                try shellScript.write(toFile: scriptPath, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptPath)
            } catch {
                DispatchQueue.main.async { completion(false, "Could not write helper script: \(error.localizedDescription)") }
                return
            }

            let appleScript = "do shell script \"/bin/bash \(scriptPath)\" with administrator privileges"
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            task.arguments = ["-e", appleScript]
            let errPipe = Pipe()
            task.standardError = errPipe

            do {
                try task.run()
                task.waitUntilExit()
                try? FileManager.default.removeItem(atPath: scriptPath)
                if task.terminationStatus == 0 {
                    DispatchQueue.main.async { completion(true, nil) }
                } else {
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    let raw = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let message: String
                    if raw?.contains("-128") == true || raw?.localizedCaseInsensitiveContains("User canceled") == true {
                        message = "Cancelled — you clicked \"Don't Allow\" or dismissed the password prompt. Nothing was changed."
                    } else {
                        message = (raw?.isEmpty == false) ? raw! : "Something went wrong running the privileged step."
                    }
                    DispatchQueue.main.async { completion(false, message) }
                }
            } catch {
                try? FileManager.default.removeItem(atPath: scriptPath)
                DispatchQueue.main.async { completion(false, error.localizedDescription) }
            }
        }
    }
}
