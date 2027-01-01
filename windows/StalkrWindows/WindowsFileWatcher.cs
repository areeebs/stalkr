namespace Stalkr;

/// <summary>
/// Watches a folder tree for created/changed/renamed files — the Windows
/// equivalent of the macOS FSEvents watcher. Free, built into .NET.
/// </summary>
public sealed class WindowsFileWatcher : IDisposable
{
    private readonly List<FileSystemWatcher> _watchers = new();

    public event Action<FileEvent>? OnFileEvent;

    public void Watch(string path)
    {
        if (!Directory.Exists(path)) return;

        var watcher = new FileSystemWatcher(path)
        {
            IncludeSubdirectories = true,
            NotifyFilter = NotifyFilters.FileName
                          | NotifyFilters.DirectoryName
                          | NotifyFilters.LastWrite
        };

        watcher.Created += (_, e) => Emit("created", e.FullPath);
        watcher.Changed += (_, e) => Emit("changed", e.FullPath);
        watcher.Renamed += (_, e) => Emit("renamed", e.FullPath);

        watcher.EnableRaisingEvents = true;
        _watchers.Add(watcher);
    }

    /// <summary>Standard locations worth watching by default: installed apps and per-user app data.</summary>
    public void WatchDefaults()
    {
        Watch(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles));
        Watch(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86));
        Watch(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData));
    }

    private void Emit(string eventType, string path) =>
        OnFileEvent?.Invoke(new FileEvent(eventType, path, DateTimeOffset.Now));

    public void Dispose()
    {
        foreach (var w in _watchers) w.Dispose();
        _watchers.Clear();
    }
}

public readonly record struct FileEvent(string EventType, string Path, DateTimeOffset Timestamp);
