// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace LappgNotch;

internal enum FlyoutKind { Dashboard, Alert, Toast }

internal enum FlyoutTab { Overview, History, Network }

/// <summary>Bảng trượt lên từ thanh tác vụ; cũng dùng cho thông báo.</summary>
internal partial class FlyoutWindow : Window
{
    private readonly bool isAlert;
    private bool isClosing;

    public FlyoutWindow(AppModel model, FlyoutKind kind)
    {
        Kind = kind;
        isAlert = kind != FlyoutKind.Dashboard;
        InitializeComponent();
        Theme.Apply(Resources);
        // Ở thông báo, ảnh đại diện nằm thẳng trên nền bảng chứ không trên thẻ.
        Notice.Resources["Cutout"] = Resources["Panel"];
        DataContext = model;
        Dashboard.Visibility = isAlert ? Visibility.Collapsed : Visibility.Visible;
        Notice.Visibility = kind == FlyoutKind.Alert ? Visibility.Visible : Visibility.Collapsed;
        Message.Visibility = kind == FlyoutKind.Toast ? Visibility.Visible : Visibility.Collapsed;
        // Thông báo tự hiện nên không được cướp bàn phím của app đang gõ.
        ShowActivated = !isAlert;
        WindowStartupLocation = WindowStartupLocation.Manual;
        Left = Top = -10000;
        OverviewTab.Click += (_, _) => ShowTab(FlyoutTab.Overview);
        HistoryTab.Click += (_, _) => ShowTab(FlyoutTab.History);
        NetworkTab.Click += (_, _) => ShowTab(FlyoutTab.Network);
        ClearHistory.Click += (_, _) => { model.ClearHistory(); ShowTab(FlyoutTab.History); };
        LogIn.Click += (_, _) => { LogInClicked?.Invoke(); Close(); };
        var tools = model.Tools;
        WifiSwitch.Click += (_, _) => tools.ToggleWifi(model.Network.Link?.Kind == LinkKind.Wifi);
        WifiButton.Click += (_, _) => tools.PressWifiButton();
        OpenLocation.Click += (_, _) => { NetworkTools.OpenLocationSettings(); Close(); };
        RestoreNetwork.Click += (_, _) => _ = tools.Restore();
        VpnList.AddHandler(ButtonBase.ClickEvent, new RoutedEventHandler((_, e) => { if (Row<VpnRow>(e) is { } row) tools.Toggle(row); }));
        WifiList.AddHandler(ButtonBase.ClickEvent, new RoutedEventHandler((_, e) => { if (Row<WifiRow>(e) is { } row) tools.Join(row); }));
        ProfileList.AddHandler(ButtonBase.ClickEvent, new RoutedEventHandler((_, e) => { if (Row<ProfileRow>(e) is { IsActive: false } row) _ = tools.Apply(row.Profile); }));
        model.PropertyChanged += OnModelChanged;
        Closed += (_, _) => { model.PropertyChanged -= OnModelChanged; if (!isAlert) tools.CloseWifiList(); };
        ShowTab(FlyoutTab.Overview);
        CloseMessage.Click += (_, _) => Close();
        Message.MouseLeftButtonUp += (_, _) => { MessageClicked?.Invoke(); Close(); };
        Dismiss.Click += (_, _) => Close();
        OpenSession.Click += (_, _) => { if (model.Alert?.Origin is { } origin) OriginClicked?.Invoke(origin); Close(); };
        FirstSession.MouseLeftButtonUp += (_, _) => OpenOrigin(model.First);
        OtherSessions.MouseLeftButtonUp += (_, e) => OpenOrigin((e.OriginalSource as FrameworkElement)?.DataContext as Session);
        HistoryList.AddHandler(ButtonBase.ClickEvent, new RoutedEventHandler(OnHistoryClick));
        ConnectClaude.Click += (_, _) => ConnectClicked?.Invoke(Agent.Claude);
        ConnectHermes.Click += (_, _) => ConnectClicked?.Invoke(Agent.Hermes);
        KeyDown += (_, e) => { if (e.Key == Key.Escape) Close(); };
        Closing += (_, _) => isClosing = true;
        // Bấm ra ngoài thì đóng, như bảng cài đặt nhanh.
        Deactivated += (_, _) => { if (!isAlert && !isClosing && !KeepsOpen) Close(); };
    }

    public event Action<Agent>? ConnectClicked;
    public event Action? LogInClicked;
    public event Action<Origin>? OriginClicked;
    public event Action<HistoryItem>? HistoryClicked;

