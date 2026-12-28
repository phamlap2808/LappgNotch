// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.ComponentModel;
using System.Windows.Media;

namespace LappgNotch;

// Phần hiển thị của các kiểu dữ liệu; phần lõi nằm ở SessionStore.cs và History.cs.
internal sealed partial record Session
{
    public string Glyph => State switch
    {
        SessionState.Waiting => "✋", SessionState.Done => "✓", SessionState.Failed => "⚠",
        _ => Agent == Agent.Claude ? "✻" : "◐",
    };
    public Brush Brush => Palette.ForText(BaseBrush);
    private Brush BaseBrush => State switch
    {
        SessionState.Waiting => Palette.Waiting, SessionState.Done => Palette.Done, SessionState.Failed => Palette.Failed,
        _ => Palette.For(Agent),
    };
    public string Status => State switch
    {
        SessionState.Idle => "Sẵn sàng", SessionState.Waiting => "Chờ bạn", SessionState.Failed => "Lỗi",
        SessionState.Done => BackgroundTasks > 0 ? $"Còn {BackgroundTasks} tác vụ nền" : "Đã xong",
        _ => StartedAt is { } start ? $"Đang chạy {Format.Elapsed(DateTime.Now - start)}" : "Đang chạy",
    };
    public string Badge => Agent == Agent.Hermes ? "Hermes" : "";
    public string Progress => TasksTotal > 0 ? $"{TasksDone}/{TasksTotal}" : "";
    public IEnumerable<Brush> Steps =>
        Enumerable.Range(0, TasksTotal).Select(i => i < TasksDone ? Brush : Palette.Track);
    public Brush Card => new LinearGradientBrush(
        Palette.Fade(BaseBrush, 0x42), Palette.Fade(BaseBrush, 0x14), new System.Windows.Point(0, 0), new System.Windows.Point(1, 1));
}

internal sealed partial record SessionAlert
{
    public string Glyph => Kind switch
    {
        AlertKind.NeedsInput => "✋", AlertKind.Failed => "⚠", AlertKind.Info => "ℹ", _ => "✓",
    };
    public Brush Brush => Palette.ForText(Kind switch
    {
        AlertKind.NeedsInput => Palette.Waiting, AlertKind.Failed => Palette.Failed, AlertKind.Done => Palette.Done, _ => Palette.For(Agent),
    });
    public bool CanOpen => Origin is not null;
}

internal sealed partial record HistoryItem
{
    public ImageSource? Icon => Toast is null ? null : AppLookup.Icon(Toast.App);
    public string Glyph => Icon is not null ? "" : Alert?.Glyph ?? "🔔";
    public Brush Brush => Alert?.Brush ?? Palette.ForText(Palette.Done);
}

/// <summary>Màu dùng chung với bản macOS.</summary>
internal static class Palette
{
    public static readonly Brush Cpu = Make(0x5C, 0xCC, 0xFA), Gpu = Make(0x9E, 0xE6, 0x73), Memory = Make(0xFF, 0xC4, 0x54);
    public static readonly Brush Claude = Make(0xED, 0x87, 0x61), Hermes = Make(0xB2, 0x9E, 0xFF);
    public static readonly Brush Waiting = Make(0xFF, 0x9F, 0x2E), Done = Make(0x34, 0xC7, 0x59), Failed = Make(0xFF, 0x5A, 0x52);
    // Cùng sắc màu nhưng đậm hơn, để chữ nhỏ đọc được trên nền sáng.
    private static readonly Dictionary<Brush, Brush> OnLight = new()
    {
        [Claude] = Make(0xB0, 0x47, 0x22), [Hermes] = Make(0x68, 0x4B, 0xC8),
        [Waiting] = Make(0xA3, 0x56, 0x00), [Done] = Make(0x17, 0x7A, 0x33), [Failed] = Make(0xC4, 0x2B, 0x1C),
    };
    public static readonly Brush Track = Make(0x80, 0x80, 0x80, 0x55);

    private static SolidColorBrush Make(byte r, byte g, byte b, byte a = 0xFF)
    {
        var brush = new SolidColorBrush(Color.FromArgb(a, r, g, b));
        brush.Freeze();
        return brush;
    }

    public static Brush For(Agent agent) => agent == Agent.Claude ? Claude : Hermes;

    public static Brush ForText(Brush brush) => Theme.IsTaskbarDark ? brush : OnLight[brush];

    public static Color Fade(Brush brush, byte alpha)
    {
        var color = ((SolidColorBrush)brush).Color;
        return Color.FromArgb(alpha, color.R, color.G, color.B);
    }
}

/// <summary>Dữ liệu mà cả thanh nhỏ lẫn bảng cùng hiện.</summary>
internal sealed class AppModel : INotifyPropertyChanged
{
    private const int Capacity = 24;
    private readonly List<double> cpu = [], gpu = [], memory = [];

    public event PropertyChangedEventHandler? PropertyChanged;

