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
        DataContext = model;
        Dashboard.Visibility = isAlert ? Visibility.Collapsed : Visibility.Visible;
        Notice.Visibility = kind == FlyoutKind.Alert ? Visibility.Visible : Visibility.Collapsed;
        Message.Visibility = kind == FlyoutKind.Toast ? Visibility.Visible : Visibility.Collapsed;
        // Thông báo tự hiện nên không được cướp bàn phím của app đang gõ.
        ShowActivated = !isAlert;
        WindowStartupLocation = WindowStartupLocation.Manual;
        Left = Top = -10000;
        OverviewTab.Click += (_, _) => ShowHistory(false);
        HistoryTab.Click += (_, _) => ShowHistory(true);
        ClearHistory.Click += (_, _) => { model.ClearHistory(); ShowHistory(true); };
        model.PropertyChanged += OnModelChanged;
        Closed += (_, _) => model.PropertyChanged -= OnModelChanged;
        ShowHistory(false);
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
    public event Action<Origin>? OriginClicked;
    public event Action<HistoryItem>? HistoryClicked;

    private void OpenOrigin(Session? session)
    {
        if (session?.Origin is not { } origin) return;
        OriginClicked?.Invoke(origin);
        Close();
    }

    private void OnHistoryClick(object sender, RoutedEventArgs e)
    {
        if (e.OriginalSource is not Button { DataContext: HistoryItem item } button) return;
        if (button.Tag is "remove") { ((AppModel)DataContext).Remove(item); ShowHistory(true); return; }
        HistoryClicked?.Invoke(item);
        Close();
    }

    /// <summary>Đổi giữa tab tổng quan và tab lịch sử thông báo.</summary>
    public void ShowHistory(bool isHistory)
    {
        var model = (AppModel)DataContext;
        // Cùng chiều cao với tab kia để bảng không nhảy khi đổi tab.
        if (isHistory && OverviewPage.ActualHeight > 0) HistoryPage.Height = OverviewPage.ActualHeight;
        HistoryPage.Visibility = isHistory ? Visibility.Visible : Visibility.Collapsed;
        OverviewPage.Visibility = isHistory ? Visibility.Collapsed : Visibility.Visible;
        ClearHistory.Visibility = isHistory && model.HasHistory ? Visibility.Visible : Visibility.Collapsed;
        (isHistory ? HistoryTab : OverviewTab).SetResourceReference(BackgroundProperty, "Button");
        (isHistory ? OverviewTab : HistoryTab).Background = Brushes.Transparent;
        if (isHistory) model.MarkHistoryRead();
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
    public Box Bounds => Native.GetWindowRect(Handle, out var box) ? box : default;

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        var style = Native.GetWindowLongPtr(Handle, Native.GwlExStyle) | Native.WsExToolWindow;
        if (isAlert) style |= Native.WsExNoActivate;
        Native.SetWindowLongPtr(Handle, Native.GwlExStyle, style);

        HwndSource.FromHwnd(Handle)!.CompositionTarget!.BackgroundColor = Colors.Transparent;
        SetAttribute(20, Theme.IsTaskbarDark ? 1 : 0); // DWMWA_USE_IMMERSIVE_DARK_MODE
        SetAttribute(33, 2);                           // DWMWA_WINDOW_CORNER_PREFERENCE: bo tròn
        if (Theme.HasBackdrop) SetAttribute(38, 3);    // DWMWA_SYSTEMBACKDROP_TYPE: Acrylic
    }

    private void SetAttribute(int attribute, int value) => Native.DwmSetWindowAttribute(Handle, attribute, value, sizeof(int));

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
        slide.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(24, 0, TimeSpan.FromMilliseconds(200)) { EasingFunction = ease });
        Body.BeginAnimation(OpacityProperty, new DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(120)));
    }

    private void Place(Box anchor, Taskbar taskbar)
    {
        var size = Bounds;
        var (x, y) = Placement.Flyout(anchor, taskbar.Bounds, taskbar.Monitor, size.Width, size.Height, taskbar.Scale);
        Native.SetWindowPos(Handle, 0, x, y, 0, 0, Native.SwpNoSize | Native.SwpNoZOrder | Native.SwpNoActivate);
    }
}
