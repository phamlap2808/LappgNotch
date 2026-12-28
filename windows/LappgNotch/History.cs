// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

namespace LappgNotch;

internal sealed record HistoryItem(Toast Toast, DateTime Time)
{
    public string When => Time.Date == DateTime.Today ? $"{Time:HH:mm}" : $"{Time:d/M HH:mm}";
}

/// <summary>Các thông báo đã hiện, mới nhất trước. Chỉ nằm trong bộ nhớ, không ghi ra đĩa.</summary>
internal sealed class History
{
    public const int Capacity = 100;
    private readonly List<HistoryItem> items = [];

    public IReadOnlyList<HistoryItem> Items => [.. items];
    public int Unread { get; private set; }

    public void Add(Toast toast, DateTime time)
    {
        items.Insert(0, new(toast, time));
        if (items.Count > Capacity) items.RemoveAt(Capacity);
        Unread = Math.Min(Unread + 1, items.Count);
    }

    public void MarkRead() => Unread = 0;
    public void Clear() { items.Clear(); Unread = 0; }
}
