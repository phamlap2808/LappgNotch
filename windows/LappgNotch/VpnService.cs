// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Diagnostics;
using System.IO;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Text.Json;

namespace LappgNotch;

internal enum VpnState { Off, Changing, On }

/// <summary>VPN đã cài trong Cài đặt của Windows, và Tailscale. VPN của app khác không có cách điều khiển chung.</summary>
internal sealed unsafe partial record VpnService(string Name, VpnState State, bool IsTailscale)
{
    [LibraryImport("rasapi32", EntryPoint = "RasEnumEntriesW")]
    private static partial int RasEnumEntries(nint reserved, nint phonebook, byte* entries, ref int size, out int count);

    private static readonly string Tailscale = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Tailscale", "tailscale.exe");

    public static List<VpnService> All()
    {
        var active = NetworkInterface.GetAllNetworkInterfaces().Where(card => card.OperationalStatus == OperationalStatus.Up).Select(card => card.Name).ToHashSet();
        var all = Entries().Select(name => new VpnService(name, active.Contains(name) ? VpnState.On : VpnState.Off, false)).ToList();
        if (File.Exists(Tailscale)) all.Add(new("Tailscale", ReadTailscale(), true));
        return all;
    }

    /// <summary>RASENTRYNAMEW: cỡ, tên 257 ký tự, cờ, đường dẫn 261 ký tự; xếp theo 4 byte thành 1048 byte.</summary>
    private static List<string> Entries()
    {
        const int size = 1048;
        var names = new List<string>();
        var length = size;
        var buffer = new byte[size];
        while (true)
        {
            fixed (byte* entries = buffer)
            {
                *(int*)entries = size;
                var error = RasEnumEntries(0, 0, entries, ref length, out var count);
                if (error == 603 && length > buffer.Length) { buffer = new byte[length]; continue; } // chưa đủ chỗ
                if (error != 0) return names;
                for (var i = 0; i < count; i++) names.Add(new string((char*)(entries + i * size + 4)));
                return [.. names.Distinct()];
            }
        }
    }

    private static VpnState ReadTailscale()
    {
        var (code, output) = Tool.Run(Tailscale, ["status", "--json", "--peers=false"], 5);
        if (code != 0) return VpnState.Off;
        try
        {
            using var json = JsonDocument.Parse(output);
            return json.RootElement.GetProperty("BackendState").GetString() switch { "Running" => VpnState.On, "Starting" => VpnState.Changing, _ => VpnState.Off };
        }
        catch (Exception error) when (error is JsonException or KeyNotFoundException) { return VpnState.Off; }
    }

    /// <summary>Trả về lỗi để hiện, null khi xong. rasdial dùng tài khoản đã lưu trong Windows.</summary>
    public string? Set(bool on)
    {
        var (code, _) = IsTailscale
            ? Tool.Run(Tailscale, [on ? "up" : "down"], 30)
            : Tool.Run(Path.Combine(Environment.SystemDirectory, "rasdial.exe"), on ? [Name] : [Name, "/disconnect"], 60);
        return code switch
        {
            0 => null,
            null => Tr($"{Name} chưa trả lời, có thể đang cần bạn đăng nhập", $"{Name} did not respond. It may need you to sign in"),
            691 or 703 => Tr($"{Name} cần tài khoản: nối một lần trong Cài đặt của Windows để lưu lại", $"{Name} needs an account: connect once in Windows Settings to save it"),
            _ => Tr($"Không {(on ? "bật" : "tắt")} được {Name} (mã {code})", $"Could not turn {(on ? "on" : "off")} {Name} (code {code})"),
        };
    }
}

/// <summary>Chạy một lệnh ẩn. Tham số đi thẳng, không qua cmd, nên tên có ký tự lạ vẫn an toàn.</summary>
internal static class Tool
{
    /// <summary>Code là null khi quá giờ hoặc không chạy được.</summary>
    public static (int? Code, string Output) Run(string file, IEnumerable<string> arguments, int seconds)
    {
        var start = new ProcessStartInfo(file) { CreateNoWindow = true, UseShellExecute = false, RedirectStandardOutput = true, StandardOutputEncoding = System.Text.Encoding.UTF8 };
        foreach (var argument in arguments) start.ArgumentList.Add(argument);
        try
        {
            using var process = Process.Start(start)!;
            var output = process.StandardOutput.ReadToEndAsync();
            if (!process.WaitForExit(seconds * 1000)) { process.Kill(true); return (null, ""); }
            return (process.ExitCode, output.GetAwaiter().GetResult());
        }
        catch (System.ComponentModel.Win32Exception) { return (null, ""); }
    }
}
