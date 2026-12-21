namespace BAASCapture.Core;

/// <summary>
/// Pure deterministic To-Do workflow navigator: tracks active task, skips, auto-advance, and retake.
/// </summary>
public sealed class SessionNavigator
{
    public List<CaptureTaskItem> Tasks { get; set; }
    public bool GapsOnly { get; set; }
    public string? ActiveKey { get; set; }
    public string? LastCapturedKey { get; set; }
    public HashSet<string> SkippedKeys { get; }

    public SessionNavigator(
        IEnumerable<CaptureTaskItem>? tasks = null,
        bool gapsOnly = false,
        string? activeKey = null,
        string? lastCapturedKey = null,
        IEnumerable<string>? skippedKeys = null)
    {
        Tasks = tasks?.ToList() ?? new List<CaptureTaskItem>();
        GapsOnly = gapsOnly;
        ActiveKey = activeKey;
        LastCapturedKey = lastCapturedKey;
        SkippedKeys = skippedKeys is not null
            ? new HashSet<string>(skippedKeys, StringComparer.Ordinal)
            : new HashSet<string>(StringComparer.Ordinal);
        EnsureValidActiveKey();
    }

    public IReadOnlyList<CaptureTaskItem> VisibleTasks =>
        GapsOnly
            ? Tasks.Where(t => t.Audit.HasGap || t.IsCaptured).ToList()
            : Tasks;

    public CaptureTaskItem? ActiveTask
    {
        get
        {
            var list = VisibleTasks;
            if (list.Count == 0) return null;
            if (ActiveKey is null) return list[0];
            return list.FirstOrDefault(t => t.Key == ActiveKey) ?? list[0];
        }
    }

    public CaptureTaskItem? LastCapturedTask =>
        LastCapturedKey is null
            ? null
            : Tasks.FirstOrDefault(t => t.Key == LastCapturedKey && t.IsCaptured);

    public int CapturedCount => VisibleTasks.Count(t => t.IsCaptured);

    public int TotalCount => VisibleTasks.Count;

    public bool IsAllCaptured => TotalCount > 0 && VisibleTasks.All(t =>
        t.Capture is { } capture && !capture.Quality.IsError);

    public void EnsureValidActiveKey()
    {
        var list = VisibleTasks;
        if (list.Count == 0)
        {
            ActiveKey = null;
            return;
        }
        if (ActiveKey is not null && list.Any(t => t.Key == ActiveKey))
        {
            return;
        }
        var firstPending = list.FirstOrDefault(t => !t.IsCaptured && !SkippedKeys.Contains(t.Key));
        if (firstPending is not null)
        {
            ActiveKey = firstPending.Key;
            return;
        }
        var firstUncaptured = list.FirstOrDefault(t => !t.IsCaptured);
        if (firstUncaptured is not null)
        {
            ActiveKey = firstUncaptured.Key;
            return;
        }
        ActiveKey = list[0].Key;
    }

    public void Select(string key)
    {
        if (VisibleTasks.Any(t => t.Key == key))
        {
            ActiveKey = key;
        }
    }

    /// <summary>
    /// Record a freshly captured item, mark it checked, pin it in review strip, and auto-advance to next uncaptured item.
    /// </summary>
    public void RecordCapture(CaptureRecord record)
    {
        var idx = Tasks.FindIndex(t => t.Key == record.Key);
        if (idx < 0) return;

        Tasks[idx].Capture = record;
        SkippedKeys.Remove(record.Key);
        LastCapturedKey = record.Key;
        // Respect manual navigation while the device was capturing.
        if (ActiveKey != record.Key) return;

        // A failed quality check needs an immediate retake. Keep the task focused
        // instead of silently advancing past a frame that cannot be used.
        if (record.Quality.IsError)
        {
            ActiveKey = record.Key;
            return;
        }

        var list = VisibleTasks;
        var curPos = -1;
        for (var i = 0; i < list.Count; i++)
        {
            if (list[i].Key == record.Key)
            {
                curPos = i;
                break;
            }
        }
        if (curPos < 0) return;

        var after = list.Skip(curPos + 1).ToList();
        var before = list.Take(curPos).ToList();

        var next = after.FirstOrDefault(t => !t.IsCaptured && !SkippedKeys.Contains(t.Key));
        if (next is not null)
        {
            ActiveKey = next.Key;
            return;
        }
        var wrap = before.FirstOrDefault(t => !t.IsCaptured && !SkippedKeys.Contains(t.Key));
        if (wrap is not null)
        {
            ActiveKey = wrap.Key;
            return;
        }
        var skippedNext = after.Concat(before).FirstOrDefault(t => !t.IsCaptured);
        if (skippedNext is not null)
        {
            ActiveKey = skippedNext.Key;
        }
    }

    public void SkipCurrent()
    {
        var list = VisibleTasks;
        var cur = ActiveTask;
        if (cur is null || list.Count == 0) return;
        var curPos = -1;
        for (var i = 0; i < list.Count; i++)
        {
            if (list[i].Key == cur.Key) { curPos = i; break; }
        }
        if (curPos < 0) return;

        if (!list[curPos].IsCaptured)
        {
            SkippedKeys.Add(cur.Key);
        }
        var nextPos = (curPos + 1) % list.Count;
        ActiveKey = list[nextPos].Key;
    }

    public void MovePrevious()
    {
        var list = VisibleTasks;
        var cur = ActiveTask;
        if (cur is null || list.Count == 0) return;
        var curPos = -1;
        for (var i = 0; i < list.Count; i++)
        {
            if (list[i].Key == cur.Key) { curPos = i; break; }
        }
        if (curPos < 0) return;

        var prevPos = (curPos - 1 + list.Count) % list.Count;
        ActiveKey = list[prevPos].Key;
    }

    public string? PrepareRetakeLast()
    {
        if (LastCapturedTask is not { } task) return null;
        ClearCapture(task.Key);
        return task.Key;
    }

    public void ClearCapture(string key)
    {
        var idx = Tasks.FindIndex(t => t.Key == key);
        if (idx < 0) return;
        Tasks[idx].Capture = null;
        SkippedKeys.Remove(key);
        // Never turn a repeated retake hotkey into a delete of another frame.
        if (LastCapturedKey == key) LastCapturedKey = null;
        if (!Tasks[idx].Audit.HasGap) GapsOnly = false;
        ActiveKey = key;
    }
}
