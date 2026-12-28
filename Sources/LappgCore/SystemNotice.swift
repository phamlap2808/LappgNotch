// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

/// Thông báo của một app khác, đọc từ banner của macOS.
public struct SystemNotice: Identifiable, Equatable, Sendable {
    public var id: String
    public var app: String
    public var title: String
    public var subtitle: String
    public var body: String
    /// Kiểu "Alert": macOS giữ trên màn hình tới khi người dùng xử lý.
    public var isPersistent: Bool

    public init(id: String, app: String, title: String, subtitle: String = "", body: String = "", isPersistent: Bool = false) {
        self.id = id
        self.app = app
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.isPersistent = isPersistent
    }

    /// macOS chỉ cho biết tên app trong mô tả dạng "App, tiêu đề, phụ đề, nội dung".
    public static func appName(description: String, title: String) -> String {
        if !title.isEmpty, let range = description.range(of: ", " + title), range.lowerBound > description.startIndex {
            return String(description[..<range.lowerBound])
        }
        return description.split(separator: ",", maxSplits: 1).first.map(String.init) ?? ""
    }

    /// Claude và Hermes đã có thông báo riêng ở notch, chi tiết hơn banner của chúng.
    public var hasOwnAlerts: Bool { ["Claude", "Hermes", "LappgNotch"].contains(app) }

    /// Cửa sổ banner và Trung tâm thông báo cùng một kiểu; khi mở Trung tâm thì nhiều phần tử hơn hẳn
    /// (đo trên macOS 27: 8 so với 60 trở lên).
    public static func isBannerWindow(itemCount: Int, elementCount: Int) -> Bool {
        itemCount > 0 && elementCount <= 8 + itemCount * 14 && elementCount < 45
    }
}

/// Hàng đợi hiện lần lượt. Dồn nhiều thì bỏ cái cũ: chúng vẫn nằm trong Trung tâm thông báo.
public struct NoticeQueue: Equatable, Sendable {
    public private(set) var items: [SystemNotice] = []
    private let capacity = 4

    public init() {}
    public var current: SystemNotice? { items.first }

    public mutating func add(_ notice: SystemNotice) {
        items.append(notice)
        // Giữ cái đang hiện, kẻo nó đổi nội dung ngay dưới con trỏ.
        if items.count > capacity { items.remove(at: 1) }
    }

    public mutating func remove(_ id: SystemNotice.ID) { items.removeAll { $0.id == id } }
    public mutating func removeAll() { items = [] }
}
