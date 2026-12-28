// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Windows;
using System.Windows.Media;
using Microsoft.Win32;

namespace LappgNotch;

/// <summary>Theo giao diện sáng/tối của Windows. Thanh tác vụ và app có thể chọn khác nhau.</summary>
internal static class Theme
{
    private const string Key = @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";

    public static bool IsTaskbarDark => Registry.GetValue(Key, "SystemUsesLightTheme", 0) is not 1;

    /// <summary>Bảng bật lên từ thanh tác vụ đi theo giao diện của thanh tác vụ, như bảng cài đặt nhanh.</summary>
    public static void Apply(ResourceDictionary resources)
    {
        var dark = IsTaskbarDark;
        Set("Text", dark ? 0xFFFFFFFF : 0xE4000000);
        Set("SubtleText", dark ? 0xC5FFFFFF : 0x9E000000);
        Set("Line", dark ? 0x18FFFFFF : 0x14000000);
        Set("Hover", dark ? 0x18FFFFFF : 0x10000000);
        Set("Button", dark ? 0x1CFFFFFF : 0xB3FFFFFF);
        // Lớp phủ giữ chữ đọc được dù nền Acrylic có màu gì; đặc hẳn khi Windows không có Acrylic.
        Set("Panel", HasBackdrop ? (dark ? 0xB82C2C2C : 0xB8F9F9F9) : dark ? 0xFF2C2C2C : 0xFFF9F9F9);

        void Set(string key, long argb) => resources[key] = new SolidColorBrush(Color.FromArgb(
            (byte)(argb >> 24), (byte)(argb >> 16), (byte)(argb >> 8), (byte)argb));
    }

    /// <summary>DWMWA_SYSTEMBACKDROP_TYPE có từ Windows 11 22H2.</summary>
    public static bool HasBackdrop => Environment.OSVersion.Version.Build >= 22621;
}
