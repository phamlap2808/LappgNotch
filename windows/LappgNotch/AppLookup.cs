// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Collections.Concurrent;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace LappgNotch;

/// <summary>Tìm app theo tên hiện trên banner, trong danh sách app của menu Start.</summary>
internal static class AppLookup
{
    private static readonly ConcurrentDictionary<string, (string? Id, ImageSource? Icon)> Known = new();
    private static readonly Lock Reading = new();
    private static Dictionary<string, string> apps = [];

    /// <summary>Đọc sẵn danh sách app để thông báo đầu tiên kịp có biểu tượng.</summary>
    public static void Warm() => Task.Run(() => { lock (Reading) if (apps.Count == 0) apps = ReadApps(); });

    /// <summary>Đọc cả danh sách app mất chút thời gian: gọi trên luồng nền trước khi hiện.</summary>
    public static Task Prepare(string name) => Task.Run(() => Find(name));

    /// <summary>Biểu tượng đã tìm được; null khi chưa tìm hoặc không có.</summary>
    public static ImageSource? Icon(string name) => Known.GetValueOrDefault(name).Icon;

    /// <summary>Mở app, hoặc đưa nó ra trước nếu đang chạy.</summary>
    public static bool Open(string name)
    {
        if (Find(name).Id is not { } id) return false;
        Process.Start(new ProcessStartInfo("explorer.exe") { ArgumentList = { $@"shell:AppsFolder\{id}" } });
        return true;
    }

    private static (string? Id, ImageSource? Icon) Find(string name)
    {
        if (Known.TryGetValue(name, out var known)) return known;
        var id = AppId(name);
        var found = (id, id is null ? null : LoadIcon(id));
        // Chỉ nhớ khi tìm được: Explorer đang bận thì lần này hỏng nhưng lần sau có thể được.
        if (found.Item2 is not null) Known[name] = found;
        return found;
    }

    private static string? AppId(string name)
    {
        lock (Reading)
        {
            if (apps.TryGetValue(name, out var id)) return id;
            apps = ReadApps(); // app mới cài
            return apps.GetValueOrDefault(name);
        }
    }

    private static Dictionary<string, string> ReadApps()
    {
        var found = new Dictionary<string, string>(StringComparer.CurrentCultureIgnoreCase);
        try
        {
            dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application")!)!;
            foreach (var item in shell.NameSpace("shell:AppsFolder").Items())
                found.TryAdd((string)item.Name, (string)item.Path);
        }
        catch (Exception error) when (error is COMException or Microsoft.CSharp.RuntimeBinder.RuntimeBinderException) { }
        return found;
    }

    private static ImageSource? LoadIcon(string id)
    {
        nint bitmap = 0;
        try
        {
            SHCreateItemFromParsingName($@"shell:AppsFolder\{id}", 0, typeof(IShellItemImageFactory).GUID, out var factory);
            const int iconOnly = 4;
            factory.GetImage(new Size64(64, 64), iconOnly, out bitmap);
            var image = Imaging.CreateBitmapSourceFromHBitmap(bitmap, 0, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
            image.Freeze();
            return image;
        }
        catch (Exception error) when (error is COMException or ArgumentException or System.IO.IOException) { return null; }
        finally { if (bitmap != 0) Native.DeleteObject(bitmap); }
    }

    [StructLayout(LayoutKind.Sequential)]
    private readonly record struct Size64(int Width, int Height);

    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IShellItemImageFactory { void GetImage(Size64 size, int flags, out nint bitmap); }

    [DllImport("shell32", CharSet = CharSet.Unicode, PreserveSig = false)]
    private static extern void SHCreateItemFromParsingName(string path, nint context, in Guid type, out IShellItemImageFactory item);
}
