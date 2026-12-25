// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

/// Khay giữ tạm lối tắt tới tệp. Không sao chép và không bao giờ xoá tệp gốc.
public struct Shelf: Sendable {
    public struct Item: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let url: URL
        /// Bookmark vẫn tìm ra tệp sau khi nó bị đổi tên hay di chuyển.
        fileprivate let bookmark: Data
    }

    public private(set) var items: [Item] = []

    public init() {}

    /// Khôi phục từ lần chạy trước; tệp đã mất thì bỏ qua.
    public init(bookmarks: [Data]) {
        items = bookmarks.compactMap { data in
            var isStale = false
            guard let url = try? URL(
                resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isStale
            ), FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
            let fresh = isStale ? (try? url.bookmarkData()) ?? data : data
            return Item(id: UUID(), url: url.standardizedFileURL, bookmark: fresh)
        }
    }

    public var bookmarks: [Data] { items.map(\.bookmark) }

    public mutating func add(_ urls: [URL]) {
        for url in urls.map(\.standardizedFileURL) where url.isFileURL && !items.contains(where: { $0.url == url }) {
            guard let bookmark = try? url.bookmarkData() else { continue }
            items.append(Item(id: UUID(), url: url, bookmark: bookmark))
        }
    }

    public mutating func remove(_ id: Item.ID) { items.removeAll { $0.id == id } }
    public mutating func removeAll() { items = [] }
}
