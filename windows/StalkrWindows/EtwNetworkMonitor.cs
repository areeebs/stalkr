using System;
using Microsoft.Diagnostics.Tracing;
using Microsoft.Diagnostics.Tracing.Parsers.Kernel;
using Microsoft.Diagnostics.Tracing.Session;

namespace Stalkr;

/// <summary>
/// Watches outbound TCP connect/send events system-wide via ETW's built-in
/// Kernel-Network provider. Free — no driver, no EV cert, just Administrator.
/// </summary>
public sealed class EtwNetworkMonitor : IDisposable
{
    private const string SessionName = "StalkrNetworkSession";
    private TraceEventSession? _session;

    public event Action<NetworkEvent>? OnConnection;

    public void Start()
    {
        if (!(TraceEventSession.IsElevated() ?? false))
        {
            throw new InvalidOperationException(
                "ETW kernel sessions require an elevated (Administrator) process.");
        }

        // A stale session from a crashed previous run blocks a fresh one.
        TraceEventSession.GetActiveSession(SessionName)?.Dispose();

        _session = new TraceEventSession(SessionName)
        {
            StopOnDispose = true
        };

        _session.EnableKernelProvider(
            KernelTraceEventParser.Keywords.NetworkTCPIP);

        _session.Source.Kernel.TcpIpConnect += data =>
        {
            OnConnection?.Invoke(new NetworkEvent(
                ProcessId: data.ProcessID,
                ProcessName: SafeProcessName(data.ProcessID),
                RemoteAddress: data.daddr?.ToString() ?? "?",
                RemotePort: data.dport,
                Direction: "connect"
            ));
        };

        _session.Source.Kernel.TcpIpSend += data =>
        {
            OnConnection?.Invoke(new NetworkEvent(
                ProcessId: data.ProcessID,
                ProcessName: SafeProcessName(data.ProcessID),
                RemoteAddress: data.daddr?.ToString() ?? "?",
                RemotePort: data.dport,
                Direction: "send"
            ));
        };

        // Blocks the calling thread pumping ETW events — run on a background thread.
        _session.Source.Process();
    }

    private static string SafeProcessName(int pid)
    {
        try
        {
            using var proc = System.Diagnostics.Process.GetProcessById(pid);
            return proc.ProcessName;
        }
        catch
        {
            return $"pid:{pid}";
        }
    }

    public void Dispose() => _session?.Dispose();
}

public readonly record struct NetworkEvent(
    int ProcessId,
    string ProcessName,
    string RemoteAddress,
    int RemotePort,
    string Direction
);
