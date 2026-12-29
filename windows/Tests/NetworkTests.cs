// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Net.NetworkInformation;
using LappgNotch;
using Xunit;
using NetworkChange = LappgNotch.NetworkChange;

public class NetworkTests
{
    private static readonly NetworkCard
        Wifi = new(5, "Wi-Fi", "Intel Wi-Fi 6", NetworkInterfaceType.Wireless80211, 780_000_000, ["fe80::1%5", "192.168.1.20"], ["fe80::9", "192.168.1.1"], ["1.1.1.1", "8.8.8.8", "9.9.9.9"]),
        Cable = new(7, "Ethernet", "Realtek", NetworkInterfaceType.Ethernet, 1_000_000_000, ["10.0.0.5"], ["10.0.0.1"], ["10.0.0.1"]),
        Tailscale = new(9, "Tailscale", "Tailscale Tunnel", (NetworkInterfaceType)53, 0, ["100.64.0.2"], [], ["100.100.100.100"]),
        Teredo = new(3, "Teredo", "Teredo Tunneling", NetworkInterfaceType.Tunnel, 0, ["2001:0:1::1", "fe80::2"], [], []);

    [Fact]
    public void SplitTunnelVpnKeepsWifiAsPrimary()
    {
        var status = NetworkStatus.From([Teredo, Tailscale, Wifi], 5);
        Assert.Equal(new NetworkLink(5, LinkKind.Wifi, "192.168.1.20", "192.168.1.1", "1.1.1.1, 8.8.8.8", 780), status.Link);
        Assert.Equal(["Tailscale"], status.Vpns);
        Assert.False(status.HasProblem);
    }

    [Fact]
    public void FullTunnelVpnFindsTheRealCardBelow()
    {
        var status = NetworkStatus.From([Tailscale, Wifi, Cable], 9);
        Assert.Equal((7, LinkKind.Ethernet, "100.100.100.100"), (status.Link!.Index, status.Link.Kind, status.Link.Dns));
        Assert.Equal(["Tailscale"], status.Vpns);
    }

    [Fact]
    public void DialUpIsALinkNotAVpn()
    {
        var status = NetworkStatus.From([new(4, "PPPoE", "WAN Miniport", NetworkInterfaceType.Ppp, 0, ["203.0.113.4"], [], [])], 4);
        Assert.Equal((LinkKind.Other, 0), (status.Link!.Kind, status.Vpns.Count));
    }

    [Fact]
    public void NoRouteMeansOffline()
    {
        Assert.Equal(NetworkStatus.Offline, NetworkStatus.From([Wifi], null));
        Assert.Equal(NetworkStatus.Offline, NetworkStatus.From([Cable with { Addresses = ["169.254.3.4"], Gateways = [] }], 7));
    }

    [Theory]
    [InlineData(200, "Microsoft Connect Test", Connectivity.Full)]
    [InlineData(200, "<html>Mời đăng nhập</html>", Connectivity.Portal)]
    [InlineData(302, "", Connectivity.Portal)]
    [InlineData(511, "", Connectivity.Portal)]
    [InlineData(502, "", Connectivity.Limited)]
    public void TellsInternetFromLoginPage(int status, string body, Connectivity expected) =>
        Assert.Equal(expected, NetworkStatus.Evaluate(status, body));

    [Fact]
    public void ReportsOneEventPerSettledChange()
    {
        static NetworkStatus At(int? index, Connectivity connectivity, params string[] vpns) =>
            new(index is { } i ? new(i, i == 5 ? LinkKind.Wifi : LinkKind.Ethernet) : null, vpns, connectivity);
        var filter = new NetworkEventFilter();
        var events = new[]
        {
            At(5, Connectivity.Unknown), // mẫu đầu chỉ làm mốc
            At(5, Connectivity.Full), At(5, Connectivity.Full, "Tailscale"), At(5, Connectivity.Limited, "Tailscale"), At(5, Connectivity.Full, "Tailscale"),
            At(5, Connectivity.Full), At(7, Connectivity.Full), At(null, Connectivity.None), At(null, Connectivity.None), At(5, Connectivity.Portal), At(5, Connectivity.Full),
        }.Select(filter.Next).Select(e => e?.Change);
        Assert.Equal([null, null, NetworkChange.VpnUp, NetworkChange.NoInternet, NetworkChange.Online, NetworkChange.VpnDown,
            NetworkChange.Connected, NetworkChange.Disconnected, null, NetworkChange.NeedsLogin, NetworkChange.Online], events);
    }
}
