// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Windows.Automation;

namespace LappgNotch;

/// <summary>Tìm mép phải của biểu tượng app cuối cùng, để thanh nhỏ không đè lên.</summary>
internal static class TaskbarButtons
{
    private static readonly CacheRequest Request = new() { AutomationElementMode = AutomationElementMode.None };

    static TaskbarButtons() => Request.Add(AutomationElement.BoundingRectangleProperty);

    /// <summary>Thanh tác vụ Windows 11 vẽ bằng XAML nên chỉ UI Automation thấy từng nút. Chậm: gọi ngoài luồng giao diện.</summary>
    public static int? RightEdge(Taskbar taskbar)
    {
        if (taskbar.Tray is not { Width: > 0 } tray) return null;
        try
        {
            // Lấy trước khi bật Request: phần tử đọc trong đó chỉ có dữ liệu đệm, không tìm con được.
            var root = AutomationElement.FromHandle(taskbar.Handle);
            using var _ = Request.Activate();
            // Thanh nhỏ của app cũng là con của thanh tác vụ: bỏ qua, kẻo nó tự né chính mình.
            var buttons = root.FindAll(TreeScope.Descendants, new AndCondition(
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button),
                new NotCondition(new PropertyCondition(AutomationElement.ProcessIdProperty, Environment.ProcessId))));
            int? edge = null;
            foreach (AutomationElement button in buttons)
            {
                var box = button.Cached.BoundingRectangle;
                if (box.IsEmpty || box.Right > tray.Left) continue;
                edge = Math.Max(edge ?? 0, (int)box.Right);
            }
            return edge;
        }
        // Explorer có thể khởi động lại giữa chừng.
        catch (Exception error) when (error is ElementNotAvailableException or InvalidOperationException or System.Runtime.InteropServices.COMException or TimeoutException)
        {
            return null;
        }
    }
}
