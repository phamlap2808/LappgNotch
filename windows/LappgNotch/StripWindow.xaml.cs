// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Windows;
using System.Windows.Interop;

namespace LappgNotch;

/// <summary>
/// Thanh nhỏ nằm trên thanh tác vụ. Windows 11 không cho nhúng nội dung vào thanh tác vụ, nên đây là cửa sổ riêng
/// nhận thanh tác vụ làm chủ: cửa sổ có chủ luôn nằm trên chủ của nó, kể cả khi người dùng bấm vào thanh tác vụ.
/// </summary>
internal partial class StripWindow : Window
{
    public StripWindow(AppModel model, nint taskbar)
    {
        InitializeComponent();
        Theme.Apply(Resources);
        DataContext = model;
        TaskbarHandle = taskbar;
        new WindowInteropHelper(this).Owner = taskbar;
        // Vị trí thật do Follow đặt; trước đó nằm ngoài màn hình để không nháy.
        WindowStartupLocation = WindowStartupLocation.Manual;
        Left = Top = -10000;
        Open.Click += (_, _) => Clicked?.Invoke();
    }

    public event Action? Clicked;

    /// <summary>Thanh tác vụ mà cửa sổ này bám theo. Explorer khởi động lại thì handle đổi.</summary>
    public nint TaskbarHandle { get; }
    public nint Handle => new WindowInteropHelper(this).Handle;
    public Box Bounds => Native.GetWindowRect(Handle, out var box) ? box : default;

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        // Không giành focus của app đang dùng, không hiện trong Alt+Tab.
        var style = Native.GetWindowLongPtr(Handle, Native.GwlExStyle);
        Native.SetWindowLongPtr(Handle, Native.GwlExStyle, style | Native.WsExNoActivate | Native.WsExToolWindow);
    }

    /// <summary>Đặt lại vị trí theo thanh tác vụ. Trả về false khi không có chỗ để hiện.</summary>
    public bool Follow(Taskbar taskbar)
    {
        var now = Bounds;
        var spot = taskbar.IsCovered ? null : Placement.Strip(taskbar.Bounds, taskbar.Tray, now.Width, now.Height, taskbar.Scale);
        Visibility = spot is null ? Visibility.Hidden : Visibility.Visible;
        if (spot is not { } point) return false;
        if (point != (now.Left, now.Top))
            Native.SetWindowPos(Handle, 0, point.X, point.Y, 0, 0, Native.SwpNoSize | Native.SwpNoZOrder | Native.SwpNoActivate);
        return true;
    }
}
