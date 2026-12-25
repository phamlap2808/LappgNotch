// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

public struct NowPlaying: Equatable, Sendable {
    public var title: String
    public var artist: String?
    public var isPlaying: Bool
    public var appBundleID: String

    /// Thông báo mà Music và Spotify tự phát khi bài hát hay trạng thái đổi. Đọc không cần quyền.
    public static let sources: [(notification: String, appBundleID: String)] = [
        ("com.apple.Music.playerInfo", "com.apple.Music"),
        ("com.spotify.client.PlaybackStateChanged", "com.spotify.client"),
    ]

    /// nil khi đã dừng hẳn hoặc không có tên bài.
    public init?(userInfo: [AnyHashable: Any]?, appBundleID: String) {
        guard let state = userInfo?["Player State"] as? String, state != "Stopped",
              let title = userInfo?["Name"] as? String, !title.isEmpty else { return nil }
        self.title = title
        artist = (userInfo?["Artist"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        isPlaying = state == "Playing"
        self.appBundleID = appBundleID
    }
}
