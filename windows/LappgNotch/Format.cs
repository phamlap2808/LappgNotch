// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Globalization;

namespace LappgNotch;

public static class Format
{
    private static readonly CultureInfo Culture = CultureInfo.GetCultureInfo("vi-VN");

    public static string Percent(double? value) => value is { } v ? $"{Math.Round(v * 100):0}%" : "–";

    public static string Rate(double? bytesPerSecond) => bytesPerSecond switch
    {
        null => "–",
        < 1_000_000 => $"{Math.Round(bytesPerSecond.Value / 1000):0} KB/s",
        < 100_000_000 => (bytesPerSecond.Value / 1_000_000).ToString("0.0", Culture) + " MB/s",
        _ => $"{Math.Round(bytesPerSecond.Value / 1_000_000):0} MB/s",
    };

    public static string Duration(TimeSpan time) => time.TotalSeconds switch
    {
        < 60 => $"{Math.Max(1, (int)time.TotalSeconds)} giây",
        < 3600 => time.Seconds == 0 ? $"{time.Minutes} phút" : $"{time.Minutes} phút {time.Seconds} giây",
        _ => time.Minutes == 0 ? $"{(int)time.TotalHours} giờ" : $"{(int)time.TotalHours} giờ {time.Minutes} phút",
    };

    public static string Elapsed(TimeSpan time) => time.TotalHours >= 1
        ? $"{(int)time.TotalHours}:{time.Minutes:00}:{time.Seconds:00}"
        : $"{time.Minutes}:{time.Seconds:00}";
}
