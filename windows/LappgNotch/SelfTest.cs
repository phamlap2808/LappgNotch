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
            CheckStrip("lúc đầu");
            Capture("1-strip");

            app.TogglePanel();
            await Task.Delay(1500);
            CheckFlyout("bảng");
            Capture("2-panel");
            app.TogglePanel();

            app.ShowAlert();
            await Task.Delay(1500);
            CheckFlyout("thông báo");
            Capture("3-alert");
            app.Flyout?.Close();

            SetLightTheme(true);
            await Task.Delay(3000);
            app.TogglePanel();
            await Task.Delay(1500);
            Capture("4-light");
            app.TogglePanel();
            SetLightTheme(false);

            foreach (var explorer in Process.GetProcessesByName("explorer")) explorer.Kill();
            for (var i = 0; i < 20 && Native.FindWindow("Shell_TrayWnd", null) == 0; i++) await Task.Delay(500);
            if (Native.FindWindow("Shell_TrayWnd", null) == 0) Process.Start("explorer.exe");
            await Task.Delay(8000);
            CheckStrip("sau khi Explorer khởi động lại");
            Capture("5-explorer-restarted");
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
