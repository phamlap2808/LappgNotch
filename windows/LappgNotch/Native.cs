// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Runtime.InteropServices;

namespace LappgNotch;

internal static unsafe partial class Native
{
    public const uint SwpNoSize = 0x1, SwpNoZOrder = 0x4, SwpNoActivate = 0x10;
    public const int GwlExStyle = -20;
    public const nint WsExToolWindow = 0x80, WsExNoActivate = 0x08000000;

    [StructLayout(LayoutKind.Sequential)]
    public struct MonitorInfo { public int Size; public Box Monitor; public Box Work; public uint Flags; }

    [StructLayout(LayoutKind.Sequential)]
    public struct MemoryStatus
    {
        public int Length; public uint Load;
        public ulong TotalPhysical, AvailablePhysical, TotalPageFile, AvailablePageFile, TotalVirtual, AvailableVirtual, AvailableExtended;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct PowerStatus { public byte AcLine, Flag, Percent, Saver; public int Lifetime, FullLifetime; }

    /// <summary>PDH_FMT_COUNTERVALUE_ITEM_W với giá trị double.</summary>
    [StructLayout(LayoutKind.Sequential)]
    public struct CounterItem { public nint Name; public uint Status; public double Value; }

    /// <summary>PROCESSENTRY32W.</summary>
    [StructLayout(LayoutKind.Sequential)]
    public struct ProcessEntry
    {
        public uint Size, Usage, Id; public nint Heap; public uint Module, Threads, Parent; public int Priority; public uint Flags;
        public fixed char Name[260];
    }

    [LibraryImport("kernel32")] public static partial nint CreateToolhelp32Snapshot(uint flags, uint process);
    [LibraryImport("kernel32", EntryPoint = "Process32FirstW")] [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool Process32First(nint snapshot, ref ProcessEntry entry);
    [LibraryImport("kernel32", EntryPoint = "Process32NextW")] [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool Process32Next(nint snapshot, ref ProcessEntry entry);
    [LibraryImport("kernel32")] [return: MarshalAs(UnmanagedType.Bool)] public static partial bool CloseHandle(nint handle);
    [LibraryImport("kernel32", EntryPoint = "WaitNamedPipeW", StringMarshalling = StringMarshalling.Utf16)] [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool WaitNamedPipe(string name, uint timeout);
    [LibraryImport("iphlpapi")] public static partial int GetBestInterfaceEx(byte* address, out uint index);
    [LibraryImport("gdi32")] [return: MarshalAs(UnmanagedType.Bool)] public static partial bool DeleteObject(nint item);
    [LibraryImport("user32")] public static partial nint GetForegroundWindow();
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] public static partial bool SetForegroundWindow(nint window);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] public static partial bool ShowWindow(nint window, int command);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] public static partial bool IsIconic(nint window);
    [LibraryImport("user32", EntryPoint = "FindWindowW", StringMarshalling = StringMarshalling.Utf16)]
    public static partial nint FindWindow(string? className, string? title);
    [LibraryImport("user32", EntryPoint = "FindWindowExW", StringMarshalling = StringMarshalling.Utf16)]
    public static partial nint FindWindowEx(nint parent, nint after, string? className, string? title);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GetWindowRect(nint window, out Box box);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool IsWindow(nint window);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool IsWindowVisible(nint window);
    [LibraryImport("user32")] public static partial uint GetDpiForWindow(nint window);
    [LibraryImport("user32")] public static partial nint MonitorFromWindow(nint window, uint flags);
    [LibraryImport("user32", EntryPoint = "GetMonitorInfoW")] [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GetMonitorInfo(nint monitor, ref MonitorInfo info);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool SetWindowPos(nint window, nint after, int x, int y, int width, int height, uint flags);
    [LibraryImport("user32", EntryPoint = "GetWindowLongPtrW")] public static partial nint GetWindowLongPtr(nint window, int index);
    [LibraryImport("user32", EntryPoint = "SetWindowLongPtrW")] public static partial nint SetWindowLongPtr(nint window, int index, nint value);
    [LibraryImport("user32")] public static partial nint WindowFromPoint(long point);
    [LibraryImport("user32", EntryPoint = "GetClassNameW")] public static partial int GetClassName(nint window, char* name, int length);
    [LibraryImport("user32")] public static partial uint GetWindowThreadProcessId(nint window, out uint process);
    [LibraryImport("user32")] public static partial nint GetAncestor(nint window, uint flags);
    [LibraryImport("user32", EntryPoint = "SendMessageTimeoutW", StringMarshalling = StringMarshalling.Utf16)]
    public static partial nint SendMessageTimeout(nint window, uint message, nint wParam, string lParam, uint flags, uint timeout, out nint result);
    [LibraryImport("user32", EntryPoint = "ChangeDisplaySettingsW")] public static partial int ChangeDisplaySettings(byte* mode, uint flags);
    [LibraryImport("shell32")] public static partial int SHQueryUserNotificationState(out int state);
    [LibraryImport("user32")] public static partial nint SetWinEventHook(uint first, uint last, nint module,
        delegate* unmanaged<nint, uint, nint, int, int, uint, uint, void> callback, uint process, uint thread, uint flags);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] public static partial bool UnhookWinEvent(nint hook);
    [LibraryImport("dwmapi")] public static partial int DwmGetWindowAttribute(nint window, int attribute, out int value, int size);
    [LibraryImport("dwmapi")] public static partial int DwmSetWindowAttribute(nint window, int attribute, in int value, int size);
    [LibraryImport("kernel32")] [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GetSystemTimes(out long idle, out long kernel, out long user);
    [LibraryImport("kernel32")] [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GlobalMemoryStatusEx(ref MemoryStatus status);
    [LibraryImport("kernel32")] [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GetSystemPowerStatus(out PowerStatus status);
    [LibraryImport("pdh", EntryPoint = "PdhOpenQueryW")] public static partial uint PdhOpenQuery(nint source, nint user, out nint query);
    [LibraryImport("pdh", EntryPoint = "PdhAddEnglishCounterW", StringMarshalling = StringMarshalling.Utf16)]
    public static partial uint PdhAddEnglishCounter(nint query, string path, nint user, out nint counter);
    [LibraryImport("pdh")] public static partial uint PdhCollectQueryData(nint query);
    [LibraryImport("pdh", EntryPoint = "PdhGetFormattedCounterArrayW")]
    public static partial uint PdhGetFormattedCounterArray(nint counter, uint format, ref uint size, out uint count, byte* items);
}