    private static T? Row<T>(RoutedEventArgs e) where T : class => (e.OriginalSource as FrameworkElement)?.DataContext as T;

    private void OpenOrigin(Session? session)
    {
        if (session?.Origin is not { } origin) return;
        OriginClicked?.Invoke(origin);
        Close();
    }

    private void OnHistoryClick(object sender, RoutedEventArgs e)
    {
        if (e.OriginalSource is not Button { DataContext: HistoryItem item } button) return;
        if (button.Tag is "remove") { ((AppModel)DataContext).Remove(item); ShowTab(FlyoutTab.History); return; }
        HistoryClicked?.Invoke(item);
        Close();
    }

    public void ShowTab(FlyoutTab tab)
    {
        var model = (AppModel)DataContext;
        var isHistory = tab == FlyoutTab.History;
        // Cùng chiều cao với tab tổng quan để bảng không nhảy khi đổi tab.
        if (OverviewPage.ActualHeight > 0)
        {
            HistoryPage.Height = Math.Max(OverviewPage.ActualHeight, 300);
            NetworkPage.MinHeight = OverviewPage.ActualHeight;
        }
        HistoryPage.Visibility = isHistory ? Visibility.Visible : Visibility.Collapsed;
        NetworkPage.Visibility = tab == FlyoutTab.Network ? Visibility.Visible : Visibility.Collapsed;
        OverviewPage.Visibility = tab == FlyoutTab.Overview ? Visibility.Visible : Visibility.Collapsed;
        ClearHistory.Visibility = isHistory && model.HasHistory ? Visibility.Visible : Visibility.Collapsed;
        (tab switch { FlyoutTab.History => HistoryTab, FlyoutTab.Network => NetworkTab, _ => OverviewTab }).IsChecked = true;
        if (isHistory) model.MarkHistoryRead();
        if (tab == FlyoutTab.Network && !KeepsOpen) model.Tools.Refresh();
    }

    private void OnModelChanged(object? sender, System.ComponentModel.PropertyChangedEventArgs e)
    {
        if (HistoryPage.IsVisible) ((AppModel)DataContext).MarkHistoryRead();
    }

    public event Action? MessageClicked;
    public FlyoutKind Kind { get; }
    /// <summary>Chế độ tự chụp ảnh: không đóng khi mất focus.</summary>
    public bool KeepsOpen { get; init; }
    public nint Handle => new WindowInteropHelper(this).Handle;
    /// <summary>Khung nhìn thấy được, không tính phần chừa cho bóng.</summary>
    public Box Bounds => Native.GetWindowRect(Handle, out var box)
        ? new(box.Left + Shadow, box.Top + Shadow, box.Right - Shadow, box.Bottom - Shadow) : default;
    private int Shadow => (int)Math.Round(Body.Margin.Left * Native.GetDpiForWindow(Handle) / 96);

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        var style = Native.GetWindowLongPtr(Handle, Native.GwlExStyle) | Native.WsExToolWindow;
        if (isAlert) style |= Native.WsExNoActivate;
        Native.SetWindowLongPtr(Handle, Native.GwlExStyle, style);
    }

    public void ShowNear(Box anchor, Taskbar taskbar)
    {
        Show();
        UpdateLayout();
        Place(anchor, taskbar);
        // Lần đặt đầu có thể chuyển sang màn hình khác DPI, làm kích thước đổi theo.
        Dispatcher.BeginInvoke(() => { if (!isClosing) Place(anchor, taskbar); });
        // WPF báo đổi cỡ trước khi cửa sổ thật đổi theo, nên phải đợi rồi mới đặt lại.
        SizeChanged += (_, _) => Dispatcher.BeginInvoke(() => { if (!isClosing) Place(anchor, taskbar); });
        if (!isAlert) Activate();
        if (!SystemParameters.ClientAreaAnimation) return;
        var slide = new TranslateTransform();
        Body.RenderTransform = slide;
        var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
        slide.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(16, 0, TimeSpan.FromMilliseconds(200)) { EasingFunction = ease });
        Body.BeginAnimation(OpacityProperty, new DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(120)));
    }

    private void Place(Box anchor, Taskbar taskbar)
    {
        var size = Bounds;
        var (x, y) = Placement.Flyout(anchor, taskbar.Bounds, taskbar.Monitor, size.Width, size.Height, taskbar.Scale);
        Native.SetWindowPos(Handle, 0, x - Shadow, y - Shadow, 0, 0, Native.SwpNoSize | Native.SwpNoZOrder | Native.SwpNoActivate);
    }
}
