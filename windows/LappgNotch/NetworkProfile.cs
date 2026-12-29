// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text.Json;

namespace LappgNotch;

public sealed record ManualAddress(string Address, string Mask, string Router);

/// <summary>Phần cấu hình IPv4 mà hồ sơ được phép đổi. Manual null: DHCP. Dns cách nhau bằng dấu phẩy, rỗng: do mạng cấp.</summary>
public sealed record NetworkSettings(ManualAddress? Manual = null, string Dns = "")
{
    public string[] Servers => Dns.Split(',', StringSplitOptions.RemoveEmptyEntries);

    public static string JoinDns(string text) => string.Join(',', text.Split([',', ' ', ';'], StringSplitOptions.RemoveEmptyEntries));

    /// <summary>Lỗi đầu tiên tìm thấy; null khi dùng được.</summary>
    public string? Problem => Malformed ?? (Manual is not null && Dns.Length == 0 ? Tr("Tự nhập IP thì phải nhập cả DNS", "A manual IP also needs a DNS server") : null);

    /// <summary>Chỉ xét cách viết. Cấu hình cũ của máy có thể thiếu DNS mà vẫn phải trả lại được.</summary>
    public string? Malformed =>
        Manual is { } manual && !IsIPv4(manual.Address) ? Tr("Địa chỉ IP không hợp lệ", "Invalid IP address")
        : Manual is { } mask && !IsMask(mask.Mask) ? Tr("Subnet mask không hợp lệ", "Invalid subnet mask")
        : Manual is { Router.Length: > 0 } router && !IsIPv4(router.Router) ? Tr("Router không hợp lệ", "Invalid router")
        : Servers.FirstOrDefault(server => !IsIPv4(server)) is { } dns ? Tr($"DNS không hợp lệ: {dns}", $"Invalid DNS server: {dns}") : null;

    private static bool IsIPv4(string text) =>
        IPAddress.TryParse(text, out var address) && address.AddressFamily == AddressFamily.InterNetwork && address.ToString() == text;

    private static bool IsMask(string text)
    {
        if (!IsIPv4(text)) return false;
        var bits = System.Buffers.Binary.BinaryPrimitives.ReadUInt32BigEndian(IPAddress.Parse(text).GetAddressBytes());
        return bits != 0 && (~bits & (~bits + 1)) == 0; // các bit 1 liền nhau từ bên trái
    }

    /// <summary>Đọc các giá trị Windows lưu cho một card. null khi cấu hình có phần app không biết cách trả lại nguyên vẹn.</summary>
    public static NetworkSettings? Parse(bool isDhcp, string[] addresses, string[] masks, string[] routers, string dns)
    {
        dns = JoinDns(dns);
        if (isDhcp) return new(null, dns);
        return addresses.Length == 1 && masks.Length == 1 && routers.Length <= 1 ? new(new(addresses[0], masks[0], routers.FirstOrDefault() ?? ""), dns) : null;
    }

    /// <summary>Chỉ những lệnh netsh cần để đi từ `current` tới cấu hình này.</summary>
    public List<string[]> Commands(NetworkSettings current, int card)
    {
        var commands = new List<string[]>();
        string[] Line(string verb, string what, params string[] rest) => ["interface", "ipv4", verb, what, $"name={card}", .. rest];
        if (Manual != current.Manual)
        {
            commands.Add(Manual is { } manual
                ? Line("set", "address", ["source=static", $"address={manual.Address}", $"mask={manual.Mask}", $"gateway={(manual.Router.Length > 0 ? manual.Router : "none")}"])
                : Line("set", "address", "source=dhcp"));
        }
        if (Dns != current.Dns)
        {
            // validate=no: tự app thử mạng sau đó, netsh thử mất thêm nhiều giây.
            commands.Add(Servers.Length == 0 ? Line("set", "dnsservers", "source=dhcp") : Line("set", "dnsservers", "source=static", $"address={Servers[0]}", "validate=no"));
            for (var i = 1; i < Servers.Length; i++) commands.Add(Line("add", "dnsservers", $"address={Servers[i]}", $"index={i + 1}", "validate=no"));
        }
        return commands;
    }
}

/// <summary>Card là tên card mạng trong Windows, như "Wi-Fi".</summary>
public sealed record NetworkProfile(Guid Id, string Name, string Card, NetworkSettings Settings);

public sealed record NetworkCheckpoint(string Card, NetworkSettings Settings);

/// <summary>Dùng làm mã thoát của tiến trình phụ, nên không đổi các con số.</summary>
public enum ProfileResult { Done = 0, RolledBack = 10, NoCard = 11, Unsupported = 12, Invalid = 13, Failed = 14, NotRestored = 15 }

/// <summary>Đổi hồ sơ có điểm quay về, như checkpoint của NetworkManager: mất mạng thì tự trả lại cấu hình cũ.</summary>
public sealed class ProfileSwitcher(
    string checkpointPath, Func<string, NetworkSettings?> read, Func<string, NetworkSettings, bool> apply, Func<Connectivity> check, Action wait)
{
    /// <summary>Mỗi lần tối đa 3 giây chờ và 4 giây thử. Windows lấy lại địa chỉ DHCP chậm hơn macOS nên cho thử nhiều hơn.</summary>
    private const int Attempts = 6;

    public ProfileResult Apply(string card, NetworkSettings settings)
    {
        if (settings.Problem is not null) return ProfileResult.Invalid;
        if (Restore() == ProfileResult.NotRestored) return ProfileResult.NotRestored;
        if (read(card) is not { } old) return ProfileResult.Unsupported;
        if (old == settings) return ProfileResult.Done;
        var before = check();

        Directory.CreateDirectory(Path.GetDirectoryName(checkpointPath)!);
        File.WriteAllText(checkpointPath, JsonSerializer.Serialize(new NetworkCheckpoint(card, old)));
        if (!apply(card, settings)) return Restore() == ProfileResult.Done ? ProfileResult.Failed : ProfileResult.NotRestored;
        for (int i = 0, successes = 0; i < Attempts; i++)
        {
            wait();
            successes = IsAsGood(check(), before) ? successes + 1 : 0;
            if (successes < 2) continue; // lần đầu có thể vẫn đi trên cấu hình cũ chưa kịp đổi
            File.Delete(checkpointPath);
            return ProfileResult.Done;
        }
        return Restore() == ProfileResult.Done ? ProfileResult.RolledBack : ProfileResult.NotRestored;
    }

    /// <summary>Trước đó đã không có Internet thì chỉ đòi còn nối vào mạng.</summary>
    public static bool IsAsGood(Connectivity now, Connectivity before) => before == Connectivity.Full ? now == Connectivity.Full : now != Connectivity.None;

    /// <summary>Có điểm quay về nghĩa là lần đổi trước chưa xong. Không có gì để trả lại cũng là Done.</summary>
    public ProfileResult Restore()
    {
        if (!File.Exists(checkpointPath)) return ProfileResult.Done;
        NetworkCheckpoint? old;
        try { old = JsonSerializer.Deserialize<NetworkCheckpoint>(File.ReadAllText(checkpointPath)); }
        catch (JsonException) { old = null; }
        if (old is not { Card: not null, Settings.Dns: not null } || old.Settings.Malformed is not null || !apply(old.Card, old.Settings)) return ProfileResult.NotRestored;
        File.Delete(checkpointPath);
        return ProfileResult.Done;
    }
}
