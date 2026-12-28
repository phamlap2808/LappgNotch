// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Windows.Automation;
using Windows.Data.Xml.Dom;
using Windows.UI.Notifications;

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
        await TurnOffDoNotDisturb(log);
        capture("probe-settings");
        foreach (var process in System.Diagnostics.Process.GetProcessesByName("SystemSettings")) process.Kill();
        await Task.Delay(1500);
        Native.SHQueryUserNotificationState(out var state);
        log.Add($"PROBE state {state}");
        log.Add("PROBE idle " + string.Join(" | ", CoreWindows()));
        Send("Toast LAPPG", "Nội dung toast");
        await Task.Delay(1500);
        log.Add("PROBE shown " + string.Join(" | ", CoreWindows()));
        var toast = Native.GetAncestor(Native.WindowFromPoint((long)980 << 32 | 1580u), 2);
        log.Add($"PROBE at point {Info(toast)}");
        Dump(AutomationElement.FromHandle(toast), 1, log);
        await Task.Delay(8000);
        log.Add("PROBE after " + string.Join(" | ", CoreWindows()));

        Send("Toast LAPPG hai", "Dời đi");
        for (var i = 0; i < 100; i++)
        {
            await Task.Delay(16);
            Native.GetWindowRect(toast, out var old);
            var ok = Native.SetWindowPos(toast, 0, -5000, -5000, 0, 0, Native.SwpNoSize | Native.SwpNoZOrder | Native.SwpNoActivate);
            var code = System.Runtime.InteropServices.Marshal.GetLastSystemError();
            if (i % 12 == 0) log.Add($"PROBE move t{i} {ok} err {code} {old} -> {Info(toast)}");
            if (i == 60) capture("probe-moved");
        }
        await Task.Delay(8000);
        log.Add($"PROBE rest {Info(toast)}");
        Send("Toast LAPPG ba", "Sau khi dời");
        await Task.Delay(1500);
        log.Add($"PROBE third {Info(toast)}");
        capture("probe-third");
        await Task.Delay(7000);
        // Trung tâm thông báo: Win+N.
        foreach (var (key, up) in new (byte, uint)[] { (0x5B, 0), (0x4E, 0), (0x4E, 2), (0x5B, 2) }) Native.keybd_event(key, 0, up, 0);
        await Task.Delay(2000);
        log.Add("PROBE center " + string.Join(" | ", CoreWindows()));
        capture("probe-center");
        foreach (var (key, up) in new (byte, uint)[] { (0x1B, 0), (0x1B, 2) }) Native.keybd_event(key, 0, up, 0);
        await Task.Delay(1000);
    }

    private static List<string> CoreWindows()
    {
        var found = new List<string>();
        for (nint w = 0; (w = Native.FindWindowEx(0, w, "Windows.UI.Core.CoreWindow", null)) != 0;) found.Add(Info(w));
        return found;
    }

    private static unsafe string Info(nint window)
    {
        var name = stackalloc char[128];
        var length = Native.GetWindowText(window, name, 128);
        var kind = stackalloc char[128];
        var kindLength = Native.GetClassName(window, kind, 128);
        Native.GetWindowThreadProcessId(window, out var id);
        Native.GetWindowRect(window, out var box);
        Native.DwmGetWindowAttribute(window, 14, out var cloaked, 4);
        return $"{window:X} '{new string(name, 0, length)}' {new string(kind, 0, kindLength)} {System.Diagnostics.Process.GetProcessById((int)id).ProcessName} [{box.Left},{box.Top},{box.Right},{box.Bottom}] visible={Native.IsWindowVisible(window)} cloaked={cloaked}";
    }

    private static async Task TurnOffDoNotDisturb(List<string> log)
    {
        System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("ms-settings:notifications") { UseShellExecute = true });
        for (var i = 0; i < 20; i++)
        {
            await Task.Delay(500);
            var toggles = Top().Where(w => w.Current.Name.Contains("Settings")).SelectMany(w => w.FindAll(TreeScope.Descendants,
                new PropertyCondition(AutomationElement.IsTogglePatternAvailableProperty, true)).Cast<AutomationElement>()).ToArray();
            if (toggles.FirstOrDefault(t => t.Current.Name.Contains("disturb", StringComparison.OrdinalIgnoreCase)) is not { } toggle) continue;
            var pattern = (TogglePattern)toggle.GetCurrentPattern(TogglePattern.Pattern);
            log.Add($"PROBE dnd {toggle.Current.Name} {pattern.Current.ToggleState}");
            if (pattern.Current.ToggleState == ToggleState.On) pattern.Toggle();
            await Task.Delay(1000);
            log.Add($"PROBE dnd now {pattern.Current.ToggleState}");
            return;
        }
        log.Add("PROBE dnd toggle not found");
    }

    private static AutomationElement[] Top() =>
        [.. AutomationElement.RootElement.FindAll(TreeScope.Children, Condition.TrueCondition).Cast<AutomationElement>()];

    private static void Dump(AutomationElement element, int depth, List<string> log)
    {
        if (depth > 7) return;
        try
        {
            log.Add($"PROBE {new string(' ', depth * 2)}{element.Current.ControlType.ProgrammaticName} aid={element.Current.AutomationId} class={element.Current.ClassName} name={element.Current.Name} patterns={string.Join(",", element.GetSupportedPatterns().Select(x => x.ProgrammaticName))} {element.Current.BoundingRectangle}");
            foreach (AutomationElement child in element.FindAll(TreeScope.Children, Condition.TrueCondition)) Dump(child, depth + 1, log);
        }
        catch (ElementNotAvailableException) { }
    }
}
