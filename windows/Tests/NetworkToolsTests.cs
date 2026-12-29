// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Buffers.Binary;
using System.Text;
using System.Text.Json;
using System.Xml.Linq;
using LappgNotch;
using Xunit;
using NetworkChange = LappgNotch.NetworkChange;

public sealed class NetworkToolsTests : IDisposable
{
    private readonly string checkpoint = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString(), "checkpoint.json");
    private static readonly NetworkSettings Office = new(new("10.0.0.5", "255.255.255.0", "10.0.0.1"), "10.0.0.2,10.0.0.3");
    private NetworkSettings current = new();

    public void Dispose() { if (Path.GetDirectoryName(checkpoint) is { } folder && Directory.Exists(folder)) Directory.Delete(folder, true); }

    private ProfileSwitcher Switcher(Func<Connectivity> check, Func<NetworkSettings, bool>? accepts = null) =>
        new(checkpoint, _ => current, (_, next) => { current = next; return accepts?.Invoke(next) ?? true; }, check, () => { });

    [Fact]
    public void ValidatesSettings()
    {
        Assert.Null(Office.Problem);
        Assert.Null(new NetworkSettings().Problem);
        Assert.NotNull((Office with { Dns = "" }).Problem);
        Assert.Null((Office with { Dns = "" }).Malformed);
        foreach (var bad in new[] { "1", "1.1.1", "01.1.1.1", "x name=2", "::1" }) Assert.NotNull(new NetworkSettings(null, bad).Problem);
        Assert.NotNull((Office with { Manual = Office.Manual! with { Mask = "255.0.255.0" } }).Problem);
    }

    [Fact]
    public void RunsOnlyNeededCommands()
    {
        Assert.Empty(Office.Commands(Office, 7));
        Assert.Equal(["interface ipv4 set address name=7 source=static address=10.0.0.5 mask=255.255.255.0 gateway=10.0.0.1",
            "interface ipv4 set dnsservers name=7 source=static address=10.0.0.2 validate=no", "interface ipv4 add dnsservers name=7 address=10.0.0.3 index=2 validate=no"],
            Office.Commands(new(), 7).Select(command => string.Join(' ', command)));
        Assert.Equal(["interface ipv4 set address name=7 source=dhcp", "interface ipv4 set dnsservers name=7 source=dhcp"],
            new NetworkSettings().Commands(Office, 7).Select(command => string.Join(' ', command)));
    }

    [Fact]
    public void RefusesSettingsItCannotRestore()
    {
        Assert.Equal(new(null, "1.1.1.1,8.8.8.8"), NetworkSettings.Parse(true, [], [], [], "1.1.1.1 8.8.8.8"));
        Assert.Equal(Office, NetworkSettings.Parse(false, ["10.0.0.5"], ["255.255.255.0"], ["10.0.0.1"], "10.0.0.2,10.0.0.3"));
        Assert.Null(NetworkSettings.Parse(false, ["10.0.0.5", "10.0.0.6"], ["255.0.0.0", "255.0.0.0"], [], ""));
    }

    [Fact]
    public void KeepsWorkingProfileAndRollsBackBrokenOne()
    {
        Assert.Equal(ProfileResult.Done, Switcher(() => Connectivity.Full).Apply("Wi-Fi", Office));
        Assert.Equal(Office, current);
        current = new();
        Assert.Equal(ProfileResult.RolledBack, Switcher(() => current.Manual is null ? Connectivity.Full : Connectivity.Limited).Apply("Wi-Fi", Office));
        Assert.Equal(new(), current);
        // Trước đó đã không có Internet: chỉ hoàn tác khi mất hẳn kết nối.
        Assert.Equal(ProfileResult.RolledBack, Switcher(() => current.Manual is null ? Connectivity.Limited : Connectivity.None).Apply("Wi-Fi", Office));
        Assert.Equal(ProfileResult.Failed, Switcher(() => Connectivity.Full, next => next.Manual is null).Apply("Wi-Fi", Office));
        Assert.Equal(new(), current);
        Assert.False(File.Exists(checkpoint));
    }

    [Fact]
    public void RestoresAfterACrash()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(checkpoint)!);
        File.WriteAllText(checkpoint, JsonSerializer.Serialize(new NetworkCheckpoint("Wi-Fi", new(null, "9.9.9.9"))));
        current = Office;
        Assert.Equal(ProfileResult.NotRestored, Switcher(() => Connectivity.Full, _ => false).Restore());
        Assert.True(File.Exists(checkpoint)); // chưa trả lại được thì còn giữ để thử lần nữa
        Assert.Equal(ProfileResult.Done, Switcher(() => Connectivity.Full).Restore());
        Assert.Equal(new(null, "9.9.9.9"), current);
        File.WriteAllText(checkpoint, "{}");
        Assert.Equal(ProfileResult.NotRestored, Switcher(() => Connectivity.Full).Restore());
    }

    [Fact]
    public void ReadsWifiList()
    {
        static byte[] Item(string name, int signal, bool isSecure, int auth, int flags, string profile = "")
        {
            var item = new byte[628];
            Encoding.Unicode.GetBytes(profile).CopyTo(item, 0);
            var ssid = Encoding.UTF8.GetBytes(name);
            ssid.CopyTo(item, 516);
            foreach (var (offset, value) in new[] { (512, ssid.Length), (604, signal), (608, isSecure ? 1 : 0), (612, auth), (620, flags) })
                BinaryPrimitives.WriteInt32LittleEndian(item.AsSpan(offset), value);
            return item;
        }
        byte[] list = [5, 0, 0, 0, 0, 0, 0, 0, .. Item("Quán cà phê", 90, false, 1, 0), .. Item("Nhà", 40, true, 9, 0), .. Item("Nhà", 60, true, 9, 3, "Nhà 2"),
            .. Item("", 99, true, 7, 0), .. Item("Công ty", 70, true, 6, 2, "Công ty")];
        Assert.Equal([new("Nhà", 60, WifiSecurity.Password, true, true, true, "Nhà 2"), new("Công ty", 70, WifiSecurity.Enterprise, true, false, false, "Công ty"),
            new("Quán cà phê", 90, WifiSecurity.Open, false)], WifiNetwork.Parse(list));
        Assert.Empty(WifiNetwork.Parse([9, 0, 0, 0, 0, 0, 0, 0])); // số đếm lớn hơn dữ liệu
    }

    [Fact]
    public void WritesValidWifiProfile()
    {
        var xml = XDocument.Parse(new WifiNetwork("A&B <1>", 50, WifiSecurity.Password, false).ProfileXml("m<ật>&\"khẩu"));
        string Value(string name) => xml.Descendants().First(node => node.Name.LocalName == name).Value;
        Assert.Equal(("A&B <1>", "WPA2PSK", "m<ật>&\"khẩu", "412642"), (Value("name"), Value("authentication"), Value("keyMaterial"), Value("hex")[..6]));
    }

    [Fact]
    public void DescribesEventsLikeNetworkManager()
    {
        var status = new NetworkStatus(new(5, LinkKind.Wifi, "192.168.1.20", "192.168.1.1"), [], Connectivity.Full);
        var (action, details) = NetworkScripts.Describe(new(NetworkChange.VpnUp, Vpn: "A & B"), status);
        Assert.Equal(("vpn-up", "A & B", "FULL", "192.168.1.1"), (action, details["CONNECTION_ID"], details["CONNECTIVITY_STATE"], details["IP4_GATEWAY"]));
        Assert.Equal("down", NetworkScripts.Describe(new(NetworkChange.Disconnected), NetworkStatus.Offline).Action);
        Assert.Equal("connectivity-change", NetworkScripts.Describe(new(NetworkChange.NeedsLogin), status).Action);
    }
}
