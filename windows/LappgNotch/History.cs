// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

namespace LappgNotch;

/// <summary>Một thông báo đã hiện: của app khác (Toast) hoặc của trợ lý (Alert).</summary>
internal sealed partial record HistoryItem(Toast? Toast, SessionAlert? Alert, DateTime Time)
{
    public string App => Toast?.App ?? $"{Alert!.Agent} · {Alert.Project}";
    public string Title => Toast?.Title ?? Alert!.Title;
    public string Body => Toast?.Body ?? Alert!.Message;
    public string When => Time.Date == DateTime.Today ? $"{Time:HH:mm}" : Tr($"{Time:d/M HH:mm}", Time.ToString("MMM d, HH:mm", Culture));
}

/// <summary>Các thông báo đã hiện, mới nhất trước. Chỉ nằm trong bộ nhớ, không ghi ra đĩa.</summary>
internal sealed class History
{
    public const int Capacity = 100;
    private readonly List<HistoryItem> items = [];

    /// <summary>Chỉ là danh sách mới khi nội dung đổi, để giao diện không dựng lại vô ích.</summary>
    public IReadOnlyList<HistoryItem> Items { get; private set; } = [];
    public int Unread { get; private set; }

    public void Add(HistoryItem item)
    {
        items.Insert(0, item);
        if (items.Count > Capacity) items.RemoveAt(Capacity);
        Unread = Math.Min(Unread + 1, items.Count);
        Touch();
    }

    public void Remove(HistoryItem item)
    {
        var index = items.FindIndex(other => ReferenceEquals(other, item));
        if (index < 0) return;
        items.RemoveAt(index);
        if (index < Unread) Unread--;
        Touch();
    }

    public void MarkRead() => Unread = 0;
    public void Clear() { items.Clear(); Unread = 0; Touch(); }
    /// <summary>Cho giao diện vẽ lại các mục, khi màu hay biểu tượng đã đổi.</summary>
    public void Touch() => Items = [.. items];
}
