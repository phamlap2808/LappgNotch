// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import AppKit
import LappgCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @State private var launchesAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var newRemote = ""

    var body: some View {
        Form {
            Section("Claude Code") {
                LabeledContent(model.isHookInstalled ? "Đã kết nối" : "Chưa kết nối") {
                    Button(model.isHookInstalled ? "Ngắt kết nối" : "Kết nối") {
                        model.setHookInstalled(!model.isHookInstalled)
                    }
                }
                Text("App thêm hook vào ~/.claude/settings.json, giữ nguyên hook sẵn có và sao lưu tệp trước khi sửa. Dữ liệu chỉ đi qua socket nội bộ trên máy.")
                    .font(.caption).foregroundStyle(.secondary)
                if let error = model.hookError ?? model.serverError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Hermes Agent") {
                if model.hasHermes {
                    LabeledContent(model.isHermesConnected ? "Đã kết nối" : "Chưa kết nối") {
                        if model.isChangingHermes { ProgressView().controlSize(.small) }
                        Button(model.isHermesConnected ? "Ngắt kết nối" : "Kết nối") {
                            model.setHermesConnected(!model.isHermesConnected)
                        }
                        .disabled(model.isChangingHermes)
                    }
                    Text("App thêm plugin vào ~/.hermes/plugins/lappgnotch rồi nhờ lệnh hermes bật nó. Nếu phiên đang mở chưa báo, hãy khởi động lại Hermes.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Không tìm thấy Hermes Agent trên máy này.").foregroundStyle(.secondary)
                }
                if let error = model.hermesError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Máy khác qua SSH (VM, server)") {
                ForEach(model.remotes) { host in remoteRow(host) }
                HStack {
                    TextField("Thêm máy", text: $newRemote, prompt: Text("user@vm hoặc tên trong ~/.ssh/config"))
                        .onSubmit(addRemote)
                    if model.changingRemote != nil {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Kết nối", action: addRemote).disabled(newRemote.isEmpty)
                    }
                }
                .disabled(model.changingRemote != nil)
                if let message = model.remoteMessage { Text(message).font(.caption) }
                Text("Nhận thông báo từ Claude Code và Hermes chạy trên máy đó. App đăng nhập bằng khoá SSH sẵn có, thêm hook vào ~/.claude/settings.json (có sao lưu) và plugin Hermes ở đó. Không mở cổng mạng nào.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Thông báo từ trợ lý") {
                Toggle("Báo khi xong từng task", isOn: $model.alertsOnTaskCompleted)
                Picker("Báo khi xong lượt", selection: $model.minimumTurnSeconds) {
                    Text("Luôn báo").tag(0)
                    Text("Lượt từ 10 giây").tag(10)
                    Text("Lượt từ 30 giây").tag(30)
                    Text("Lượt từ 1 phút").tag(60)
                }
                Toggle("Phát âm báo (tự tắt khi Focus bật)", isOn: $model.playsSound)
                Button("Gửi thông báo thử") { model.sendTestAlert() }
            }

            Section("Thông báo của mọi app") {
                Toggle("Thay thông báo của macOS", isOn: $model.replacesSystemNotifications)
                if model.replacesSystemNotifications, !model.isInterceptingNotifications {
                    LabeledContent("Cần quyền Accessibility") {
                        Button("Mở Cài đặt hệ thống") { MediaKeyInterceptor.openPermissionSettings() }
                    }
                }
                Text("Thông báo của app khác hiện ở notch thay cho banner ở góc màn hình, và vẫn vào Trung tâm thông báo. Tab Thông báo ở notch giữ 100 thông báo gần nhất trong bộ nhớ, thoát app là mất; không ghi ra đĩa, không gửi đi đâu. App đã tắt thông báo hoặc bị Focus chặn thì vẫn im lặng.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("HUD ở notch") {
                Toggle("Âm lượng", isOn: $model.showsVolumeHUD)
                Toggle("Độ sáng", isOn: $model.showsBrightnessHUD)
                Toggle("Cắm, rút sạc và pin yếu", isOn: $model.showsPowerHUD)
                Toggle("Thay HUD của macOS", isOn: $model.replacesSystemHUD)
                if model.replacesSystemHUD, !model.isInterceptingKeys {
                    LabeledContent("Cần quyền Accessibility") {
                        Button("Mở Cài đặt hệ thống") { MediaKeyInterceptor.openPermissionSettings() }
                    }
                }
                Text(model.isInterceptingKeys
                    ? "App đang tự xử lý phím âm lượng và độ sáng."
                    : "Khi tắt, HUD của macOS vẫn hiện song song.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Mạng") {
                Toggle("Báo khi đổi mạng, mất mạng, bật tắt VPN", isOn: $model.showsNetworkHUD)
                Toggle("Kiểm tra có Internet thật không", isOn: $model.checksInternet)
                Text("Khi bật, app tải một trang nhỏ từ captive.apple.com mỗi 5 phút và mỗi lần đổi mạng, để biết Wi-Fi có ra được Internet hay đang đòi đăng nhập. Lúc mạng có vấn đề thì thử lại dày hơn, khoảng 20 giây một lần.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            NetworkProfilesSection(tools: model.networkTools)

            Section("Bảng ở notch") {
                Toggle("Khay tệp (kéo tệp vào notch)", isOn: $model.usesShelf)
                Toggle("Điều khiển nhạc (Music, Spotify)", isOn: $model.showsMusic)
            }

            Section("Focus") {
                switch model.focus {
                case .off: Text("Đọc được. Focus đang tắt.")
                case let .on(name, _): Text("Đọc được. Đang bật: \(name)")
                case .needsPermission:
                    LabeledContent("Cần quyền Full Disk Access") {
                        Button("Mở Cài đặt hệ thống") {
                            NSWorkspace.shared.open(
                                URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
                            )
                        }
                    }
                    Text("macOS chỉ cho đọc tên Focus khi có quyền này. Quyền khá rộng; các số liệu khác không cần đến nó. Cấp xong hãy mở lại app.")
                        .font(.caption).foregroundStyle(.secondary)
                case .unavailable: Text("Không đọc được trạng thái Focus trên phiên bản macOS này.")
                }
            }

            Section("Chung") {
                Toggle("Luôn hiện ở notch", isOn: $model.alwaysShowCompact)
                Toggle("Ẩn khi có app toàn màn hình", isOn: $model.hidesInFullScreen)
                Toggle("Mở cùng macOS", isOn: $launchesAtLogin)
                    .onChange(of: launchesAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
            }

            Section {
                Text("LappgNotch là phần mềm tự do theo GNU GPL v3 trở lên, không kèm bảo hành. Dùng DynamicNotchKit của Kai Azim (MIT).")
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
        case .connected: ("Đã kết nối", .green)
        case .failed: ("Mất kết nối", .red)
        case .connecting, nil: ("Đang kết nối", .orange)
        }
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent {
                if case .failed = state { Button("Thử lại") { model.reconnectRemote(host) } }
                Button("Ngắt kết nối") { model.removeRemote(host) }.disabled(model.changingRemote != nil)
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(host.destination)
                    Text(label).foregroundStyle(.secondary)
                }
            }
            if case let .failed(reason, retries) = state {
                Text(reason + (retries ? "\nApp đang tự thử lại." : "")).font(.caption).foregroundStyle(.red)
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
