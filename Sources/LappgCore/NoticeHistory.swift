// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

/// Các thông báo đã hiện, mới nhất trước. Chỉ nằm trong bộ nhớ: nội dung tin nhắn không nên ghi ra đĩa.
public struct NoticeHistory: Equatable, Sendable {
    public struct Entry: Identifiable, Equatable, Sendable {
        public enum Source: Equatable, Sendable {
            case agent(ClaudeAlert)
            case app(SystemNotice)
        }

        public let id = UUID()
        public let date: Date
        public let source: Source
    }

    public static let capacity = 100
    public private(set) var entries: [Entry] = []
    public private(set) var unreadCount = 0

    public init() {}

    public mutating func add(_ source: Entry.Source, at date: Date = .now) {
        entries.insert(Entry(date: date, source: source), at: 0)
        entries = Array(entries.prefix(Self.capacity))
        unreadCount = min(unreadCount + 1, entries.count)
    }

    public mutating func markAllRead() { unreadCount = 0 }

    public mutating func remove(_ id: Entry.ID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries.remove(at: index)
        if index < unreadCount { unreadCount -= 1 }
    }

    public mutating func removeAll() {
        entries = []
        unreadCount = 0
    }
}
