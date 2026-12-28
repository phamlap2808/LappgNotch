// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Windows;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace LappgNotch;

public partial class App : Application
{
    private readonly AppModel model = new();
    private readonly SystemSampler sampler = new();
    private Mutex? instance;
    private Forms.NotifyIcon? tray;
    private StripWindow? strip;
    private FlyoutWindow? flyout;
    private DispatcherTimer? alertTimer;
    private long flyoutClosedAt;
    private int? occupied;
    private bool isReadingButtons;

    internal AppModel Model => model;
    internal StripWindow? Strip => strip;
    internal FlyoutWindow? Flyout => flyout;
    internal int? Occupied => occupied;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        instance = new Mutex(true, "LappgNotch", out var isFirst);
        if (!isFirst) { Shutdown(); return; }

        model.Show(AppModel.Samples);
        AddTrayIcon();
        // Theo thanh tác vụ bằng cách hỏi lại đều đặn: nó tự ẩn, đổi cỡ, đổi màn hình mà không báo cho app khác.
        Every(TimeSpan.FromMilliseconds(200), FollowTaskbar);
        Every(TimeSpan.FromSeconds(1.5), ReadButtons);
        Every(TimeSpan.FromSeconds(2), () => model.Apply(sampler.Sample()));
        SystemEvents.UserPreferenceChanged += OnPreferenceChanged;

        if (e.Args is ["--shots", var folder]) _ = new SelfTest(this, folder).Run();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        SystemEvents.UserPreferenceChanged -= OnPreferenceChanged;
        tray?.Dispose();
        base.OnExit(e);
    }

    private void Every(TimeSpan interval, Action action)
    {
        action();
        new DispatcherTimer(interval, DispatcherPriority.Background, (_, _) => action(), Dispatcher).Start();
    }

    private void OnPreferenceChanged(object sender, UserPreferenceChangedEventArgs e) => Dispatcher.BeginInvoke(() =>
    {
        model.ThemeChanged();
        if (strip is not null) Theme.Apply(strip.Resources);
        if (flyout is not null) Theme.Apply(flyout.Resources);
    });

    /// <summary>Biểu tượng ở khay là đường lùi khi thanh nhỏ không có chỗ hiện.</summary>
    private void AddTrayIcon()
    {
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add("Mở bảng theo dõi", null, (_, _) => TogglePanel());
        menu.Items.Add("Thử thông báo", null, (_, _) => ShowAlert());
        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add("Thoát LappgNotch", null, (_, _) => Shutdown());
        tray = new() { Icon = System.Drawing.SystemIcons.Application, Text = "LappgNotch", ContextMenuStrip = menu, Visible = true };
        tray.MouseClick += (_, e) => { if (e.Button == Forms.MouseButtons.Left) TogglePanel(); };
    }

    private void FollowTaskbar()
    {
        var taskbar = Taskbar.Read();
        // Explorer khởi động lại: thanh tác vụ cũ mất và kéo theo cửa sổ nó làm chủ.
        if (strip is not null && (strip.TaskbarHandle != taskbar?.Handle || !Native.IsWindow(strip.Handle)))
        {
            var old = strip;
            strip = null;
            old.Close();
        }
        if (taskbar is null) return;
        if (strip is null)
        {
            strip = new StripWindow(model, taskbar.Handle);
            strip.Clicked += TogglePanel;
            strip.Show();
        }
        strip.Follow(taskbar, occupied);
    }

    private async void ReadButtons()
    {
        if (isReadingButtons || Taskbar.Read() is not { } taskbar) return;
        isReadingButtons = true;
        try { occupied = await Task.Run(() => TaskbarButtons.RightEdge(taskbar)); }
        finally { isReadingButtons = false; }
    }

    internal void TogglePanel()
    {
        // Bấm vào thanh nhỏ khi bảng đang mở: bảng vừa tự đóng vì mất focus, đừng mở lại.
        if (flyout is not null) { flyout.Close(); return; }
        if (Environment.TickCount64 - flyoutClosedAt < 250) return;
        Open(isAlert: false);
    }

    internal void ShowAlert()
    {
        flyout?.Close();
        var alert = AppModel.SampleAlert;
        model.Show([alert, .. AppModel.Samples.Skip(1)], alert);
        Open(isAlert: true);
        alertTimer = new DispatcherTimer(TimeSpan.FromSeconds(12), DispatcherPriority.Normal, (_, _) => flyout?.Close(), Dispatcher);
    }

    internal bool KeepsFlyoutOpen { get; set; }

    private void Open(bool isAlert)
    {
        if (Taskbar.Read() is not { } taskbar) return;
        var window = new FlyoutWindow(model, isAlert) { KeepsOpen = KeepsFlyoutOpen };
        window.Closed += (_, _) =>
        {
            flyoutClosedAt = Environment.TickCount64;
            alertTimer?.Stop();
            if (flyout == window) flyout = null;
            if (isAlert) model.Show(AppModel.Samples);
        };
        flyout = window;
        var anchor = strip is { IsVisible: true } ? strip.Bounds : taskbar.Tray ?? taskbar.Bounds;
        window.ShowNear(anchor, taskbar);
    }
}
