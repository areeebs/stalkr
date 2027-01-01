using System.Diagnostics.Eventing.Reader;

namespace Stalkr;

/// <summary>
/// Reads Windows' built-in DNS Client Operational log — unlike macOS's
/// unified log, this does NOT redact the queried domain name. It's disabled
/// by default; EnableChannel() turns it on (requires Administrator), after
/// which Windows itself retains entries according to that channel's log
/// size/retention policy, independent of this process's own lifetime.
/// </summary>
public static class DnsHistoryReader
{
    private const string ChannelName = "Microsoft-Windows-DNS-Client/Operational";
    private const int EventIdQueryCompleted = 3008;

    public readonly record struct HistoricalQuery(DateTime Timestamp, string QueryName, int ProcessId);

    public static bool IsChannelEnabled()
    {
        using var config = new EventLogConfiguration(ChannelName);
        return config.IsEnabled;
    }

    public static void EnableChannel()
    {
        using var config = new EventLogConfiguration(ChannelName);
        if (!config.IsEnabled)
        {
            config.IsEnabled = true;
            config.SaveChanges();
        }
    }

    /// <summary>Returns every retained query, oldest first, with no day limit
    /// applied here — callers can filter by `Timestamp` afterward to answer
    /// "how far back does this actually go" honestly from real data.</summary>
    public static List<HistoricalQuery> ReadAll()
    {
        var results = new List<HistoricalQuery>();
        var query = new EventLogQuery(ChannelName, PathType.LogName, $"*[System[EventID={EventIdQueryCompleted}]]");

        using var reader = new EventLogReader(query);
        EventRecord? record;
        while ((record = reader.ReadEvent()) != null)
        {
            using (record)
            {
                try
                {
                    var queryName = record.Properties.Count > 0 ? record.Properties[0].Value?.ToString() : null;
                    if (queryName is null || record.TimeCreated is null) continue;
                    var pid = (int)(record.ProcessId ?? 0);
                    results.Add(new HistoricalQuery(record.TimeCreated.Value, queryName, pid));
                }
                catch
                {
                    // Schema can vary by Windows build — skip malformed records
                    // rather than crash the whole scan.
                }
            }
        }
        return results;
    }
}
