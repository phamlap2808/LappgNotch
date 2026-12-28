// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

namespace LappgNotch;

/// <summary>Hình chữ nhật theo pixel vật lý. Cùng bố cục với RECT của Win32.</summary>
public readonly record struct Box(int Left, int Top, int Right, int Bottom)
{
    public int Width => Right - Left;
    public int Height => Bottom - Top;
}

/// <summary>Tính chỗ đặt cửa sổ. Không gọi Win32 nên kiểm tra được trên mọi hệ điều hành.</summary>
public static class Placement
{
    /// <summary>Góc trái trên của thanh nhỏ, ngay bên trái khay hệ thống. null khi không đủ chỗ.
    /// `occupied` là mép phải của biểu tượng app cuối cùng.</summary>
    public static (int X, int Y)? Strip(Box taskbar, Box? tray, int width, int height, double scale, int? occupied = null)
    {
        if (taskbar.Width <= taskbar.Height) return null;
        // Không đọc được khay thì chừa chỗ cho đồng hồ và các biểu tượng.
        var right = tray is { Width: > 0 } box && box.Left > taskbar.Left && box.Left < taskbar.Right
            ? box.Left
            : taskbar.Right - (int)(220 * scale);
        var x = right - (int)(8 * scale) - width;
        if (x < Math.Max(taskbar.Left, (occupied ?? taskbar.Left) + (int)(8 * scale))) return null;
        return (x, taskbar.Top + (taskbar.Height - height) / 2);
    }

    /// <summary>Góc trái trên của bảng: canh giữa theo thanh nhỏ, nằm phía trong màn hình so với thanh tác vụ.</summary>
    public static (int X, int Y) Flyout(Box anchor, Box taskbar, Box monitor, int width, int height, double scale)
    {
        var margin = (int)(12 * scale);
        var x = anchor.Left + (anchor.Width - width) / 2;
        x = Math.Max(monitor.Left + margin, Math.Min(x, monitor.Right - margin - width));
        var isOnTop = taskbar.Width > taskbar.Height && taskbar.Top + taskbar.Bottom < monitor.Top + monitor.Bottom;
        // Thanh tác vụ tự ẩn có thể đang nằm ngoài màn hình.
        var y = isOnTop
            ? Math.Max(taskbar.Bottom, monitor.Top) + margin
            : Math.Min(taskbar.Width > taskbar.Height ? taskbar.Top : monitor.Bottom, monitor.Bottom) - margin - height;
        return (x, Math.Max(monitor.Top + margin, y));
    }
}
