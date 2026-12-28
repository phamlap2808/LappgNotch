// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Windows.Automation;
using Windows.Data.Xml.Dom;
using Windows.UI.Notifications;
using Windows.UI.Notifications.Management;

namespace LappgNotch;

/// <summary>Thử nghiệm: đọc và giấu toast của Windows bằng cách nào.</summary>
internal static class ToastProbe
{
    private const string PowerShell = @"{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe";

    public static void Send(string title, string body)
    {
        var xml = new XmlDocument();
        xml.LoadXml($"<toast><visual><binding template='ToastGeneric'><text>{title}</text><text>{body}</text></binding></visual></toast>");
        ToastNotificationManager.CreateToastNotifier(PowerShell).Show(new ToastNotification(xml));
    }

    public static async Task Run(List<string> log, Action<string> capture)
    {
        Native.SHQueryUserNotificationState(out var state);
        log.Add($"PROBE state {state}");
        try { log.Add($"PROBE access {await UserNotificationListener.Current.RequestAccessAsync()}"); }
        catch (Exception error) { log.Add($"PROBE access error {error.GetType().Name} {error.HResult:X} {error.Message}"); }
        try { Send("Toast LAPPG", "Nội dung toast"); log.Add($"PROBE sent, setting {ToastNotificationManager.CreateToastNotifier(PowerShell).Setting}"); }
        catch (Exception error) { log.Add($"PROBE send error {error.HResult:X} {error.Message}"); }
        for (var i = 0; i < 8; i++)
        {
            await Task.Delay(400);
            if (i == 3) capture("probe-toast");
            log.Add($"PROBE t{i} " + string.Join(" | ", Windows()));
        }
        try
        {
            var list = await UserNotificationListener.Current.GetNotificationsAsync(NotificationKinds.Toast);
            log.Add($"PROBE listener count {list.Count}");
            foreach (var item in list.Take(5))
                log.Add($"PROBE item {item.Id} {item.AppInfo?.DisplayInfo?.DisplayName} {string.Join("/", item.Notification.Visual.GetBinding(KnownNotificationBindings.ToastGeneric)?.GetTextElements().Select(t => t.Text) ?? [])}");
        }
        catch (Exception error) { log.Add($"PROBE list error {error.HResult:X} {error.Message}"); }

        // Giấu: dời cửa sổ toast ra ngoài màn hình.
        Send("Toast LAPPG hai", "Dời đi");
        for (var i = 0; i < 12; i++)
        {
            await Task.Delay(200);
            foreach (AutomationElement window in Find())
            {
                var handle = (nint)window.Current.NativeWindowHandle;
                var ok = Native.SetWindowPos(handle, 0, -5000, -5000, 0, 0, Native.SwpNoSize | Native.SwpNoZOrder | Native.SwpNoActivate);
                Native.GetWindowRect(handle, out var box);
                if (i is 0 or 4 or 11) { log.Add($"PROBE move {handle:X} {ok} -> {box}"); Dump(window, 1, log); }
            }
            if (i == 6) capture("probe-moved");
        }
    }

    private static AutomationElement[] Find()
    {
        try
        {
            return [.. AutomationElement.RootElement.FindAll(TreeScope.Children, Condition.TrueCondition).Cast<AutomationElement>()
                .Where(w => w.Current.ClassName == "Windows.UI.Core.CoreWindow")];
        }
        catch (ElementNotAvailableException) { return []; }
    }

    private static IEnumerable<string> Windows() => Find().Select(w =>
        $"{w.Current.Name} aid={w.Current.AutomationId} pid={w.Current.ProcessId} {w.Current.BoundingRectangle}");

    private static void Dump(AutomationElement element, int depth, List<string> log)
    {
        if (depth > 7) return;
        try
        {
            log.Add($"PROBE {new string(' ', depth * 2)}{element.Current.ControlType.ProgrammaticName} aid={element.Current.AutomationId} class={element.Current.ClassName} name={element.Current.Name}");
            foreach (AutomationElement child in element.FindAll(TreeScope.Children, Condition.TrueCondition)) Dump(child, depth + 1, log);
        }
        catch (ElementNotAvailableException) { }
    }
}
