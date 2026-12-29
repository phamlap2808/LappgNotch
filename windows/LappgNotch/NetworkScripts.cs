// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Diagnostics;
using System.IO;

namespace LappgNotch;

/// <summary>
/// Chạy các tệp của người dùng khi mạng đổi, theo quy ước của NetworkManager-dispatcher: tham số 1 là số của card, tham số 2 là việc vừa xảy ra.
/// Tên mạng, tên VPN chỉ đi qua biến môi trường, vì cmd có thể hiểu ký tự lạ trong tham số thành lệnh.
/// </summary>
public sealed class NetworkScripts(string folder, int seconds = 30)
{
    public string Folder => folder;

    public static (string Action, Dictionary<string, string> Details) Describe(NetworkEvent change, NetworkStatus status)
    {
        var details = new Dictionary<string, string> { ["CONNECTIVITY_STATE"] = status.Connectivity.ToString().ToUpperInvariant() };
        if (status.Link?.Address is { } address) details["IP4_ADDRESS"] = address;
        if (status.Link?.Router is { } router) details["IP4_GATEWAY"] = router;
        if (change.Vpn.Length > 0) details["CONNECTION_ID"] = change.Vpn;
        return (change.Change switch
        {
            NetworkChange.Connected => "up", NetworkChange.Disconnected => "down", NetworkChange.VpnUp => "vpn-up", NetworkChange.VpnDown => "vpn-down",
            _ => "connectivity-change",
        }, details);
    }

    public List<string> Runnable()
    {
        if (!Directory.Exists(folder)) return [];
        // Liên kết trỏ ra ngoài thư mục thì bỏ qua.
        return [.. new DirectoryInfo(folder).GetFiles().Where(file => file.LinkTarget is null && file.Extension.ToLowerInvariant() is (".cmd" or ".bat" or ".ps1" or ".exe"))
            .Select(file => file.FullName).Order(StringComparer.OrdinalIgnoreCase)];
    }

    /// <summary>Chạy lần lượt theo tên, trả về những tệp hỏng.</summary>
    public List<string> Run(NetworkEvent change, NetworkStatus status)
    {
        var (action, details) = Describe(change, status);
        var failures = new List<string>();
        foreach (var file in Runnable())
        {
            var isPowerShell = file.EndsWith(".ps1", StringComparison.OrdinalIgnoreCase);
            var start = new ProcessStartInfo(isPowerShell ? "powershell.exe" : file) { CreateNoWindow = true, UseShellExecute = false, WorkingDirectory = folder };
            // RemoteSigned: tệp tải từ Internet mà chưa ký thì PowerShell vẫn chặn.
            if (isPowerShell) foreach (var argument in new[] { "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "RemoteSigned", "-File", file }) start.ArgumentList.Add(argument);
            start.ArgumentList.Add($"{status.Link?.Index ?? 0}");
            start.ArgumentList.Add(action);
            foreach (var (name, value) in details) start.Environment[name] = value;
            try
            {
                using var process = Process.Start(start)!;
                if (!process.WaitForExit(seconds * 1000)) { process.Kill(true); failures.Add(Tr($"{Path.GetFileName(file)}: quá {seconds} giây", $"{Path.GetFileName(file)}: over {seconds}s")); }
                else if (process.ExitCode != 0) failures.Add(Tr($"{Path.GetFileName(file)}: mã {process.ExitCode}", $"{Path.GetFileName(file)}: code {process.ExitCode}"));
            }
            catch (System.ComponentModel.Win32Exception error) { failures.Add($"{Path.GetFileName(file)}: {error.Message}"); }
        }
        return failures;
    }
}
