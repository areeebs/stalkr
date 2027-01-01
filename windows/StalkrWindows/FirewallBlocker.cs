using System.Diagnostics;

namespace Stalkr;

/// <summary>
/// Blocks a specific program's outbound connections via the built-in Windows
/// Firewall — free, no kernel driver, no EV code-signing certificate needed.
/// Wraps netsh rather than the WFP (Windows Filtering Platform) COM API to
/// keep the dependency surface small; swap for WFP if finer-grained rules
/// (per-port, per-protocol) are needed later.
/// </summary>
public static class FirewallBlocker
{
    private const string RulePrefix = "STALKR-block-";

    public static bool Block(string programPath, string ruleLabel)
    {
        var ruleName = RulePrefix + ruleLabel;
        return RunNetsh(
            $"advfirewall firewall add rule name=\"{ruleName}\" dir=out " +
            $"action=block program=\"{programPath}\" enable=yes");
    }

    public static bool Unblock(string ruleLabel)
    {
        var ruleName = RulePrefix + ruleLabel;
        return RunNetsh($"advfirewall firewall delete rule name=\"{ruleName}\"");
    }

    private static bool RunNetsh(string arguments)
    {
        var psi = new ProcessStartInfo
        {
            FileName = "netsh",
            Arguments = arguments,
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            CreateNoWindow = true
        };

        using var proc = Process.Start(psi);
        if (proc is null) return false;
        proc.WaitForExit();
        return proc.ExitCode == 0;
    }
}
