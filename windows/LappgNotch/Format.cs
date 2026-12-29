// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

namespace LappgNotch;

public static class Format
{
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
        < 60 => Tr($"{Math.Max(1, (int)time.TotalSeconds)} giây", $"{Math.Max(1, (int)time.TotalSeconds)}s"),
        < 3600 => time.Seconds == 0 ? Tr($"{time.Minutes} phút", $"{time.Minutes}m") : Tr($"{time.Minutes} phút {time.Seconds} giây", $"{time.Minutes}m {time.Seconds}s"),
        _ => time.Minutes == 0 ? Tr($"{(int)time.TotalHours} giờ", $"{(int)time.TotalHours}h") : Tr($"{(int)time.TotalHours} giờ {time.Minutes} phút", $"{(int)time.TotalHours}h {time.Minutes}m"),
    };

    public static string Elapsed(TimeSpan time) => time.TotalHours >= 1
        ? $"{(int)time.TotalHours}:{time.Minutes:00}:{time.Seconds:00}"
        : $"{time.Minutes}:{time.Seconds:00}";
}