    public Snapshot Snapshot { get; private set; } = new(null, null, null, null, null, null, false);
    public IReadOnlyList<Session> Sessions { get; private set; } = [];
    /// <summary>Thông báo của trợ lý đang hiện.</summary>
    public SessionAlert? Alert { get; private set; }

    /// <summary>Thông báo của app khác đang hiện.</summary>
    public Toast? Toast { get; private set; }
    public ImageSource? ToastIcon => Toast is null ? null : AppLookup.Icon(Toast.App);
    public bool HasNoToastIcon => ToastIcon is null;

    private const int ShownSessions = 4;
    public Session? First => Sessions.FirstOrDefault();
    /// <summary>Riêng ra vì thời gian chạy đổi liên tục trong khi phiên vẫn thế.</summary>
    public string FirstStatus => First?.Status ?? "";
    public IEnumerable<Session> Others => Sessions.Skip(1).Take(ShownSessions - 1);
    public bool HasSessions => Sessions.Count > 0;
    public bool HasNoSessions => !HasSessions;

    public bool IsClaudeConnected { get; private set; }
    public bool IsHermesConnected { get; private set; }
    public bool HasHermes { get; private set; }
    public string? ConnectionError { get; private set; }
    public bool CanConnectClaude => !IsClaudeConnected;
    public bool CanConnectHermes => HasHermes && !IsHermesConnected;
    public string EmptyText => ConnectionError ?? (CanConnectClaude || CanConnectHermes
        ? "Kết nối để thấy phiên và thông báo của trợ lý ở đây."
        : "Chưa có phiên nào. Phiên đang mở sẵn có thể cần khởi động lại.");

    public void SetConnections(bool claude, bool hermes, bool hasHermes, string? error)
    {
        (IsClaudeConnected, IsHermesConnected, HasHermes, ConnectionError) = (claude, hermes, hasHermes, error);
        Changed();
    }
    public string CpuText => Format.Percent(Snapshot.Cpu);
    public string GpuText => Format.Percent(Snapshot.Gpu);
    public string MemoryText => Format.Percent(Snapshot.Memory);
    public string DownText => "↓ " + Format.Rate(Snapshot.Down);
    public string UpText => "↑ " + Format.Rate(Snapshot.Up);
    public string BatteryText => Snapshot.Battery is { } level ? (Snapshot.IsPluggedIn ? "⚡ " : "Pin ") + Format.Percent(level) : "";
    public double CpuBar => Bar(Snapshot.Cpu);
    public double GpuBar => Bar(Snapshot.Gpu);
    public double MemoryBar => Bar(Snapshot.Memory);
    public IEnumerable<double> CpuHistory => History(cpu);
    public IEnumerable<double> GpuHistory => History(gpu);
    public IEnumerable<double> MemoryHistory => History(memory);
    public string StripText => First is { } session
        ? session.State switch { SessionState.Waiting => "Chờ bạn", SessionState.Failed => "Lỗi", _ => session.Progress }
        : "";
    private static double Bar(double? value) => Math.Max(4, 16 * (value ?? 0));
    private static IEnumerable<double> History(List<double> values) =>
        Enumerable.Repeat(3.0, Capacity - values.Count).Concat(values.Select(v => Math.Max(3, 28 * v)));

    public void Apply(Snapshot next)
    {
        Snapshot = next;
        Append(cpu, next.Cpu);
        Append(gpu, next.Gpu);
        Append(memory, next.Memory);
        Changed();
    }

    private static void Append(List<double> values, double? value)
    {
        if (value is not { } v) return;
        values.Add(v);
        if (values.Count > Capacity) values.RemoveAt(0);
    }

    public void Show(IReadOnlyList<Session> sessions) { Sessions = sessions; Changed(); }
    public void Show(SessionAlert alert) { Alert = alert; Changed(); }

    private readonly History history = new();
    public IReadOnlyList<HistoryItem> HistoryItems => history.Items;
    public bool HasHistory => HistoryItems.Count > 0;
    public bool IsHistoryEmpty => !HasHistory;
    public string UnreadText => history.Unread.ToString();
    public bool HasUnread => history.Unread > 0;

    public void Show(Toast toast)
    {
        Toast = toast;
        history.Add(new(toast, null, DateTime.Now));
        Changed();
    }

    public void Record(SessionAlert alert) { history.Add(new(null, alert, DateTime.Now)); Changed(); }
    public void Remove(HistoryItem item) { history.Remove(item); Changed(); }
    public void MarkHistoryRead() { if (HasUnread) { history.MarkRead(); Changed(); } }
    public void ClearHistory() { history.Clear(); Changed(); }

    public void Refresh() => Changed();

    /// <summary>Màu chữ phụ thuộc giao diện sáng/tối nên phải đọc lại.</summary>
    public void ThemeChanged()
    {
        Sessions = [.. Sessions.Select(session => session with { })];
        Changed();
    }

    /// <summary>Tên rỗng: mọi thuộc tính đều có thể đã đổi.</summary>
    private void Changed() => PropertyChanged?.Invoke(this, new(""));
}
