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
        var before = Top().Select(w => w.Current.NativeWindowHandle).ToHashSet();
        Send("Toast LAPPG", "Nội dung toast");
        var dumped = false;
        for (var i = 0; i < 25; i++)
        {
            await Task.Delay(100);
            var now = Top().Where(w => !before.Contains(w.Current.NativeWindowHandle)).ToArray();
            if (i % 6 == 0) log.Add($"PROBE t{i} " + string.Join(" | ", now.Select(Line)));
            if (i == 14) capture("probe-toast");
            if (i < 12 || dumped || now.Length == 0) continue;
            dumped = true;
            foreach (var window in now) Dump(window, 1, log);
        }
        await Task.Delay(7000);
        log.Add("PROBE after " + string.Join(" | ", Top().Where(w => !before.Contains(w.Current.NativeWindowHandle)).Select(Line)));

        Send("Toast LAPPG hai", "Dời đi");
        for (var i = 0; i < 25; i++)
        {
            await Task.Delay(100);
            foreach (var window in Top().Where(w => !before.Contains(w.Current.NativeWindowHandle)))
            {
                var handle = (nint)window.Current.NativeWindowHandle;
                Native.GetWindowRect(handle, out var old);
                var ok = Native.SetWindowPos(handle, 0, -5000, -5000, 0, 0, Native.SwpNoSize | Native.SwpNoZOrder | Native.SwpNoActivate);
                Native.GetWindowRect(handle, out var box);
                if (i % 5 == 0) log.Add($"PROBE move t{i} {handle:X} {ok} {old} -> {box}");
            }
            if (i == 14) capture("probe-moved");
        }
        await Task.Delay(6000);
        Send("Toast LAPPG ba", "Sau khi dời");
        await Task.Delay(1500);
        log.Add("PROBE third " + string.Join(" | ", Top().Where(w => !before.Contains(w.Current.NativeWindowHandle)).Select(Line)));
        capture("probe-third");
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

    private static string Line(AutomationElement w) =>
        $"{w.Current.Name} class={w.Current.ClassName} proc={System.Diagnostics.Process.GetProcessById(w.Current.ProcessId).ProcessName} {w.Current.BoundingRectangle}";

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
