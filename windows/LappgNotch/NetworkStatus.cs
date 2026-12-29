// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Net.NetworkInformation;

namespace LappgNotch;

/// <summary>Kết nối này ra tới đâu. Cách chia theo NetworkManager. Unknown: chưa kiểm tra, coi như dùng được.</summary>
public enum Connectivity { Unknown, None, Portal, Limited, Full }

public enum LinkKind { Wifi, Ethernet, Other }

/// <summary>Một card mạng đang bật, đã rút gọn còn những gì app cần.</summary>
public sealed record NetworkCard(
    int Index, string Name, string Description, NetworkInterfaceType Type, long Speed,
    IReadOnlyList<string> Addresses, IReadOnlyList<string> Gateways, IReadOnlyList<string> Dns)
{
    /// <summary>WireGuard, Tailscale và nhiều VPN khác dùng loại 53 (propVirtual), .NET không đặt tên cho nó.</summary>
    public bool IsTunnel => Type is NetworkInterfaceType.Ppp or NetworkInterfaceType.Tunnel or (NetworkInterfaceType)53
        || Description.Contains("TAP-", StringComparison.OrdinalIgnoreCase);

    public LinkKind Kind => Type switch
    {
        NetworkInterfaceType.Wireless80211 => LinkKind.Wifi,
        NetworkInterfaceType.Ethernet or NetworkInterfaceType.GigabitEthernet => LinkKind.Ethernet,
        _ => LinkKind.Other,
    };

    /// <summary>Đường hầm nội bộ của Windows (Teredo) chỉ có địa chỉ tự gán, không phải VPN.</summary>
    public string? Address => Addresses.FirstOrDefault(a => !IsSelfAssigned(a) && a.Contains('.')) ?? Addresses.FirstOrDefault(a => !IsSelfAssigned(a));

    private static bool IsSelfAssigned(string address) =>
        address.StartsWith("fe80:", StringComparison.OrdinalIgnoreCase) || address.StartsWith("169.254.")
        || address.StartsWith("2001:0:", StringComparison.OrdinalIgnoreCase);
}

public sealed record NetworkLink(int Index, LinkKind Kind, string? Address = null, string? Router = null, string? Dns = null, double? WifiRate = null);

public sealed record NetworkStatus(NetworkLink? Link, IReadOnlyList<string> Vpns, Connectivity Connectivity)
{
    public static readonly NetworkStatus Offline = new(null, [], Connectivity.None);

    public bool HasProblem => Connectivity is Connectivity.None or Connectivity.Portal or Connectivity.Limited;

    /// <summary>Danh sách VPN so theo nội dung. Bỏ tốc độ Wi-Fi vì nó dao động liên tục, không phải đổi mạng.</summary>
    public string Identity => $"{(Link is null ? null : Link with { WifiRate = null })}|{string.Join('|', Vpns)}";

    /// <summary>`primary` là cổng Windows đang chọn để ra Internet; null khi không có đường ra nào.</summary>
    public static NetworkStatus From(IReadOnlyList<NetworkCard> cards, int? primary)
    {
        if (cards.FirstOrDefault(card => card.Index == primary) is not { } best) return Offline;
        var carrier = best;
        if (best.IsTunnel)
        {
            // VPN giữ đường chính thì tìm card thật bên dưới. Không có card nào như vậy thì đây là
            // kết nối quay số (PPPoE), tự nó là đường ra mạng.
            carrier = cards.Where(card => !card.IsTunnel && card.Gateways.Count > 0).OrderBy(card => card.Kind == LinkKind.Ethernet ? 0 : 1).FirstOrDefault() ?? best;
        }
        // Rút router ra thì Windows vẫn có thể giữ card với địa chỉ tự gán.
        else if (best.Kind != LinkKind.Other && best.Gateways.Count == 0) return Offline;

        var link = new NetworkLink(carrier.Index, carrier.IsTunnel ? LinkKind.Other : carrier.Kind, carrier.Address,
            carrier.Gateways.FirstOrDefault(g => g.Contains('.')) ?? carrier.Gateways.FirstOrDefault(),
            best.Dns.Count > 0 ? string.Join(", ", best.Dns.Take(2)) : null,
            carrier.Kind == LinkKind.Wifi && carrier.Speed > 0 ? carrier.Speed / 1e6 : null);
        var vpns = cards.Where(card => card.IsTunnel && card != carrier && card.Address is not null).Select(card => card.Name).Order().ToList();
        return new(link, vpns, Connectivity.Unknown);
    }

    /// <summary>Đọc câu trả lời của trang kiểm tra. Mạng có trang đăng nhập sẽ trả lời thay cho trang thật.</summary>
    public static Connectivity Evaluate(int status, string body) => status switch
    {
        200 when body.Trim() == "Microsoft Connect Test" => Connectivity.Full,
        >= 500 and not 511 => Connectivity.Limited, // 511: mạng đòi đăng nhập
        _ => Connectivity.Portal,
    };
}

public enum NetworkChange { Connected, Disconnected, NeedsLogin, NoInternet, Online, VpnUp, VpnDown }

public sealed record NetworkEvent(NetworkChange Change, LinkKind Kind = LinkKind.Other, string Vpn = "");

/// <summary>So hai trạng thái đã ổn định và chọn một điều đáng báo nhất.</summary>
public sealed class NetworkEventFilter
{
    private NetworkStatus? last;

    public NetworkEvent? Next(NetworkStatus status)
    {
        var old = last;
        last = status;
        if (old is null) return null;
        if (status.Link is not { } link) return old.Link is null ? null : new(NetworkChange.Disconnected);
        if (status.Connectivity != old.Connectivity)
        {
            if (status.Connectivity == Connectivity.Portal) return new(NetworkChange.NeedsLogin);
            if (status.Connectivity == Connectivity.Limited) return new(NetworkChange.NoInternet);
        }
        if (old.Link?.Index != link.Index) return new(NetworkChange.Connected, link.Kind);
        if (status.Connectivity == Connectivity.Full && old.Connectivity is (Connectivity.Limited or Connectivity.Portal)) return new(NetworkChange.Online);
        if (status.Vpns.Except(old.Vpns).FirstOrDefault() is { } up) return new(NetworkChange.VpnUp, Vpn: up);
        if (old.Vpns.Except(status.Vpns).FirstOrDefault() is { } down) return new(NetworkChange.VpnDown, Vpn: down);
        return null;
    }
}
