// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows.Automation;
using System.Windows.Threading;

namespace LappgNotch;

/// <summary>
/// Đọc banner thông báo của Windows qua UI Automation rồi dời nó ra ngoài màn hình. Không đóng banner,
/// nên thông báo vẫn vào Trung tâm thông báo; Không làm phiền bật thì không có banner nên app cũng im lặng.
/// Đo trên Windows 11 build 26200. Cấu trúc banner đổi thì app để nguyên banner.
/// </summary>
internal sealed class ToastInterceptor : IDisposable
{
    private const int Away = -5000;
    private static ToastInterceptor? active;

    private readonly Action<Toast?> changed;
    private readonly Func<bool> canTake;
    private readonly DispatcherTimer timer;
    private nint hook, window;
    private int homeX;
    private bool isShown, isRejected, isReading;
    private long nextRead;
    private Toast? current;
    private AutomationElement? view;

    /// <param name="changed">Banner mới, hoặc null khi banner đã hết giờ.</param>
    /// <param name="canTake">App có chỗ để hiện ngay lúc này không.</param>
    public unsafe ToastInterceptor(Action<Toast?> changed, Func<bool> canTake)
    {
        (this.changed, this.canTake) = (changed, canTake);
        active = this;
        // Lúc rảnh hỏi thưa; Windows báo có cửa sổ vừa hiện thì kiểm tra ngay.
        timer = new(TimeSpan.FromMilliseconds(250), DispatcherPriority.Send, (_, _) => Check(), Dispatcher.CurrentDispatcher);
        const uint uncloaked = 0x8018;
        hook = Native.SetWinEventHook(uncloaked, uncloaked, 0, &OnUncloaked, 0, 0, 0);
    }

    public nint Window => window;
    /// <summary>Banner đang được thay; null khi nó đã hết giờ.</summary>
    public Toast? Current => current;

    [UnmanagedCallersOnly]
    private static void OnUncloaked(nint hook, uint kind, nint window, int item, int child, uint thread, uint time) => active?.Check();

    public void Dispose()
    {
        active = null;
        timer.Stop();
        if (hook != 0) Native.UnhookWinEvent(hook);
        hook = 0;
        if (isShown) Restore();
    }

    /// <summary>Bấm hộ vào banner, để app kia mở đúng chỗ. false khi banner không còn.</summary>
    public bool Open()
    {
        try
        {
            if (view is null) return false;
            ((InvokePattern)view.GetCurrentPattern(InvokePattern.Pattern)).Invoke();
            return true;
        }
        catch (Exception error) when (IsGone(error)) { return false; }
    }

    private void Check()
    {
        if (window == 0 || !Native.IsWindow(window)) window = Find();
        var isVisible = window != 0 && Native.DwmGetWindowAttribute(window, 14, out var cloaked, sizeof(int)) == 0 && cloaked == 0
            && Native.GetWindowRect(window, out var box) && box.Height > 0;
        if (isVisible != isShown)
        {
            isShown = isVisible;
            timer.Interval = TimeSpan.FromMilliseconds(isShown ? 30 : 250);
            isRejected = false;
            nextRead = 0;
            if (!isShown)
            {
                view = null;
                if (current is not null) { current = null; changed(null); }
            }
        }
        if (!isShown || isRejected) return;
        Hide();
        if (!isReading && Environment.TickCount64 >= nextRead) Read();
    }

    private async void Read()
    {
        isReading = true;
        var target = window;
        var found = await Task.Run(() => Parse(target));
        isReading = false;
        nextRead = Environment.TickCount64 + 250;
        if (!isShown || active != this || found is not { } result) return; // chưa vẽ xong: lượt sau đọc lại
        if (!result.CanReplace || !canTake())
        {
            isRejected = true;
            Restore();
            return;
        }
        view = result.View;
        if (result.Toast == current) return;
        current = result.Toast;
        changed(current);
    }

    private static (Toast Toast, AutomationElement View, bool CanReplace)? Parse(nint window)
    {
        try
        {
            var list = AutomationElement.FromHandle(window).FindFirst(TreeScope.Children, Id("ToastCenterScrollViewer"));
            var view = list?.FindFirst(TreeScope.Children, new PropertyCondition(AutomationElement.IsInvokePatternAvailableProperty, true));
            if (view is null || Text(view, "SenderName") is not { } app) return null;
            var hasControls = view.FindAll(TreeScope.Descendants, new OrCondition(
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button),
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Edit),
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.ComboBox)))
                .Cast<AutomationElement>().Any(control => control.Current.AutomationId is not ("SettingsButton" or "DismissButton"));
            var toast = new Toast(app, Text(view, "Title") ?? "", Text(view, "MessageText") ?? "");
            return (toast, view, Toast.CanReplace(toast.App, toast.Title, hasControls));
        }
        catch (Exception error) when (IsGone(error)) { return null; }

        static string? Text(AutomationElement view, string id) => view.FindFirst(TreeScope.Descendants, Id(id))?.Current.Name;
        static PropertyCondition Id(string id) => new(AutomationElement.AutomationIdProperty, id);
    }

    private static bool IsGone(Exception error) =>
        error is ElementNotAvailableException or InvalidOperationException or COMException or TimeoutException or ArgumentException;

    /// <summary>Tên cửa sổ dịch theo ngôn ngữ Windows nên không dựa vào đó: nhận ra nhờ phần tử bên trong.</summary>
    private static nint Find()
    {
        for (nint candidate = 0; (candidate = Native.FindWindowEx(0, candidate, "Windows.UI.Core.CoreWindow", null)) != 0;)
        {
            if (Native.DwmGetWindowAttribute(candidate, 14, out var cloaked, sizeof(int)) != 0 || cloaked != 0) continue;
            Native.GetWindowThreadProcessId(candidate, out var id);
            try
            {
                using var process = Process.GetProcessById((int)id);
                if (process.ProcessName != "ShellExperienceHost") continue;
                if (AutomationElement.FromHandle(candidate).FindFirst(TreeScope.Children,
                    new PropertyCondition(AutomationElement.AutomationIdProperty, "ToastCenterScrollViewer")) is not null) return candidate;
            }
            catch (Exception error) when (IsGone(error)) { }
        }
        return 0;
    }

    private void Hide()
    {
        if (!Native.GetWindowRect(window, out var box) || box.Left == Away) return;
        homeX = box.Left;
        Move(Away, Away);
    }

    private void Restore()
    {
        if (!Native.GetWindowRect(window, out var box) || box.Left != Away || Taskbar.Read() is not { } taskbar) return;
        Move(homeX, Math.Min(taskbar.Bounds.Top, taskbar.Monitor.Bottom) - box.Height);
    }

    private void Move(int x, int y) =>
        Native.SetWindowPos(window, 0, x, y, 0, 0, Native.SwpNoSize | Native.SwpNoZOrder | Native.SwpNoActivate);
}
