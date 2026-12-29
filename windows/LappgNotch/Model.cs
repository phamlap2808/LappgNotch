// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.ComponentModel;
using System.Windows.Media;

namespace LappgNotch;

// Phần hiển thị của các kiểu dữ liệu; phần lõi nằm ở SessionStore.cs và History.cs.
internal sealed partial record Session
{
    /// <summary>Ký hiệu Segoe Fluent Icons của huy hiệu trạng thái.</summary>
    public string StateIcon => State switch
    {
        SessionState.Waiting => "\uE897", SessionState.Done => "\uE73E", SessionState.Failed => "\uE8C9", _ => "",
    };
    public bool HasState => StateIcon != "";
    public Brush AgentBrush => Palette.ForText(Palette.For(Agent));
    public Brush Tint => Palette.Tint(Agent);
    public Brush Brush => Palette.ForText(BaseBrush);
    private Brush BaseBrush => State switch
    {
        SessionState.Waiting => Palette.Waiting, SessionState.Done => Palette.Done, SessionState.Failed => Palette.Failed,
        _ => Palette.For(Agent),
    };
    public string Status => State switch
    {
        SessionState.Idle => Tr("Sẵn sàng", "Ready"), SessionState.Waiting => Tr("Chờ bạn", "Waiting for you"), SessionState.Failed => Tr("Lỗi", "Error"),
        SessionState.Done => BackgroundTasks > 0 ? Tr($"Còn {BackgroundTasks} tác vụ nền", $"{BackgroundTasks} in background") : Tr("Đã xong", "Done"),
        _ => StartedAt is { } start ? Tr($"Đang chạy {Format.Elapsed(DateTime.Now - start)}", $"Running {Format.Elapsed(DateTime.Now - start)}") : Tr("Đang chạy", "Running"),
    };
    public bool HasTasks => TasksTotal > 0;
    public string Progress => HasTasks ? Tr($"{TasksDone}/{TasksTotal} task", $"{TasksDone}/{TasksTotal} tasks") : "";
    public double ProgressValue => HasTasks ? (double)TasksDone / TasksTotal : 0;
    /// <summary>Mỗi đoạn một task; quá nhiều task thì gộp để đoạn không quá vụn.</summary>
    public IEnumerable<Brush> Steps
    {
        get
        {
            var count = Math.Min(TasksTotal, 12);
            return Enumerable.Range(0, count).Select(i => i < (int)(ProgressValue * count + 1e-9) ? Brush : Brushes.Transparent);
        }
    }
}

internal sealed partial record SessionAlert
{
    public string StateIcon => Kind switch
    {
        AlertKind.NeedsInput => "\uE897", AlertKind.Failed => "\uE8C9", _ => "\uE73E",
    };
    public bool HasState => true;
    public Brush AgentBrush => Palette.ForText(Palette.For(Agent));
    public Brush Tint => Palette.Tint(Agent);
    public Brush Brush => Palette.ForText(Kind switch
    {
        AlertKind.NeedsInput => Palette.Waiting, AlertKind.Failed => Palette.Failed, AlertKind.Done => Palette.Done, _ => Palette.For(Agent),
    });
    public bool CanOpen => Origin is not null;
}

internal sealed partial record HistoryItem
{
    public ImageSource? Icon => Toast is null ? null : AppLookup.Icon(Toast.App);
    public bool IsAlert => Alert is not null;
    public bool IsPlain => !IsAlert && Icon is null;
}

internal sealed record NetworkDetail(string Label, string Value, bool HasLine);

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
        [Cpu] = Make(0x0B, 0x78, 0xBE), [Gpu] = Make(0x3E, 0x8E, 0x1E), [Memory] = Make(0xB8, 0x74, 0x00),
    };

    private static SolidColorBrush Make(byte r, byte g, byte b)
    {
        var brush = new SolidColorBrush(Color.FromRgb(r, g, b));
        brush.Freeze();
        return brush;
    }

    public static Brush For(Agent agent) => agent == Agent.Claude ? Claude : Hermes;

    public static Brush ForText(Brush brush) => Theme.IsTaskbarDark ? brush : OnLight[brush];

    /// <summary>Nền nhạt của ảnh đại diện.</summary>
    public static Brush Tint(Agent agent) => new SolidColorBrush(Fade(ForText(For(agent)), Theme.IsTaskbarDark ? (byte)0x2E : (byte)0x1F));

    public static Color Fade(Brush brush, byte alpha)
    {
        var color = ((SolidColorBrush)brush).Color;
        return Color.FromArgb(alpha, color.R, color.G, color.B);
    }
}

