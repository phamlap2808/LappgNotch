// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Net.Http;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Windows.Threading;

namespace LappgNotch;

/// <summary>
/// Theo dõi kết nối mạng. Chỉ đọc; việc đổi mạng nằm ở NetworkTools. Tạo và gọi trên luồng giao diện.
/// Cách tổ chức học từ NetworkManager (cổng chính, mức kết nối, bộ phát sự kiện), mã viết riêng.
/// </summary>
internal sealed class NetworkMonitor : IDisposable
{
    private const string ProbeUrl = "http://www.msftconnecttest.com/connecttest.txt";
    /// <summary>Phải là HTTP để mạng chuyển hướng được sang trang đăng nhập của nó.</summary>
    public const string LoginUrl = "http://www.msftconnecttest.com/redirect";

    private readonly Dispatcher dispatcher = Dispatcher.CurrentDispatcher;
    private readonly Action<NetworkStatus> onChange;
    private readonly Action<NetworkEvent> onEvent;
    private readonly NetworkEventFilter filter = new();
    private readonly DispatcherTimer poll, settle;
    private int ticksLeft;
    private bool isReading, needsReading, checksInternet;
    private CancellationTokenSource? checking;
    private NetworkStatus? fake;

    public NetworkStatus Status { get; private set; } = new(null, [], Connectivity.Unknown);

    public NetworkMonitor(bool checksInternet, Action<NetworkStatus> onChange, Action<NetworkEvent> onEvent)
    {
        (this.checksInternet, this.onChange, this.onEvent) = (checksInternet, onChange, onEvent);
        // Đếm nhịp thay vì đếm giờ: máy ngủ dậy chỉ mất một nhịp, nên vẫn đợi đủ cho Wi-Fi nối lại.
        settle = new(TimeSpan.FromMilliseconds(500), DispatcherPriority.Background, (_, _) => Settle(), dispatcher);
        settle.Stop();
        // Windows báo khi địa chỉ đổi, nhưng không báo khi chỉ đường đi đổi (VPN đổi chế độ).
        poll = new(TimeSpan.FromSeconds(10), DispatcherPriority.Background, (_, _) => Refresh(), dispatcher);
        System.Net.NetworkInformation.NetworkChange.NetworkAddressChanged += OnAddressChanged;
        Refresh();
    }

    public void Dispose()
    {
        System.Net.NetworkInformation.NetworkChange.NetworkAddressChanged -= OnAddressChanged;
        poll.Stop();
        settle.Stop();
        checking?.Cancel();
    }

    private void OnAddressChanged(object? sender, EventArgs e) => dispatcher.BeginInvoke(Refresh);

    /// <summary>Tải một trang nhỏ của Microsoft để biết có ra được Internet thật không.</summary>
    public bool ChecksInternet
    {
        get => checksInternet;
        set
        {
            if (checksInternet == value) return;
            checksInternet = value;
            if (!value && Status.Link is not null) Publish(Status with { Connectivity = Connectivity.Unknown });
            StartChecking();
        }
    }

    /// <summary>Chỉ dùng khi tự kiểm tra: đặt một trạng thái giả, null để quay lại mạng thật.</summary>
    internal NetworkStatus? Fake
    {
        set
        {
            fake = value;
            checking?.Cancel();
            if (value is null) Refresh(); else Publish(value);
        }
    }

    // MARK: Trạng thái

    private async void Refresh()
    {
        if (isReading) { needsReading = true; return; }
        isReading = true;
        try
        {
            do
            {
                needsReading = false;
                // Liệt kê card có thể mất hàng chục mili giây nên không làm ở luồng giao diện.
                var next = await Task.Run(Read);
                if (fake is null && next is not null) Apply(next);
            }
            while (needsReading);
        }
        finally { isReading = false; }
    }

    private void Apply(NetworkStatus next)
    {
        var isSameNetwork = next.Link is { } link && Status.Link is { } old && (link.Index, link.Router) == (old.Index, old.Router);
        if (isSameNetwork) next = next with { Connectivity = Status.Connectivity };
        var hasChanged = next.Identity != Status.Identity;
        Publish(next);
        if (hasChanged) StartChecking();
    }

