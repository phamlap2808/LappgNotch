// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Net.NetworkInformation;
using System.Text;
using System.Text.Json;
using Microsoft.Win32;

namespace LappgNotch;

/// <summary>
/// Đọc cấu hình card mạng, và đổi nó trong một tiến trình phụ có quyền quản trị. Tiến trình phụ tự thử mạng rồi tự hoàn tác,
/// nên lúc mất mạng không phải hỏi UAC lần nữa, và app chính bị tắt cũng không sao.
/// </summary>
internal static class NetworkConfigurator
{
    public const string ApplyArgument = "--network-profile", RestoreArgument = "--network-restore";
    private const int Cancelled = 1223; // người dùng bấm No ở UAC

    /// <summary>ProgramData chứ không phải thư mục người dùng: quyền quản trị có thể thuộc tài khoản khác.</summary>
    private static readonly string Checkpoint =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "LappgNotch", "network-checkpoint.json");

    public static bool HasCheckpoint => File.Exists(Checkpoint);

    /// <summary>Card thật, kể cả lúc chưa nối mạng.</summary>
    public static List<string> Cards() =>
    [
        .. NetworkInterface.GetAllNetworkInterfaces()
            .Where(card => card.NetworkInterfaceType is NetworkInterfaceType.Wireless80211 or NetworkInterfaceType.Ethernet or NetworkInterfaceType.GigabitEthernet
                && !card.Description.Contains("TAP-", StringComparison.OrdinalIgnoreCase) && !card.Description.Contains("Wi-Fi Direct", StringComparison.OrdinalIgnoreCase))
            .Select(card => card.Name),
    ];

    private static NetworkInterface? Find(string name) => NetworkInterface.GetAllNetworkInterfaces().FirstOrDefault(card => card.Name == name);

    public static NetworkSettings? Read(string name)
    {
        if (Find(name) is not { } card) return null;
        using var key = Registry.LocalMachine.OpenSubKey($@"SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\{card.Id}");
        if (key is null) return null;
        string[] Many(string value) => key.GetValue(value) is string[] all ? [.. all.Where(item => item is not ("" or "0.0.0.0"))] : [];
        return NetworkSettings.Parse(key.GetValue("EnableDHCP") is 1, Many("IPAddress"), Many("SubnetMask"), Many("DefaultGateway"), key.GetValue("NameServer") as string ?? "");
    }

    // MARK: Phía app

    /// <summary>Trả về lỗi để hiện, null khi xong.</summary>
    public static string? Apply(NetworkProfile profile) =>
        Elevate([ApplyArgument, Convert.ToBase64String(JsonSerializer.SerializeToUtf8Bytes(new NetworkCheckpoint(profile.Card, profile.Settings)))]);

    public static string? Restore() => Elevate([RestoreArgument]);

    private static string? Elevate(string[] arguments)
    {
        var start = new ProcessStartInfo(Environment.ProcessPath!) { UseShellExecute = true, Verb = "runas", WindowStyle = ProcessWindowStyle.Hidden };
        foreach (var argument in arguments) start.ArgumentList.Add(argument);
        try
        {
            using var process = Process.Start(start)!;
            process.WaitForExit();
            return (ProfileResult)process.ExitCode switch
            {
                ProfileResult.Done => null,
                ProfileResult.RolledBack => Tr("Cấu hình mới làm mất mạng nên app đã trả lại cấu hình cũ", "The new settings broke the connection, so the app restored the old ones"),
                ProfileResult.NoCard => Tr("Không thấy card mạng của hồ sơ này", "The network adapter in this profile was not found"),
                ProfileResult.Unsupported => Tr("Card này đang dùng kiểu cấu hình riêng nên app không đổi, để khỏi làm mất nó", "This adapter uses a special configuration, so the app left it alone"),
                ProfileResult.Invalid => Tr("Hồ sơ có địa chỉ không hợp lệ", "This profile has an invalid address"),
                ProfileResult.NotRestored => Tr("Chưa trả lại được cấu hình cũ", "The old settings could not be restored"),
                _ => Tr("Windows không nhận cấu hình này; cấu hình cũ vẫn giữ nguyên", "Windows rejected these settings; the old ones are unchanged"),
            };
        }
        catch (Win32Exception error) { return error.NativeErrorCode == Cancelled ? Tr("Bạn chưa cho phép nên app không đổi gì", "Permission was not given, so nothing changed") : error.Message; }
    }

    // MARK: Phía tiến trình phụ

    public static int Run(string[] arguments)
    {
        var switcher = new ProfileSwitcher(Checkpoint, Read, Set, Check, () => Thread.Sleep(3000));
        try
        {
            if (arguments is [RestoreArgument]) return (int)switcher.Restore();
            if (JsonSerializer.Deserialize<NetworkCheckpoint>(Encoding.UTF8.GetString(Convert.FromBase64String(arguments[1]))) is not { Settings.Dns: not null } wanted)
                return (int)ProfileResult.Invalid;
            return (int)(Find(wanted.Card) is null ? ProfileResult.NoCard : switcher.Apply(wanted.Card, wanted.Settings));
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException or FormatException or NetworkInformationException)
        {
            return (int)(HasCheckpoint ? ProfileResult.NotRestored : ProfileResult.Failed);
        }
    }

    private static bool Set(string name, NetworkSettings settings)
    {
        if (Find(name) is not { } card || Read(name) is not { } current) return false;
        var index = card.GetIPProperties().GetIPv4Properties().Index; // số thay cho tên: khỏi lo bảng mã của netsh
        var netsh = Path.Combine(Environment.SystemDirectory, "netsh.exe");
        if (!settings.Commands(current, index).TrueForAll(command => Tool.Run(netsh, command, 30).Code == 0)) return false;
        // Đổi về DHCP mà không xin lại thì Windows có thể để card không có địa chỉ và DNS.
        if (settings.Manual is null && current.Manual is not null) Tool.Run(Path.Combine(Environment.SystemDirectory, "ipconfig.exe"), ["/renew", name], 20);
        return true;
    }

    private static Connectivity Check() =>
        NetworkMonitor.Primary() is null ? Connectivity.None : NetworkMonitor.Probe(CancellationToken.None, 4).GetAwaiter().GetResult();
}
