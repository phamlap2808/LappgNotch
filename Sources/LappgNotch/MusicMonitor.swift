// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import AppKit
import LappgCore
import Observation

/// Bài đang phát từ Music hoặc Spotify. Chỉ biết từ lần đổi bài hay phát/dừng đầu tiên sau khi app chạy.
@MainActor @Observable
final class MusicMonitor {
    /// Mã lệnh của MediaRemote.
    enum Command: Int { case togglePlay = 2, next = 4, previous = 5 }

    private(set) var nowPlaying: NowPlaying?

    @ObservationIgnored private lazy var send: (@convention(c) (Int, AnyObject?) -> Void)? = {
        let path = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"
        guard let library = dlopen(path, RTLD_LAZY),
              let symbol = dlsym(library, "MRMediaRemoteSendCommand") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (Int, AnyObject?) -> Void).self)
    }()

    func start() {
        for source in NowPlaying.sources {
            DistributedNotificationCenter.default().addObserver(
                forName: .init(source.notification), object: nil, queue: .main
            ) { [weak self] notification in
                let track = NowPlaying(userInfo: notification.userInfo, appBundleID: source.appBundleID)
                MainActor.assumeIsolated { self?.update(track, from: source.appBundleID) }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let id = app?.bundleIdentifier else { return }
            MainActor.assumeIsolated { self?.update(nil, from: id) }
        }
    }

    private func update(_ track: NowPlaying?, from appBundleID: String) {
        // Một app dừng không được xoá bài của app kia đang phát.
        if track?.isPlaying != true, let nowPlaying, nowPlaying.appBundleID != appBundleID { return }
        if track != nowPlaying { nowPlaying = track }
    }

    func perform(_ command: Command) { send?(command.rawValue, nil) }
}
