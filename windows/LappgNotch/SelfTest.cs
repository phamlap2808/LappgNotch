// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using Microsoft.Win32;

namespace LappgNotch;

/// <summary>
/// `LappgNotch.exe --shots thư-mục`: tự mở từng trạng thái, chụp màn hình và ghi kết quả kiểm tra vị trí.
/// Dùng trên máy Windows của GitHub Actions. Có khởi động lại Explorer và đổi giao diện sáng/tối, nên đừng chạy trên máy đang dùng.
/// </summary>
internal sealed class SelfTest(App app, string folder)
{
    private readonly List<string> log = [];
    private bool hasFailed;

    public async Task Run()
    {
        try
        {
            Directory.CreateDirectory(folder);
            app.KeepsFlyoutOpen = true;
            log.Add($"Windows build {Environment.OSVersion.Version.Build}, Acrylic: {Theme.HasBackdrop}");
            await Task.Delay(6000); // đủ vài mẫu số liệu
            log.Add($"{app.Model.Snapshot}");
            CheckStrip("màn hình 1024 px");
            Capture("0-narrow");

            log.Add($"đổi sang 1920x1080: {SetResolution(1920, 1080)}");
            await Task.Delay(5000);
            CheckStrip("màn hình rộng");

            await ToastProbe.Run(log, Capture);

            foreach (var isLight in new[] { false, true })
            {
                var name = isLight ? "light" : "dark";
                SetLightTheme(isLight);
                await Task.Delay(3000);
                app.TogglePanel();
                await Task.Delay(1500);
                CheckFlyout($"bảng {name}");
                Capture($"{name}-panel");
                app.TogglePanel();
                app.ShowAlert();
                await Task.Delay(1500);
                CheckFlyout($"thông báo {name}");
                Capture($"{name}-alert");
                app.Flyout?.Close();
            }

            foreach (var explorer in Process.GetProcessesByName("explorer")) explorer.Kill();
            for (var i = 0; i < 20 && Native.FindWindow("Shell_TrayWnd", null) == 0; i++) await Task.Delay(500);
            if (Native.FindWindow("Shell_TrayWnd", null) == 0) Process.Start("explorer.exe");
            await Task.Delay(8000);
            CheckStrip("sau khi Explorer khởi động lại");
            Capture("explorer-restarted");
        }
        catch (Exception error)
        {
            hasFailed = true;
            log.Add($"LỖI: {error}");
        }
        File.WriteAllLines(Path.Combine(folder, "report.txt"), log);
        app.Shutdown(hasFailed ? 1 : 0);
    }

    private void Check(string name, bool passed, string detail)
    {
        if (!passed) hasFailed = true;
        log.Add($"{(passed ? "ĐẠT" : "HỎNG")}: {name} ({detail})");
    }

    private void CheckStrip(string when)
    {
        if (Taskbar.Read() is not { } taskbar) { Check($"thanh tác vụ {when}", false, "không thấy"); return; }
        var box = app.Strip?.Bounds ?? default;
        var detail = $"thanh nhỏ {box}, thanh tác vụ {taskbar.Bounds}, khay {taskbar.Tray}, tỉ lệ {taskbar.Scale}";
        Check($"thanh nhỏ nằm trong thanh tác vụ {when}", app.Strip is { IsVisible: true } && box.Width > 0
            && box.Left >= taskbar.Bounds.Left && box.Right <= (taskbar.Tray is { Width: > 0 } tray ? tray.Left : taskbar.Bounds.Right)
            && box.Top >= taskbar.Bounds.Top && box.Bottom <= taskbar.Bounds.Bottom, detail);
        Check($"thanh nhỏ không đè biểu tượng {when}", app.Occupied is { } edge && box.Left > edge,
            $"biểu tượng cuối ở {app.Occupied}, thu nhỏ: {app.Strip?.IsCompact}");
        CheckOnTop($"thanh nhỏ không bị che {when}", box, app.Strip?.Handle ?? 0);
    }

    private void CheckFlyout(string name)
    {
        if (Taskbar.Read() is not { } taskbar) return;
        var box = app.Flyout?.Bounds ?? default;
        Check($"{name} nằm trên thanh tác vụ, trong màn hình", box.Width > 0 && box.Bottom <= taskbar.Bounds.Top
            && box.Left >= taskbar.Monitor.Left && box.Right <= taskbar.Monitor.Right && box.Top >= taskbar.Monitor.Top, $"{box}");
        CheckOnTop($"{name} không bị che", box, app.Flyout?.Handle ?? 0);
    }

    private void CheckOnTop(string name, Box box, nint handle)
    {
        var (x, y) = ((box.Left + box.Right) / 2, (box.Top + box.Bottom) / 2);
        var hit = Native.GetAncestor(Native.WindowFromPoint((long)y << 32 | (uint)x), 2);
        Check(name, handle != 0 && hit == handle, hit == handle ? $"{handle:X}" : $"bị che bởi {Describe(hit)}");
    }

    private static unsafe string Describe(nint window)
    {
        var name = stackalloc char[128];
        var length = Native.GetClassName(window, name, 128);
        Native.GetWindowThreadProcessId(window, out var id);
        using var process = Process.GetProcessById((int)id);
        return $"{process.ProcessName}, lớp {new string(name, 0, length)}";
    }

    private static unsafe int SetResolution(uint width, uint height)
    {
        // DEVMODEW: dmSize ở byte 68, dmFields 72, dmPelsWidth 172, dmPelsHeight 176.
        var mode = stackalloc byte[220];
        new Span<byte>(mode, 220).Clear();
        *(ushort*)(mode + 68) = 220;
        *(uint*)(mode + 72) = 0x180000;
        *(uint*)(mode + 172) = width;
        *(uint*)(mode + 176) = height;
        return Native.ChangeDisplaySettings(mode, 0);
    }

    private static void SetLightTheme(bool isLight)
    {
        const string key = @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
        Registry.SetValue(key, "SystemUsesLightTheme", isLight ? 1 : 0, RegistryValueKind.DWord);
        Registry.SetValue(key, "AppsUseLightTheme", isLight ? 1 : 0, RegistryValueKind.DWord);
        Native.SendMessageTimeout(0xFFFF, 0x1A, 0, "ImmersiveColorSet", 2, 2000, out _); // WM_SETTINGCHANGE
    }

    private void Capture(string name)
    {
        if (Taskbar.Read() is not { } taskbar) return;
        using var image = new Bitmap(taskbar.Monitor.Width, taskbar.Monitor.Height);
        using (var graphics = Graphics.FromImage(image))
            graphics.CopyFromScreen(taskbar.Monitor.Left, taskbar.Monitor.Top, 0, 0, image.Size);
        image.Save(Path.Combine(folder, name + ".png"), ImageFormat.Png);
    }
}
