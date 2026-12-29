// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Diagnostics;
using System.Net.Http;
using System.Windows;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace LappgNotch;

/// <summary>Cập nhật từ GitHub: tự hỏi mỗi ngày, chỉ cài khi người dùng đồng ý.</summary>
public partial class App
{
    private static readonly Version Installed = typeof(App).Assembly.GetName().Version is { } v ? new(v.Major, v.Minor, v.Build) : new(0, 0, 0);
    private AppRelease? newRelease;
    private bool isUpdating;
    private int downloaded;
    private Action? balloonClicked;

    /// <summary>Hỏi GitHub mỗi ngày xem có bản mới. Mặc định bật.</summary>
    private static bool ChecksForUpdates
    {
        get => Registry.GetValue(SettingsKey, "ChecksForUpdates", 1) is not 0;
        set => Registry.SetValue(SettingsKey, "ChecksForUpdates", value ? 1 : 0, RegistryValueKind.DWord);
    }

    private void AddUpdateItems(Forms.ContextMenuStrip menu)
    {
        var update = new Forms.ToolStripMenuItem("", null, async (_, _) =>
        {
            if (newRelease is null) await CheckForUpdate(isAutomatic: false); else await OfferUpdate();
        });
        var daily = new Forms.ToolStripMenuItem(Tr("Tự kiểm tra bản mới mỗi ngày", "Check for updates every day"))
        {
            Checked = ChecksForUpdates, CheckOnClick = true, ToolTipText = Tr("Hỏi GitHub xem có bản mới không. App chỉ cài khi bạn đồng ý.", "Asks GitHub whether there is a new version. The app only installs it when you agree."),
        };
        daily.CheckedChanged += (_, _) => ChecksForUpdates = daily.Checked;
        menu.Items.Add(update);
        menu.Items.Add(daily);
        menu.Opening += (_, _) =>
        {
            update.Enabled = !isUpdating;
            update.Text = isUpdating ? Tr($"Đang tải bản mới… {downloaded}%", $"Downloading the update… {downloaded}%")
                : newRelease is { } release ? Tr($"Cập nhật lên bản {release.Version}…", $"Update to {release.Version}…")
                : Tr($"Kiểm tra bản mới (đang dùng {Installed})", $"Check for updates (version {Installed})");
        };
    }

    private void StartUpdateChecks()
    {
        tray!.BalloonTipClicked += (_, _) => balloonClicked?.Invoke();
        tray.BalloonTipClosed += (_, _) => balloonClicked = null;
        // Nhịp đầu sau 10 giây để nhường lúc mới mở máy.
        var timer = new DispatcherTimer(DispatcherPriority.Background, Dispatcher) { Interval = TimeSpan.FromSeconds(10) };
        timer.Tick += async (_, _) =>
        {
            timer.Interval = TimeSpan.FromHours(1);
            // Đợi tới đây mới dọn: bản cũ vừa nhường chỗ có thể chưa thoát hẳn.
            await Task.Run(() => Updater.CleanUp(AppContext.BaseDirectory));
            var last = Registry.GetValue(SettingsKey, "LastUpdateCheck", null) is string text && long.TryParse(text, out var ticks) ? ticks : 0;
            if (ChecksForUpdates && Math.Abs(DateTime.UtcNow.Ticks - last) > TimeSpan.TicksPerDay) await CheckForUpdate(isAutomatic: true);
        };
        timer.Start();
    }

    private async Task CheckForUpdate(bool isAutomatic)
    {
        if (isUpdating) return;
        try
        {
            var release = await Updater.Latest(stop.Token);
            Registry.SetValue(SettingsKey, "LastUpdateCheck", DateTime.UtcNow.Ticks.ToString());
            newRelease = release.Version > Installed ? release : null;
        }
        catch (Exception error) when (IsExpected(error) || error is HttpRequestException or OperationCanceledException)
        {
            // Tự kiểm tra mà mất mạng thì im lặng, giờ sau thử lại.
            if (!isAutomatic) Tell(Tr("Không kiểm tra được bản mới", "Could not check for updates"), error.Message, Forms.ToolTipIcon.Warning);
            return;
        }
        if (!isAutomatic)
        {
            if (newRelease is null) Tell("LappgNotch", Tr($"Bản {Installed} là mới nhất.", $"Version {Installed} is the latest."), Forms.ToolTipIcon.Info);
            else await OfferUpdate();
        }
        else if (newRelease is { } found && Registry.GetValue(SettingsKey, "AnnouncedUpdate", null) as string != found.Version.ToString())
        {
            Registry.SetValue(SettingsKey, "AnnouncedUpdate", found.Version.ToString()); // mỗi bản chỉ báo một lần
            Tell(Tr($"Có LappgNotch {found.Version}", $"LappgNotch {found.Version} is available"), Tr("Bấm để cập nhật", "Click to update"), Forms.ToolTipIcon.Info, () => _ = OfferUpdate());
        }
    }

    private void Tell(string title, string message, Forms.ToolTipIcon icon, Action? clicked = null)
    {
        balloonClicked = clicked;
        tray?.ShowBalloonTip(5000, title, message, icon);
    }

    private async Task OfferUpdate()
    {
        if (isUpdating || newRelease is not { } release) return;
        if (release.File is null) { Process.Start(new ProcessStartInfo(release.Page) { UseShellExecute = true })?.Dispose(); return; }
        var answer = MessageBox.Show(
            Tr($"Cập nhật từ bản {Installed} lên {release.Version}?\n\nApp sẽ tải khoảng {release.File.Size / 1_000_000} MB từ GitHub, thay bản cũ rồi tự mở lại.",
                $"Update from {Installed} to {release.Version}?\n\nThe app will download about {release.File.Size / 1_000_000} MB from GitHub, replace the old version and reopen."),
            "LappgNotch", MessageBoxButton.OKCancel, MessageBoxImage.Question);
        if (answer == MessageBoxResult.OK) await InstallUpdate(release);
    }

    /// <summary>Trả về lỗi, hoặc null khi đã thay xong và app đang thoát để mở bản mới.</summary>
    internal async Task<string?> InstallUpdate(AppRelease release)
    {
        if (isUpdating) return null;
        (isUpdating, downloaded) = (true, 0);
        Tell("LappgNotch", Tr("Đang tải bản mới…", "Downloading the update…"), Forms.ToolTipIcon.Info);
        try
        {
            await Updater.Install(release, AppContext.BaseDirectory, new Progress<int>(percent => downloaded = percent), stop.Token);
        }
        catch (Exception error) when (IsExpected(error) || error is HttpRequestException or OperationCanceledException)
        {
            isUpdating = false;
            Tell(Tr("Không cập nhật được", "The update failed"), error.Message, Forms.ToolTipIcon.Warning);
            return error.Message;
        }
        // Nhả khoá "chỉ một bản chạy" trước, kẻo bản mới thấy bản này còn đó rồi tự thoát.
        instance?.Dispose();
        instance = null;
        Process.Start(new ProcessStartInfo(Environment.ProcessPath!) { WorkingDirectory = AppContext.BaseDirectory })?.Dispose();
        Shutdown();
        return null;
    }

    /// <summary>`LappgNotch.exe --update`: cập nhật ngay, không hỏi.</summary>
    private async Task UpdateNow()
    {
        await CheckForUpdate(isAutomatic: true);
        if (newRelease is { File: not null } release) await InstallUpdate(release);
    }
}
