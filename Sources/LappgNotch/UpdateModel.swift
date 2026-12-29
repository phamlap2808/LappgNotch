// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import AppKit
import LappgCore
import SwiftUI

/// Hỏi GitHub về bản mới, và cập nhật khi người dùng bấm. Không bao giờ tự cài.
@MainActor @Observable
final class UpdateModel {
    enum State: Equatable {
        case idle, checking, upToDate
        case available(AppRelease), installing(AppRelease)
        case failed(String, AppRelease?)
    }

    private(set) var state = State.idle
    var checksDaily = UserDefaults.standard.object(forKey: "checksForUpdates") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(checksDaily, forKey: "checksForUpdates")
            schedule()
        }
    }

    let current = Updater.version(of: Bundle.main.bundleURL)
    /// Gọi một lần cho mỗi bản mới tìm thấy khi tự kiểm tra.
    @ObservationIgnored var onFound: ((AppRelease) -> Void)?
    @ObservationIgnored private var timer: Task<Void, Never>?

    /// Bản mới đang chờ, kể cả khi lần cài vừa rồi bị lỗi.
    var release: AppRelease? {
        switch state {
        case let .available(release), let .installing(release): release
        case let .failed(_, release): release
        default: nil
        }
    }

    var isBusy: Bool {
        switch state {
        case .checking, .installing: true
        default: false
        }
    }

    func schedule() {
        timer?.cancel()
        guard checksDaily, current != nil else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10)) // nhường lúc mới mở máy
            while !Task.isCancelled {
                let last = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
                if abs(last.timeIntervalSinceNow) > 24 * 3600 { await self?.check(isAutomatic: true) }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    func check(isAutomatic: Bool = false) async {
        guard !isBusy, let current else { return }
        let before = state
        state = .checking
        do {
            let release = try await Updater.latest()
            UserDefaults.standard.set(Date.now, forKey: "lastUpdateCheck")
            guard release.version > current else { state = .upToDate; return }
            state = .available(release)
            if isAutomatic, UserDefaults.standard.string(forKey: "announcedUpdate") != release.version.description {
                UserDefaults.standard.set(release.version.description, forKey: "announcedUpdate")
                onFound?(release)
            }
        } catch {
            // Tự kiểm tra mà mất mạng thì im lặng, giờ sau thử lại.
            state = isAutomatic ? before : .failed(error.localizedDescription, nil)
        }
    }

    func install() async {
        guard !isBusy, let release else { return }
        guard release.asset != nil else { openPage(); return }
        state = .installing(release)
        let app = Bundle.main.bundleURL
        do {
            try await Task.detached { try await Updater.install(release, over: app) }.value
            try Updater.reopenAfterExit(app)
            NSApp.terminate(nil)
        } catch {
            state = .failed(error.localizedDescription, release)
        }
    }

    func openPage() { NSWorkspace.shared.open(release?.page ?? URL(string: AppRelease.repository + "/releases")!) }
}

struct UpdateSection: View {
    @Bindable var updates: UpdateModel

    var body: some View {
        Section(tr("Cập nhật", "Updates")) {
            LabeledContent(title) {
                if updates.isBusy { ProgressView().controlSize(.small) }
                if let release = updates.release {
                    Button(tr("Có gì mới", "What's new"), action: updates.openPage)
                    Button(release.asset == nil ? tr("Tải về", "Download") : tr("Cập nhật và mở lại", "Update and reopen")) {
                        Task { await updates.install() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(updates.isBusy)
                } else {
                    Button(tr("Kiểm tra", "Check now")) { Task { await updates.check() } }.disabled(updates.isBusy)
                }
            }
            if case let .failed(message, _) = updates.state { Text(message).font(.caption).foregroundStyle(.red) }
            Toggle(tr("Tự kiểm tra mỗi ngày", "Check every day"), isOn: $updates.checksDaily)
            Text(tr("App hỏi GitHub xem có bản mới không, và chỉ cài khi bạn bấm. Sau khi cập nhật, macOS có thể hỏi lại quyền Accessibility, Vị trí và Full Disk Access.", "The app asks GitHub whether there is a new version and only installs it when you click. After an update, macOS may ask again for Accessibility, Location and Full Disk Access."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var title: String {
        let current = updates.current?.description ?? "?"
        return switch updates.state {
        case .checking: tr("Đang kiểm tra…", "Checking…")
        case .upToDate: tr("Bản \(current) là mới nhất", "Version \(current) is the latest")
        case let .installing(release): tr("Đang tải bản \(release.version)…", "Downloading \(release.version)…")
        case let .available(release): tr("Có bản \(release.version)", "Version \(release.version) is available")
        case .idle, .failed: tr("Đang dùng bản \(current)", "Version \(current)")
        }
    }
}
