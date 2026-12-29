// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

global using static LappgNotch.Lang;
using System.Globalization;

namespace LappgNotch;

/// <summary>Hai ngôn ngữ viết cạnh nhau để không bao giờ thiếu bản dịch.</summary>
public static class Lang
{
    /// <summary>
    /// Tiếng Việt khi Windows dùng tiếng Việt, còn lại là tiếng Anh. Chỉ đặt lại trước khi có cửa sổ nào.
    /// Đặt LAPPG_LANG=vi hoặc en để ép khi kiểm tra.
    /// </summary>
    public static bool IsVietnamese { get; set; } =
        (Environment.GetEnvironmentVariable("LAPPG_LANG") ?? CultureInfo.CurrentUICulture.TwoLetterISOLanguageName) == "vi";

    public static CultureInfo Culture => CultureInfo.GetCultureInfo(IsVietnamese ? "vi-VN" : "en-US");

    public static string Tr(string vietnamese, string english) => IsVietnamese ? vietnamese : english;
}
