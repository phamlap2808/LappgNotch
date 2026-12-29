// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

public enum AppLanguage {
    /// Mặc định là tiếng Anh trên mọi máy; tiếng Việt khi người dùng chọn trong Cài đặt.
    /// Đặt `LAPPG_LANG=vi` hoặc `en` để ép khi chạy test.
    public static let isVietnamese: Bool = {
        let language = ProcessInfo.processInfo.environment["LAPPG_LANG"] ?? override
        return language == "vi"
    }()

    /// Lựa chọn riêng cho app, kể cả đặt trong Cài đặt hệ thống. nil là chưa chọn. Có hiệu lực khi mở lại app.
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
