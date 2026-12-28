// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

namespace LappgNotch;

/// <summary>Trạng thái thanh tác vụ chính ở thời điểm đọc.</summary>
internal sealed record Taskbar(nint Handle, Box Bounds, Box? Tray, Box Monitor, double Scale, bool IsCovered)
{
    /// <summary>null khi Explorer không chạy hoặc đang khởi động lại.</summary>
    public static Taskbar? Read()
    {
        var handle = Native.FindWindow("Shell_TrayWnd", null);
        if (handle == 0 || !Native.GetWindowRect(handle, out var bounds)) return null;
        Box? tray = null;
        var trayHandle = Native.FindWindowEx(handle, 0, "TrayNotifyWnd", null);
        if (trayHandle != 0 && Native.GetWindowRect(trayHandle, out var box)) tray = box;

        var info = new Native.MonitorInfo { Size = System.Runtime.InteropServices.Marshal.SizeOf<Native.MonitorInfo>() };
        if (!Native.GetMonitorInfo(Native.MonitorFromWindow(handle, 1), ref info)) return null;
        // 3: game toàn màn hình độc quyền, 4: đang trình chiếu, 2: app toàn màn hình khác.
        var isCovered = Native.SHQueryUserNotificationState(out var state) == 0 && state is 2 or 3 or 4;
        return new(handle, bounds, tray, info.Monitor, Native.GetDpiForWindow(handle) / 96.0,
            isCovered || !Native.IsWindowVisible(handle));
    }
}
