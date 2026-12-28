// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

namespace LappgNotch;

/// <summary>Thông báo của app khác, đọc từ banner của Windows.</summary>
internal sealed record Toast(string App, string Title, string Body)
{
    /// <summary>Banner có nút hay ô trả lời riêng (cuộc gọi đến, báo thức) phải để nguyên: giấu đi là lỡ việc.</summary>
    public static bool CanReplace(string app, string title, bool hasOwnControls) =>
        !hasOwnControls && title.Length > 0 && app is not ("Claude" or "Hermes" or "LappgNotch");
}
