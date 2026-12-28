// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.ComponentModel;
using System.Windows.Media;

namespace LappgNotch;

internal enum Agent { Claude, Hermes }
internal enum SessionState { Working, Waiting, Done, Failed }

internal sealed record Session(
    Agent Agent, string Project, string Detail, SessionState State,
    string? Host = null, DateTime? StartedAt = null, int TasksDone = 0, int TasksTotal = 0)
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
        _ => Agent == Agent.Claude ? Palette.Claude : Palette.Hermes,
    };
    public string Status => State switch
    {
        SessionState.Waiting => "Chờ bạn", SessionState.Done => "Đã xong", SessionState.Failed => "Lỗi",
        _ => StartedAt is { } start ? $"Đang chạy {Format.Elapsed(DateTime.Now - start)}" : "Đang chạy",
    };
    public string Badge => string.Join(" · ", new[] { Agent == Agent.Hermes ? "Hermes" : null, Host }.OfType<string>());
    public string Progress => TasksTotal > 0 ? $"{TasksDone}/{TasksTotal}" : "";
    public IEnumerable<Brush> Steps =>
        Enumerable.Range(0, TasksTotal).Select(i => i < TasksDone ? Brush : Palette.Track);
    public Brush Card => new LinearGradientBrush(
        Palette.Fade(BaseBrush, 0x42), Palette.Fade(BaseBrush, 0x14), new System.Windows.Point(0, 0), new System.Windows.Point(1, 1));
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
    /// <summary>Phiên đang cần báo; null thì bảng hiện đầy đủ.</summary>
    public Session? Alert { get; private set; }

    /// <summary>Thông báo của app khác đang hiện.</summary>
    public Toast? Toast { get; private set; }

    public Session? First => Sessions.FirstOrDefault();
    public IEnumerable<Session> Others => Sessions.Skip(1);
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
        ? session.State == SessionState.Waiting ? "Chờ bạn" : session.Progress
        : "";
    public string AlertTitle => Alert switch
    {
        { State: SessionState.Waiting } alert => $"{alert.Agent} cần cấp quyền",
        { State: SessionState.Failed } alert => $"{alert.Agent} dừng vì lỗi",
        { } alert => $"{alert.Agent} đã xong",
        null => "",
    };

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

    public void Show(IReadOnlyList<Session> sessions, Session? alert = null)
    {
        Sessions = sessions;
        Alert = alert;
        Changed();
    }

    private readonly History history = new();
    public IReadOnlyList<HistoryItem> HistoryItems => history.Items;
    public bool HasHistory => HistoryItems.Count > 0;
    public bool IsHistoryEmpty => !HasHistory;
    public string UnreadText => history.Unread.ToString();
    public bool HasUnread => history.Unread > 0;

    public void Show(Toast toast)
    {
        Toast = toast;
        history.Add(toast, DateTime.Now);
        Changed();
    }

    public void MarkHistoryRead() { if (HasUnread) { history.MarkRead(); Changed(); } }
    public void ClearHistory() { history.Clear(); Changed(); }

    /// <summary>Màu chữ phụ thuộc giao diện sáng/tối nên phải đọc lại.</summary>
    public void ThemeChanged()
    {
        Sessions = [.. Sessions.Select(session => session with { })];
        Changed();
    }

    /// <summary>Tên rỗng: mọi thuộc tính đều có thể đã đổi.</summary>
    private void Changed() => PropertyChanged?.Invoke(this, new(""));

    // Bản thử chưa nhận sự kiện từ Claude và Hermes nên dùng phiên mẫu.
    private static readonly DateTime Start = DateTime.Now;
    public static readonly IReadOnlyList<Session> Samples =
    [
        new(Agent.Claude, "shop-web", "Thêm trang thanh toán và viết test", SessionState.Working, null, Start.AddSeconds(-193), 3, 5),
        new(Agent.Hermes, "data-report", "Tổng hợp số liệu tháng 12", SessionState.Working, "dev-vm", Start.AddSeconds(-76)),
        new(Agent.Claude, "api-server", "Đã sửa lỗi phân trang, 42 test đều qua", SessionState.Done),
    ];
    public static readonly Session SampleAlert =
        new(Agent.Claude, "shop-web", "Công cụ: Bash", SessionState.Waiting, null, null, 3, 5);
}
