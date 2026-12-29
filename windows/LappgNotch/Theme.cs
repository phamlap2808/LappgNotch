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
        Set("Text", dark ? 0xFFFFFFFF : 0xFF1B1B1B);
        Set("SubtleText", dark ? 0xFFB4B4B4 : 0xFF5F5F5F);
        Set("Panel", dark ? 0xFF1F1F1F : 0xFFF3F3F3);
        resources["Fade"] = new LinearGradientBrush(((SolidColorBrush)resources["Panel"]).Color with { A = 0 }, ((SolidColorBrush)resources["Panel"]).Color, 90);
        Set("Card", dark ? 0xFF2A2A2A : 0xFFFFFFFF);
        Set("Cutout", dark ? 0xFF2A2A2A : 0xFFFFFFFF);
        Set("Edge", dark ? 0xFF3D3D3D : 0xFFD9D9D9);
        Set("Line", dark ? 0x12FFFFFF : 0x12000000);
        Set("Track", dark ? 0x2EFFFFFF : 0x21000000);
        Set("Hover", dark ? 0x12FFFFFF : 0x0C000000);
        Set("Button", dark ? 0xFF383838 : 0xFFE4E4E4);
        Set("SwitchOn", dark ? 0xFF4CC2FF : 0xFF005FB8);
        Set("OnAccent", dark ? 0xFF1B1B1B : 0xFFFFFFFF);

        void Set(string key, long argb) => resources[key] = new SolidColorBrush(Color.FromArgb(
            (byte)(argb >> 24), (byte)(argb >> 16), (byte)(argb >> 8), (byte)argb));
    }
}