    private void Publish(NetworkStatus next)
    {
        var hasChanged = next.Identity != Status.Identity || next.Connectivity != Status.Connectivity;
        if (!hasChanged && next.Link?.WifiRate == Status.Link?.WifiRate) return;
        Status = next;
        onChange(next);
        if (!hasChanged) return;
        // Đổi mạng là một chuỗi thay đổi nhỏ; đợi yên rồi mới báo, để đứt một nhịp không thành báo động.
        ticksLeft = next.Link is null ? 8 : 3;
        settle.Stop();
        settle.Start();
    }

    private void Settle()
    {
        if (--ticksLeft > 0) return;
        settle.Stop();
        if (filter.Next(Status) is { } change) onEvent(change);
    }

    /// <summary>null khi Windows đang đổi danh sách card giữa chừng: giữ trạng thái cũ, lần sau đọc lại.</summary>
    private static NetworkStatus? Read()
    {
        try { return NetworkStatus.From([.. Cards()], Primary()); }
        catch (NetworkInformationException) { return null; }
    }

    private static IEnumerable<NetworkCard> Cards()
    {
        foreach (var card in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (card.OperationalStatus != OperationalStatus.Up || card.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
            var ip = card.GetIPProperties();
            int index;
            if (card.Supports(NetworkInterfaceComponent.IPv4)) index = ip.GetIPv4Properties().Index;
            else if (card.Supports(NetworkInterfaceComponent.IPv6)) index = ip.GetIPv6Properties().Index;
            else continue;
            yield return new(index, card.Name, card.Description, card.NetworkInterfaceType, card.Speed,
                [.. ip.UnicastAddresses.Select(address => address.Address.ToString())],
                [.. ip.GatewayAddresses.Select(gateway => gateway.Address.ToString()).Where(gateway => gateway is not ("0.0.0.0" or "::"))],
                [.. ip.DnsAddresses.Select(address => address.ToString()).Where(address => !address.StartsWith("fec0:"))]);
        }
    }

    /// <summary>Hỏi bảng định tuyến xem gói tin ra Internet sẽ đi cổng nào. Không gửi gì ra mạng.</summary>
    internal static unsafe int? Primary()
    {
        var address = stackalloc byte[28]; // SOCKADDR_IN hoặc SOCKADDR_IN6
        foreach (var (target, family) in new[] { ("1.1.1.1", AddressFamily.InterNetwork), ("2606:4700:4700::1111", AddressFamily.InterNetworkV6) })
        {
            new Span<byte>(address, 28).Clear();
            *(ushort*)address = (ushort)family;
            var bytes = System.Net.IPAddress.Parse(target).GetAddressBytes();
            bytes.CopyTo(new Span<byte>(address + (bytes.Length == 4 ? 4 : 8), bytes.Length));
            if (Native.GetBestInterfaceEx(address, out var index) == 0) return (int)index;
        }
        return null;
    }

    // MARK: Kiểm tra Internet

    private async void StartChecking()
    {
        checking?.Cancel();
        if (!checksInternet || Status.Link is null || fake is not null) return;
        var stop = checking = new();
        try
        {
            await Task.Delay(1000, stop.Token);
            while (true)
            {
                var result = await Probe(stop.Token);
                if (result == Connectivity.Limited) // một gói lạc không đủ để kết luận mất Internet
                {
                    await Task.Delay(3000, stop.Token);
                    result = await Probe(stop.Token);
                }
                stop.Token.ThrowIfCancellationRequested();
                Publish(Status with { Connectivity = result });
                await Task.Delay(TimeSpan.FromSeconds(result == Connectivity.Full ? 300 : 20), stop.Token);
            }
        }
        catch (OperationCanceledException) { }
    }

    internal static async Task<Connectivity> Probe(CancellationToken stop, int seconds = 10)
    {
        // Mỗi lần một kết nối mới, không cookie; bị chuyển hướng tức là gặp trang đăng nhập nên không đi theo.
        using var handler = new SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false };
        using var client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(seconds), MaxResponseContentBufferSize = 1 << 20 };
        try
        {
            using var response = await client.GetAsync(ProbeUrl, stop);
            return NetworkStatus.Evaluate((int)response.StatusCode, await response.Content.ReadAsStringAsync(stop));
        }
        catch (HttpRequestException) { return Connectivity.Limited; }
        catch (OperationCanceledException) when (!stop.IsCancellationRequested) { return Connectivity.Limited; } // quá giờ
    }
}