/// <summary>Dữ liệu mà cả thanh nhỏ lẫn bảng cùng hiện.</summary>
internal sealed class AppModel : INotifyPropertyChanged
{
    public const int Capacity = 30;
    private readonly List<double> cpu = [], gpu = [], memory = [], down = [], up = [];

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
        ? Tr("Kết nối để thấy phiên và thông báo của trợ lý ở đây.", "Connect to see assistant sessions and notifications here.")
        : Tr("Chưa có phiên nào. Phiên đang mở sẵn có thể cần khởi động lại.", "No sessions yet. Sessions that were already open may need a restart."));

    public void SetConnections(bool claude, bool hermes, bool hasHermes, string? error)
    {
        (IsClaudeConnected, IsHermesConnected, HasHermes, ConnectionError) = (claude, hermes, hasHermes, error);
        Changed();
    }
    public string CpuText => Format.Percent(Snapshot.Cpu);
    public string GpuText => Format.Percent(Snapshot.Gpu);
    public string MemoryText => Format.Percent(Snapshot.Memory);
    public string DownText => Format.Rate(Snapshot.Down);
    public string UpText => Format.Rate(Snapshot.Up);
    public string BatteryText => Snapshot.Battery is { } level ? Format.Percent(level) : "";
    /// <summary>Segoe Fluent Icons có sẵn 11 mức pin cho mỗi kiểu.</summary>
    public string BatteryIcon => Snapshot.Battery is not { } level ? "" : ((char)((int)Math.Round(Math.Clamp(level, 0, 1) * 10) switch
    {
        var n when !Snapshot.IsPluggedIn => n < 10 ? 0xE850 + n : 0xE83F,
        10 => 0xEA93, 9 => 0xE83E, var n => 0xE85A + n,
    })).ToString();
    public Brush CpuBrush => Palette.ForText(Palette.Cpu);
    public Brush GpuBrush => Palette.ForText(Palette.Gpu);
    public Brush MemoryBrush => Palette.ForText(Palette.Memory);
    public Brush ClaudeBrush => Palette.ForText(Palette.Claude);
    public Brush HermesBrush => Palette.ForText(Palette.Hermes);
    public Brush ClaudeTint => Palette.Tint(Agent.Claude);
    public Brush HermesTint => Palette.Tint(Agent.Hermes);
    public double CpuBar => Bar(Snapshot.Cpu);
    public double GpuBar => Bar(Snapshot.Gpu);
    public double MemoryBar => Bar(Snapshot.Memory);
    public IReadOnlyList<double> CpuHistory => [.. cpu];
    public IReadOnlyList<double> GpuHistory => [.. gpu];
    public IReadOnlyList<double> MemoryHistory => [.. memory];

    // MARK: Mạng

    public NetworkStatus Network { get; private set; } = new(null, [], Connectivity.Unknown);
    public NetworkTools Tools { get; } = new();
    private NetworkEvent? networkEvent;
    private bool reportsNetwork = true;

    public AppModel() => Tools.PropertyChanged += (_, _) => Changed();

    public void Show(NetworkStatus status)
    {
        Network = status;
        NetworkDetails = Details(status);
        Changed();
    }

    /// <summary>Tin vừa xảy ra, hiện ở thanh nhỏ một lúc rồi thôi (null).</summary>
    public void Show(NetworkEvent? change) { networkEvent = change; Changed(); }
    /// <summary>Tắt thì thanh nhỏ không nhắc gì về mạng; tab Mạng vẫn đủ.</summary>
    public bool ReportsNetwork { set { reportsNetwork = value; Changed(); } }

    public string NetworkName => Network.Link?.Kind switch
    {
        null => Network.Connectivity == Connectivity.Unknown ? Tr("Đang đọc", "Reading") : Tr("Không có mạng", "No network"),
        var kind => KindName(kind.Value),
    };
    public string NetworkSummary => Network.Connectivity switch
    {
        Connectivity.None => Tr("Máy chưa nối vào mạng nào", "This PC is not connected to any network"), Connectivity.Portal => Tr("Mạng này đòi đăng nhập trên trang web", "This network needs you to sign in on a web page"),
        Connectivity.Limited => Tr("Đã nối nhưng không ra được Internet", "Connected, but there is no Internet"), Connectivity.Full => Tr("Có Internet", "Internet is working"),
        _ => Network.Link is null ? "" : Tr("Đã kết nối", "Connected"),
    };
    public string NetworkIcon => Network.Link is null && Network.HasProblem ? "\uF384" : Network.HasProblem ? "\uE7BA" : KindIcon(Network.Link?.Kind);
    public Brush NetworkBrush => Palette.ForText(Network.Connectivity switch
    {
        Connectivity.None => Palette.Failed, Connectivity.Portal or Connectivity.Limited => Palette.Waiting, _ => Palette.Cpu,
    });
    public string VpnText => string.Join(", ", Network.Vpns);
    public bool HasVpn => Network.Vpns.Count > 0;
    public bool NeedsLogin => Network.Connectivity == Connectivity.Portal;
    /// <summary>Dựng một lần mỗi khi mạng đổi, để danh sách không phải vẽ lại theo nhịp số liệu.</summary>
    public IReadOnlyList<NetworkDetail> NetworkDetails { get; private set; } = [];
    /// <summary>Danh sách Wi-Fi mở ra thì thay chỗ phần chi tiết, để bảng không quá cao.</summary>
    public bool ShowsNetworkDetails => NetworkDetails.Count > 0 && !Tools.ShowsWifiList;
    public IReadOnlyList<double> DownHistory => Relative(down);
    public IReadOnlyList<double> UpHistory => Relative(up);
    public Brush UpBrush => Palette.ForText(Palette.Hermes);

    /// <summary>So với đỉnh trong khoảng đang xem; sàn 100 KB/s để mạng rảnh không trông như bận.</summary>
    private static IReadOnlyList<double> Relative(List<double> values)
    {
        var peak = Math.Max(100_000, values.Count > 0 ? values.Max() : 0);
        return [.. values.Select(value => value / peak)];
    }

    private static IReadOnlyList<NetworkDetail> Details(NetworkStatus status)
    {
        if (status.Link is not { } link) return [];
        (string Label, string? Value)[] rows =
        [
            (Tr("Địa chỉ IP", "IP address"), link.Address), ("Router", link.Router), ("DNS", link.Dns),
            (Tr("Tốc độ liên kết Wi-Fi", "Wi-Fi link speed"), link.WifiRate is { } rate ? $"{rate:0} Mb/s" : null),
        ];
        return [.. rows.Where(row => row.Value is not null).Select((row, i) => new NetworkDetail(row.Label, row.Value!, i > 0))];
    }

    private static string KindName(LinkKind kind) => kind switch { LinkKind.Wifi => "Wi-Fi", LinkKind.Ethernet => Tr("Mạng dây", "Ethernet"), _ => Tr("Mạng khác", "Other network") };
    private static string KindIcon(LinkKind? kind) => kind switch { LinkKind.Wifi => "\uE701", LinkKind.Ethernet => "\uE839", _ => "\uE774" };

    /// <summary>Tin vừa xảy ra được ưu tiên; sau đó chỉ còn sự cố là ở lại.</summary>
    private (string Icon, string Text, Brush Brush)? StripNetwork => !reportsNetwork ? null : networkEvent switch
    {
        { Change: NetworkChange.Connected } e => (KindIcon(e.Kind), Tr($"Đã nối {KindName(e.Kind)}", $"{KindName(e.Kind)} connected"), Palette.Done),
        { Change: NetworkChange.Online } => ("\uE73E", Tr("Đã có Internet", "Internet is back"), Palette.Done),
        { Change: NetworkChange.VpnUp } e => ("\uE72E", Tr($"Đã bật {e.Vpn}", $"{e.Vpn} on"), Palette.Cpu),
        { Change: NetworkChange.VpnDown } e => ("\uE785", Tr($"Đã tắt {e.Vpn}", $"{e.Vpn} off"), Palette.Waiting),
        _ => Network.Connectivity switch
        {
            Connectivity.None => (NetworkIcon, Tr("Mất mạng", "Offline"), Palette.Failed),
            Connectivity.Portal => (NetworkIcon, Tr("Cần đăng nhập", "Sign-in needed"), Palette.Waiting),
            Connectivity.Limited => (NetworkIcon, Tr("Không có Internet", "No Internet"), Palette.Waiting),
            _ => null,
        },
    };
    public bool HasStripNetwork => StripNetwork is not null;
    public bool HasNoStripNetwork => !HasStripNetwork;
    public string StripNetworkIcon => StripNetwork?.Icon ?? "";
    public string StripNetworkText => StripNetwork?.Text ?? "";
    public Brush? StripNetworkBrush => StripNetwork is { } item ? Palette.ForText(item.Brush) : null;

    public string StripText => First is { } session
        ? session.State switch { SessionState.Waiting => Tr("Chờ bạn", "Waiting for you"), SessionState.Failed => Tr("Dừng vì lỗi", "Stopped"), SessionState.Done => Tr("Đã xong", "Done"),
            SessionState.Idle => Tr("Sẵn sàng", "Ready"), _ => session.HasTasks ? session.Progress : Tr("Đang chạy", "Running") }
        : "";
    private static double Bar(double? value) => Math.Max(5, 20 * (value ?? 0));

    public void Apply(Snapshot next)
    {
        Snapshot = next;
        Append(cpu, next.Cpu);
        Append(gpu, next.Gpu);
        Append(memory, next.Memory);
        Append(down, next.Down);
        Append(up, next.Up);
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

    public void Refresh() { history.Touch(); Changed(); }

    /// <summary>Màu chữ phụ thuộc giao diện sáng/tối nên phải đọc lại.</summary>
    public void ThemeChanged()
    {
        Sessions = [.. Sessions.Select(session => session with { })];
        Refresh();
    }

    /// <summary>Tên rỗng: mọi thuộc tính đều có thể đã đổi.</summary>
    private void Changed() => PropertyChanged?.Invoke(this, new(""));
}
