import Foundation

/// Real, working block/unblock via /etc/hosts redirection — each call pops
/// macOS's own administrator-password/Touch ID prompt (System Events'
/// "do shell script ... with administrator privileges"). That native prompt
/// is the safety checkpoint; this never holds a standing elevated grant the
/// way Full Disk Access would, and it only ever touches /etc/hosts.
public enum HostsBlocker {
    private static let hostsPath = "/etc/hosts"

    public static func isValidHost(_ host: String) -> Bool {
        // Deliberately strict: only what a real DNS hostname can contain.
        // (Also blocks this from ever being used to inject shell metacharacters
        // into the elevated script below.)
        let pattern = "^[A-Za-z0-9]([A-Za-z0-9-]{0,62}\\.)+[A-Za-z]{2,}$"
        return host.range(of: pattern, options: .regularExpression) != nil
    }

    public static func block(host: String, completion: @escaping (Bool, String?) -> Void) {
        guard isValidHost(host) else {
            completion(false, "Not a valid hostname; refusing to touch /etc/hosts.")
            return
        }
        let tag = "# STALKR-block:\(host)"
        let script = "printf '127.0.0.1\\t%s\\t%s\\n' \(shQuote(host)) \(shQuote(tag)) >> \(hostsPath)"
        runElevated(shellScript: script, completion: completion)
    }

    public static func unblock(host: String, completion: @escaping (Bool, String?) -> Void) {
        guard isValidHost(host) else {
            completion(false, "Not a valid hostname; refusing to touch /etc/hosts.")
            return
        }
        let tag = "# STALKR-block:\(host)"
        let script = "grep -vF \(shQuote(tag)) \(hostsPath) > \(hostsPath).stalkr_tmp && mv \(hostsPath).stalkr_tmp \(hostsPath)"
        runElevated(shellScript: script, completion: completion)
    }

    private static func shQuote(_ s: String) -> String {
        "'\(s.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    /// Writes the real work to a small temp script, then elevates only the
    /// single `bash <path>` invocation — far less escaping-hazard than
    /// nesting the whole command inside AppleScript's own quoting.
    private static func runElevated(shellScript: String, completion: @escaping (Bool, String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let scriptPath = "/tmp/stalkr_hosts_\(UUID().uuidString).sh"
            do {
                try shellScript.write(toFile: scriptPath, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptPath)
            } catch {
                DispatchQueue.main.async {
                    completion(false, "Could not write helper script: \(error.localizedDescription)")
                }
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
                    let message = (raw?.isEmpty == false) ? raw : "Cancelled, or the password prompt was declined."
                    DispatchQueue.main.async { completion(false, message) }
                }
            } catch {
                try? FileManager.default.removeItem(atPath: scriptPath)
                DispatchQueue.main.async { completion(false, error.localizedDescription) }
            }
        }
    }
}
