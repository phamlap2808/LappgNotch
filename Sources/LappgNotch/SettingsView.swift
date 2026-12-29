// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import AppKit
import LappgCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @State private var language = openedLanguage
    private static let openedLanguage = AppLanguage.isVietnamese ? "vi" : "en"
    @State private var launchesAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var newRemote = ""

    var body: some View {
        Form {
            // Có bản mới thì đưa lên đầu cho dễ thấy.
            if model.updates.release != nil { UpdateSection(updates: model.updates) }

            Section("Claude Code") {
                LabeledContent(model.isHookInstalled ? tr("Đã kết nối", "Connected") : tr("Chưa kết nối", "Not connected")) {
                    Button(model.isHookInstalled ? tr("Ngắt kết nối", "Disconnect") : tr("Kết nối", "Connect")) {
                        model.setHookInstalled(!model.isHookInstalled)
                    }
                }
                Text(tr("App thêm hook vào ~/.claude/settings.json, giữ nguyên hook sẵn có và sao lưu tệp trước khi sửa. Dữ liệu chỉ đi qua socket nội bộ trên máy.", "The app adds hooks to ~/.claude/settings.json, keeps your existing hooks and backs up the file first. Data only travels through a local socket on this Mac."))
                    .font(.caption).foregroundStyle(.secondary)
                if let error = model.hookError ?? model.serverError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Hermes Agent") {
                if model.hasHermes {
                    LabeledContent(model.isHermesConnected ? tr("Đã kết nối", "Connected") : tr("Chưa kết nối", "Not connected")) {
                        if model.isChangingHermes { ProgressView().controlSize(.small) }
                        Button(model.isHermesConnected ? tr("Ngắt kết nối", "Disconnect") : tr("Kết nối", "Connect")) {
                            model.setHermesConnected(!model.isHermesConnected)
                        }
                        .disabled(model.isChangingHermes)
                    }
                    Text(tr("App thêm plugin vào ~/.hermes/plugins/lappgnotch rồi nhờ lệnh hermes bật nó. Nếu phiên đang mở chưa báo, hãy khởi động lại Hermes.", "The app adds a plugin to ~/.hermes/plugins/lappgnotch and has the hermes command enable it. If an open session stays silent, restart Hermes."))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(tr("Không tìm thấy Hermes Agent trên máy này.", "Hermes Agent was not found on this Mac.")).foregroundStyle(.secondary)
                }
                if let error = model.hermesError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }

            Section(tr("Máy khác qua SSH (VM, server)", "Other machines over SSH (VM, server)")) {
                ForEach(model.remotes) { host in remoteRow(host) }
                HStack {
                    TextField(tr("Thêm máy", "Add machine"), text: $newRemote, prompt: Text(tr("user@vm hoặc tên trong ~/.ssh/config", "user@vm or a ~/.ssh/config name")))
                        .onSubmit(addRemote)
                    if model.changingRemote != nil {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(tr("Kết nối", "Connect"), action: addRemote).disabled(newRemote.isEmpty)
                    }
                }
                .disabled(model.changingRemote != nil)
                if let message = model.remoteMessage { Text(message).font(.caption) }
                Text(tr("Nhận thông báo từ Claude Code và Hermes chạy trên máy đó. App đăng nhập bằng khoá SSH sẵn có, thêm hook vào ~/.claude/settings.json (có sao lưu) và plugin Hermes ở đó. Không mở cổng mạng nào.", "Get notifications from Claude Code and Hermes running on that machine. The app signs in with your existing SSH key and adds hooks to ~/.claude/settings.json (with a backup) and the Hermes plugin there. No network port is opened."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(tr("Thông báo từ trợ lý", "Assistant notifications")) {
                Toggle(tr("Báo khi xong từng task", "Notify when each task is done"), isOn: $model.alertsOnTaskCompleted)
                Picker(tr("Báo khi xong lượt", "Notify when a turn is done"), selection: $model.minimumTurnSeconds) {
                    Text(tr("Luôn báo", "Always")).tag(0)
                    Text(tr("Lượt từ 10 giây", "Turns over 10 seconds")).tag(10)
                    Text(tr("Lượt từ 30 giây", "Turns over 30 seconds")).tag(30)
                    Text(tr("Lượt từ 1 phút", "Turns over 1 minute")).tag(60)
                }
                Toggle(tr("Phát âm báo (tự tắt khi Focus bật)", "Play a sound (silent during Focus)"), isOn: $model.playsSound)
                Button(tr("Gửi thông báo thử", "Send a test notification")) { model.sendTestAlert() }
            }

            Section(tr("Thông báo của mọi app", "Notifications from every app")) {
                Toggle(tr("Thay thông báo của macOS", "Replace macOS notifications"), isOn: $model.replacesSystemNotifications)
                if model.replacesSystemNotifications, !model.isInterceptingNotifications {
                    LabeledContent(tr("Cần quyền Accessibility", "Needs Accessibility access")) {
                        Button(tr("Mở Cài đặt hệ thống", "Open System Settings")) { MediaKeyInterceptor.openPermissionSettings() }
                    }
                }
                Text(tr("Thông báo của app khác hiện ở notch thay cho banner ở góc màn hình, và vẫn vào Trung tâm thông báo. Tab Thông báo ở notch giữ 100 thông báo gần nhất trong bộ nhớ, thoát app là mất; không ghi ra đĩa, không gửi đi đâu. App đã tắt thông báo hoặc bị Focus chặn thì vẫn im lặng.", "Notifications from other apps appear in the notch instead of as banners in the corner, and still go to Notification Center. The Notifications tab keeps the latest 100 in memory until you quit; nothing is written to disk or sent anywhere. Apps with notifications off or blocked by Focus stay silent."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(tr("HUD ở notch", "HUD in the notch")) {
                Toggle(tr("Âm lượng", "Volume"), isOn: $model.showsVolumeHUD)
                Toggle(tr("Độ sáng", "Brightness"), isOn: $model.showsBrightnessHUD)
                Toggle(tr("Cắm, rút sạc và pin yếu", "Power adapter and low battery"), isOn: $model.showsPowerHUD)
                Toggle(tr("Thay HUD của macOS", "Replace the macOS HUD"), isOn: $model.replacesSystemHUD)
                if model.replacesSystemHUD, !model.isInterceptingKeys {
                    LabeledContent(tr("Cần quyền Accessibility", "Needs Accessibility access")) {
                        Button(tr("Mở Cài đặt hệ thống", "Open System Settings")) { MediaKeyInterceptor.openPermissionSettings() }
                    }
                }
                Text(model.isInterceptingKeys
                    ? tr("App đang tự xử lý phím âm lượng và độ sáng.", "The app is handling the volume and brightness keys.")
                    : tr("Khi tắt, HUD của macOS vẫn hiện song song.", "When off, the macOS HUD also appears."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(tr("Mạng", "Network")) {
                Toggle(tr("Báo khi đổi mạng, mất mạng, bật tắt VPN", "Notify about network and VPN changes"), isOn: $model.showsNetworkHUD)
                Toggle(tr("Kiểm tra có Internet thật không", "Check for a working Internet connection"), isOn: $model.checksInternet)
                Text(tr("Khi bật, app tải một trang nhỏ từ captive.apple.com mỗi 5 phút và mỗi lần đổi mạng, để biết Wi-Fi có ra được Internet hay đang đòi đăng nhập. Lúc mạng có vấn đề thì thử lại dày hơn, khoảng 20 giây một lần.", "When on, the app loads a small page from captive.apple.com every 5 minutes and after each network change, to tell whether Wi-Fi reaches the Internet or needs a sign-in. While there is a problem it retries about every 20 seconds."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            NetworkProfilesSection(tools: model.networkTools)

            Section(tr("Bảng ở notch", "Notch panel")) {
                Toggle(tr("Khay tệp (kéo tệp vào notch)", "File shelf (drag files to the notch)"), isOn: $model.usesShelf)
                Toggle(tr("Điều khiển nhạc (Music, Spotify)", "Music controls (Music, Spotify)"), isOn: $model.showsMusic)
            }

            Section("Focus") {
                switch model.focus {
                case .off: Text(tr("Đọc được. Focus đang tắt.", "Readable. Focus is off."))
                case let .on(name, _): Text(tr("Đọc được. Đang bật: \(name)", "Readable. Now on: \(name)"))
                case .needsPermission:
                    LabeledContent(tr("Cần quyền Full Disk Access", "Needs Full Disk Access")) {
                        Button(tr("Mở Cài đặt hệ thống", "Open System Settings")) {
                            NSWorkspace.shared.open(
                                URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
                            )
                        }
                    }
                    Text(tr("macOS chỉ cho đọc tên Focus khi có quyền này. Quyền khá rộng; các số liệu khác không cần đến nó. Cấp xong hãy mở lại app.", "macOS only reveals the Focus name with this permission. It is a broad one, and nothing else in the app needs it. Reopen the app after granting it."))
                        .font(.caption).foregroundStyle(.secondary)
                case .unavailable: Text(tr("Không đọc được trạng thái Focus trên phiên bản macOS này.", "Focus status cannot be read on this version of macOS."))
                }
            }

            Section(tr("Chung", "General")) {
                // Tên ngôn ngữ và nhãn không dịch, để ai lỡ chọn nhầm vẫn tìm lại được.
                Picker("Ngôn ngữ / Language", selection: $language) {
                    Text("English").tag("en")
                    Text("Tiếng Việt").tag("vi")
                }
                .onChange(of: language) { AppLanguage.override = language }
                if language != Self.openedLanguage {
                    Text(tr("Mở lại app để đổi ngôn ngữ.", "Reopen the app to change the language.")).font(.caption).foregroundStyle(.secondary)
                }
                Toggle(tr("Luôn hiện ở notch", "Always show in the notch"), isOn: $model.alwaysShowCompact)
                Toggle(tr("Ẩn khi có app toàn màn hình", "Hide when an app is full screen"), isOn: $model.hidesInFullScreen)
                Toggle(tr("Mở cùng macOS", "Open at login"), isOn: $launchesAtLogin)
                    .onChange(of: launchesAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
            }

            if model.updates.release == nil { UpdateSection(updates: model.updates) }

            Section {
                Text(tr("LappgNotch là phần mềm tự do theo GNU GPL v3 trở lên, không kèm bảo hành. Dùng DynamicNotchKit của Kai Azim (MIT).", "LappgNotch is free software under the GNU GPL v3 or later, with no warranty. It uses DynamicNotchKit by Kai Azim (MIT)."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 620)
    }

    private func addRemote() {
        if model.addRemote(newRemote) { newRemote = "" }
    }

    @ViewBuilder private func remoteRow(_ host: RemoteHost) -> some View {
        let state = model.remoteStates[host.id]
        let (label, color): (String, Color) = switch state {
        case .connected: (tr("Đã kết nối", "Connected"), .green)
        case .failed: (tr("Mất kết nối", "Disconnected"), .red)
        case .connecting, nil: (tr("Đang kết nối", "Connecting"), .orange)
        }
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent {
                if case .failed = state { Button(tr("Thử lại", "Retry")) { model.reconnectRemote(host) } }
                Button(tr("Ngắt kết nối", "Disconnect")) { model.removeRemote(host) }.disabled(model.changingRemote != nil)
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(host.destination)
                    Text(label).foregroundStyle(.secondary)
                }
            }
            if case let .failed(reason, retries) = state {
                Text(reason + (retries ? tr("\nApp đang tự thử lại.", "\nThe app is retrying.") : "")).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        guard enabled != (SMAppService.mainApp.status == .enabled) else { return }
        do {
            loginError = nil
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = error.localizedDescription
            launchesAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}
