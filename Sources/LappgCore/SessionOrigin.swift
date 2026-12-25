// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

/// Nơi một phiên Claude Code đang chạy, để bấm vào thông báo là quay lại đúng chỗ.
public enum SessionOrigin: Equatable, Sendable {
    /// Phiên trong app Claude; mở được đúng cuộc trò chuyện.
    case claudeDesktop(sessionID: String)
    /// Terminal hoặc trình soạn thảo; chỉ đưa được app ra trước.
    case app(bundleID: String)

    /// Dòng mà lệnh hook gửi trước JSON: `lappg1<TAB>id phiên app Claude<TAB>bundle id`.
    static let headerPrefix = "lappg1\t"

    /// Giá trị lấy từ biến môi trường nên phải kiểm tra trước khi ghép vào URL.
    init?(header: String) {
        let fields = header.split(separator: "\t", omittingEmptySubsequences: false)
        guard fields.count == 3, fields[0] == "lappg1" else { return nil }
        if fields[1].wholeMatch(of: /local_[A-Za-z0-9-]{1,64}/) != nil {
            self = .claudeDesktop(sessionID: String(fields[1]))
        } else if fields[2].wholeMatch(of: /[A-Za-z0-9.-]{1,255}/) != nil {
            self = .app(bundleID: String(fields[2]))
        } else {
            return nil
        }
    }

    /// Link mở cuộc trò chuyện trong app Claude.
    public var conversationURL: URL? {
        guard case let .claudeDesktop(id) = self else { return nil }
        return URL(string: "claude://code/continue?session=\(id)")
    }
}
