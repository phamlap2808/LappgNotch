// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.ComponentModel;
using System.Runtime.InteropServices;

namespace LappgNotch;

/// <summary>Các việc với Wi-Fi qua dịch vụ WLAN của Windows. Có việc mất vài giây nên gọi ngoài luồng giao diện.</summary>
internal static unsafe partial class WifiControl
{
    public const int AccessDenied = 5;

    [LibraryImport("wlanapi")] private static partial int WlanOpenHandle(uint version, nint reserved, out uint negotiated, out nint client);
    [LibraryImport("wlanapi")] private static partial int WlanCloseHandle(nint client, nint reserved);
    [LibraryImport("wlanapi")] private static partial int WlanEnumInterfaces(nint client, nint reserved, out byte* list);
    [LibraryImport("wlanapi")] private static partial void WlanFreeMemory(void* memory);
    [LibraryImport("wlanapi")] private static partial int WlanScan(nint client, in Guid card, nint ssid, nint data, nint reserved);
    [LibraryImport("wlanapi")] private static partial int WlanGetAvailableNetworkList(nint client, in Guid card, uint flags, nint reserved, out byte* list);
    [LibraryImport("wlanapi")] private static partial int WlanQueryInterface(nint client, in Guid card, int opcode, nint reserved, out int size, out byte* data, nint type);
    [LibraryImport("wlanapi")] private static partial int WlanSetInterface(nint client, in Guid card, int opcode, int size, void* data, nint reserved);
    [LibraryImport("wlanapi", StringMarshalling = StringMarshalling.Utf16)]
    private static partial int WlanSetProfile(nint client, in Guid card, uint flags, string xml, string? security, [MarshalAs(UnmanagedType.Bool)] bool overwrite, nint reserved, out uint reason);
    [LibraryImport("wlanapi", StringMarshalling = StringMarshalling.Utf16)]
    private static partial int WlanDeleteProfile(nint client, in Guid card, string name, nint reserved);
    [LibraryImport("wlanapi")] private static partial int WlanConnect(nint client, in Guid card, in Connection parameters, nint reserved);

    /// <summary>WLAN_CONNECTION_PARAMETERS.</summary>
    [StructLayout(LayoutKind.Sequential)]
    private struct Connection { public int Mode; public char* Profile; public nint Ssid, Bssids; public int BssType; public uint Flags; }

    private const int RadioState = 4, Connected = 1;

    /// <summary>Mở dịch vụ với card Wi-Fi đầu tiên. Trả về mặc định khi máy không có Wi-Fi.</summary>
    private static T? With<T>(Func<nint, Guid, int, T> work)
    {
        try { if (WlanOpenHandle(2, 0, out _, out var client) == 0) return With(client, work); }
        catch (DllNotFoundException) { } // Windows Server không cài Wi-Fi
        return default;
    }

    private static T? With<T>(nint client, Func<nint, Guid, int, T> work)
    {
        try
        {
            if (WlanEnumInterfaces(client, 0, out var list) != 0) return default;
            Guid card;
            int state;
            try
            {
                if (*(int*)list == 0) return default;
                card = *(Guid*)(list + 8);          // WLAN_INTERFACE_INFO: GUID, mô tả 256 ký tự, trạng thái
                state = *(int*)(list + 8 + 16 + 512);
            }
            finally { WlanFreeMemory(list); }
            return work(client, card, state);
        }
        finally { _ = WlanCloseHandle(client, 0); }
    }

    private static void Require(int error) { if (error != 0) throw new Win32Exception(error); }

    /// <summary>null khi máy không có Wi-Fi.</summary>
    public static bool? IsOn => With(bool? (client, card, _) =>
    {
        if (WlanQueryInterface(client, card, RadioState, 0, out _, out var data, 0) != 0) return null;
        try
        {
            // WLAN_RADIO_STATE: số phần thu phát, rồi từng bộ {chỉ số, công tắc phần mềm, công tắc cứng}; 1 là bật.
            for (var i = 0; i < Math.Min(*(int*)data, 64); i++)
            {
                var radio = (int*)(data + 4) + i * 3;
                if (radio[1] == 1 && radio[2] == 1) return true;
            }
            return false;
        }
        finally { WlanFreeMemory(data); }
    });

    public static void SetPower(bool on) => With((client, card, _) =>
    {
        var radio = stackalloc int[3];
        Require(WlanQueryInterface(client, card, RadioState, 0, out _, out var data, 0));
        try
        {
            for (var i = 0; i < Math.Min(*(int*)data, 64); i++)
            {
                (radio[0], radio[1], radio[2]) = (((int*)(data + 4))[i * 3], on ? 1 : 2, 0);
                Require(WlanSetInterface(client, card, RadioState, 12, radio, 0));
            }
        }
        finally { WlanFreeMemory(data); }
        return true;
    });

    /// <summary>Windows 11 giấu danh sách này (lỗi AccessDenied) khi quyền Vị trí đang tắt.</summary>
    public static List<WifiNetwork> List() => With((client, card, _) =>
    {
        Require(WlanGetAvailableNetworkList(client, card, 0, 0, out var list));
        try { return WifiNetwork.Parse(new ReadOnlySpan<byte>(list, 8 + Math.Max(0, *(int*)list) * 628)); }
        finally { WlanFreeMemory(list); }
    }) ?? [];

    /// <summary>Quét mất tối đa khoảng 4 giây theo tài liệu của Windows.</summary>
    public static List<WifiNetwork> Scan()
    {
        With((client, card, _) => { Require(WlanScan(client, card, 0, 0, 0)); return true; });
        Thread.Sleep(4000);
        return List();
    }

    /// <summary>Trả về false khi không nối được trong 15 giây, thường là do sai mật khẩu.</summary>
    public static bool Join(WifiNetwork network, string? password)
    {
        var profile = network.IsKnown && password is null ? network.Profile : network.Name;
        var isNew = !network.IsKnown;
        With((client, card, _) =>
        {
            if (isNew || password is not null)
                Require(WlanSetProfile(client, card, 0, network.ProfileXml(password), null, true, 0, out var _));
            fixed (char* name = profile)
                Require(WlanConnect(client, card, new Connection { Mode = 0, Profile = name, BssType = 1 }, 0));
            return true;
        });
        for (var i = 0; i < 15; i++)
        {
            Thread.Sleep(1000);
            if (i > 0 && With((_, _, state) => state) == Connected && List().Exists(item => item.IsCurrent && item.Name == network.Name)) return true;
        }
        // Đừng để lại hồ sơ hỏng, Windows sẽ cứ thử nối lại bằng mật khẩu sai.
        if (isNew) With((client, card, _) => WlanDeleteProfile(client, card, profile, 0));
        return false;
    }
}
