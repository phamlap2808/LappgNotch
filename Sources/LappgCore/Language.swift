// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

public enum AppLanguage {
    /// Tiếng Việt khi macOS (hoặc lựa chọn trong Cài đặt) là tiếng Việt, còn lại là tiếng Anh.
    /// Đặt `LAPPG_LANG=vi` hoặc `en` để ép khi chạy test.
    public static let isVietnamese: Bool = {
        let language = ProcessInfo.processInfo.environment["LAPPG_LANG"] ?? Bundle.main.preferredLocalizations.first
        return language?.hasPrefix("vi") == true
    }()

    /// Lựa chọn riêng cho app, nil là theo máy. macOS chỉ đọc lại khi mở app.
    public static var override: String? {
        get {
            let domain = Bundle.main.bundleIdentifier.flatMap(UserDefaults.standard.persistentDomain)
            return (domain?["AppleLanguages"] as? [String])?.first.map { String($0.prefix(2)) }
        }
        set {
            if let newValue { UserDefaults.standard.set([newValue], forKey: "AppleLanguages") }
            else { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
        }
    }
}

/// Hai ngôn ngữ viết cạnh nhau để không bao giờ thiếu bản dịch.
public func tr(_ vietnamese: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
    AppLanguage.isVietnamese ? vietnamese() : english()
}
