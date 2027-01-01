using Stalkr;

Console.WriteLine("STALKR (Windows) — behavior & network monitor test harness");

var args2 = args.Select(a => a.ToLowerInvariant()).ToHashSet();
bool all = args2.Contains("--all") || args2.Count == 0;

using var cts = new CancellationTokenSource();
Console.CancelKeyPress += (_, e) => { e.Cancel = true; cts.Cancel(); };

if (all || args2.Contains("--files"))
{
    Console.WriteLine("[FILES] watching Program Files + AppData…");
    var watcher = new WindowsFileWatcher();
    watcher.OnFileEvent += e =>
        Console.WriteLine($"[FILES] {e.EventType.ToUpperInvariant(),-8} {e.Path}");
    watcher.WatchDefaults();
}

if (all || args2.Contains("--network"))
{
    Console.WriteLine("[NET] starting ETW network session (requires Administrator)…");
    var net = new EtwNetworkMonitor();
    net.OnConnection += e =>
        Console.WriteLine($"[NET] {e.ProcessName} (pid {e.ProcessId}) -> {e.RemoteAddress}:{e.RemotePort} [{e.Direction}]");

    // ETW's Source.Process() blocks the calling thread, so run it on its own.
    _ = Task.Run(() =>
    {
        try { net.Start(); }
        catch (Exception ex) { Console.WriteLine($"[NET] error: {ex.Message}"); }
    }, cts.Token);
}

Console.WriteLine("Press Ctrl+C to stop.");
try { await Task.Delay(Timeout.Infinite, cts.Token); }
catch (TaskCanceledException) { }

Console.WriteLine("Stopped.");
