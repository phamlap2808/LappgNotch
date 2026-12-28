// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.ComponentModel;
using System.Diagnostics;

namespace LappgNotch;

/// <summary>Tìm cửa sổ chứa một trợ lý chạy trong terminal hay trình soạn thảo.</summary>
internal static class ProcessTree
{
    public static int Parent(int process) => Parents().GetValueOrDefault(process);

    /// <param name="isPrompt">Người dùng vừa gõ yêu cầu, nên cửa sổ ở trước chính là cửa sổ của phiên.</param>
    public static (nint Window, string App) FindWindow(int process, bool isPrompt)
    {
        var front = isPrompt ? Native.GetForegroundWindow() : 0;
        Native.GetWindowThreadProcessId(front, out var frontProcess);
        var parents = Parents();
        var seen = new HashSet<int>();
        for (var id = process; id > 4 && seen.Add(id); id = parents.GetValueOrDefault(id))
        {
            if (Describe(id) is not { } found) continue;
            if (found.App is "explorer" or "services") break;
            // Windows Terminal và VS Code dùng một tiến trình cho nhiều cửa sổ.
            if (id == frontProcess) return (front, found.App);
            if (found.Window != 0) return found;
        }
        // Windows Terminal nhận phiên mở từ Start thì không phải tiến trình cha.
        return front != 0 && Describe((int)frontProcess) is { App: "WindowsTerminal" } terminal ? (front, terminal.App) : (0, "");
    }

    private static (nint Window, string App)? Describe(int id)
    {
        try
        {
            using var process = Process.GetProcessById(id);
            return (process.MainWindowHandle, process.ProcessName);
        }
        catch (Exception error) when (error is ArgumentException or InvalidOperationException or Win32Exception) { return null; }
    }

    private static unsafe Dictionary<int, int> Parents()
    {
        var parents = new Dictionary<int, int>();
        var snapshot = Native.CreateToolhelp32Snapshot(2, 0);
        if (snapshot == -1) return parents;
        var entry = new Native.ProcessEntry { Size = (uint)sizeof(Native.ProcessEntry) };
        for (var more = Native.Process32First(snapshot, ref entry); more; more = Native.Process32Next(snapshot, ref entry))
            parents[(int)entry.Id] = (int)entry.Parent;
        Native.CloseHandle(snapshot);
        return parents;
    }
}
