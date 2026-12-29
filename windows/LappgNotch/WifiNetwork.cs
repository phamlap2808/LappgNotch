// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Buffers.Binary;
using System.Security;
using System.Text;

namespace LappgNotch;

public enum WifiSecurity { Open, Password, Enterprise }

/// <summary>Signal từ 0 tới 100.</summary>
public sealed record WifiNetwork(string Name, int Signal, WifiSecurity Security, bool IsKnown, bool IsCurrent = false, bool IsWpa3 = false, string Profile = "")
{
    /// <summary>Đọc WLAN_AVAILABLE_NETWORK_LIST. Mỗi mục dài 628 byte, không phụ thuộc kiến trúc máy.</summary>
    public static List<WifiNetwork> Parse(ReadOnlySpan<byte> list)
    {
        const int header = 8, size = 628;
        var count = Math.Min(Int(list, 0), (list.Length - header) / size);
        var found = new List<WifiNetwork>();
        for (var i = 0; i < count; i++)
        {
            var item = list.Slice(header + i * size, size);
            var length = Math.Clamp(Int(item, 512), 0, 32);
            var name = Encoding.UTF8.GetString(item.Slice(516, length));
            if (string.IsNullOrWhiteSpace(name)) continue; // mạng ẩn
            int auth = Int(item, 612), flags = Int(item, 620);
            var security = Int(item, 608) == 0 ? WifiSecurity.Open : auth is 3 or 6 or 8 or 11 ? WifiSecurity.Enterprise : WifiSecurity.Password;
            var profile = Encoding.Unicode.GetString(item[..512]);
            found.Add(new(name, Math.Clamp(Int(item, 604), 0, 100), security, (flags & 2) != 0, (flags & 1) != 0, auth == 9, profile[..Math.Max(0, profile.IndexOf('\0'))]));
        }
        return Merge(found);
    }

    /// <summary>Windows trả một mục cho mạng và một mục cho hồ sơ đã lưu của nó: gộp lại. Mạng quen lên trước, rồi tới sóng mạnh.</summary>
    public static List<WifiNetwork> Merge(IEnumerable<WifiNetwork> found) =>
    [
        .. found.GroupBy(network => network.Name)
            .Select(group => group.OrderByDescending(network => network.IsKnown).ThenByDescending(network => network.Signal).First() with
            {
                Signal = group.Max(network => network.Signal), IsCurrent = group.Any(network => network.IsCurrent),
            })
            .OrderByDescending(network => network.IsCurrent).ThenByDescending(network => network.IsKnown)
            .ThenByDescending(network => network.Signal).ThenBy(network => network.Name, StringComparer.Ordinal),
    ];

    /// <summary>Hồ sơ để Windows nối vào mạng này. Tên mạng ghi dạng hex nên ký tự lạ vẫn đúng.</summary>
    public string ProfileXml(string? password)
    {
        var name = SecurityElement.Escape(Name);
        var security = password is null
            ? "<authEncryption><authentication>open</authentication><encryption>none</encryption><useOneX>false</useOneX></authEncryption>"
            : $"<authEncryption><authentication>{(IsWpa3 ? "WPA3SAE" : "WPA2PSK")}</authentication><encryption>AES</encryption><useOneX>false</useOneX></authEncryption>"
              + $"<sharedKey><keyType>passPhrase</keyType><protected>false</protected><keyMaterial>{SecurityElement.Escape(password)}</keyMaterial></sharedKey>";
        return $"<?xml version=\"1.0\"?><WLANProfile xmlns=\"http://www.microsoft.com/networking/WLAN/profile/v1\"><name>{name}</name>"
            + $"<SSIDConfig><SSID><hex>{Convert.ToHexString(Encoding.UTF8.GetBytes(Name))}</hex><name>{name}</name></SSID></SSIDConfig>"
            + $"<connectionType>ESS</connectionType><connectionMode>auto</connectionMode><MSM><security>{security}</security></MSM></WLANProfile>";
    }

    private static int Int(ReadOnlySpan<byte> bytes, int offset) => BinaryPrimitives.ReadInt32LittleEndian(bytes[offset..]);
}
