// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import LappgCore
import SwiftUI

/// Hàng điều khiển ở tab Mạng: Wi-Fi, VPN và hồ sơ.
struct NetworkControls: View {
    let model: AppModel
    private var tools: NetworkTools { model.networkTools }

    var body: some View {
        VStack(spacing: 9) {
            if let isOn = tools.isWiFiOn { WiFiRow(model: model, isOn: isOn) }
            ForEach(tools.vpns) { vpn in
                row("lock.fill", vpn.name) {
                    if vpn.state == .changing { ProgressView().controlSize(.mini) }
                    PillSwitch(isOn: vpn.state != .off, label: vpn.name) { tools.toggle(vpn) }
                        .disabled(vpn.state == .changing)
                }
            }
            if !tools.profiles.isEmpty {
                row("slider.horizontal.3", tr("Hồ sơ", "Profile")) {
                    ForEach(tools.profiles.prefix(4)) { profile in chip(profile) }
                }
            }
            if let message = tools.message {
                Text(message).font(.system(size: 11)).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 6)
    }

    private func chip(_ profile: NetworkProfile) -> some View {
        let isActive = tools.activeProfile == profile.id
        return Button { tools.apply(profile) } label: {
            HStack(spacing: 4) {
                if tools.applying == profile.id { ProgressView().controlSize(.mini) }
                Text(profile.name).lineLimit(1)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(isActive ? .black : .primary)
            .padding(.horizontal, 10).frame(height: 22)
            .background(isActive ? AnyShapeStyle(Color.download) : AnyShapeStyle(.primary.opacity(0.16)), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        // Không dùng disabled cho hồ sơ đang bật: nó làm chữ mờ đi khó đọc.
        .allowsHitTesting(!isActive)
        .disabled(tools.applying != nil)
        .help(tr("Đổi \(profile.service) sang hồ sơ này. Mất mạng thì app tự trả lại như cũ.", "Switch \(profile.service) to this profile. If the connection breaks, the app restores the old settings."))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

@MainActor private func row<Content: View>(_ symbol: String, _ title: String, @ViewBuilder _ content: () -> Content) -> some View {
    HStack(spacing: 8) {
        Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary).frame(width: 18)
        Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
        Spacer(minLength: 8)
        content()
    }
    .frame(minHeight: 22)
}

private struct WiFiRow: View {
    let model: AppModel
    let isOn: Bool
    /// Tắt Wi-Fi khi đang dùng nó là mất mạng, nên phải bấm hai lần.
    @State private var confirmsOff = false
    private var tools: NetworkTools { model.networkTools }

    var body: some View {
        row("wifi", tools.currentWiFi ?? "Wi-Fi") {
            if confirmsOff {
                button(tr("Tắt, sẽ mất mạng", "Turn off and disconnect")) { confirmsOff = false; tools.setWiFi(on: false) }.foregroundStyle(.red)
            } else if isOn {
                button(tools.showsWiFiList ? tr("Đóng", "Close") : tr("Chọn mạng", "Choose network")) {
                    tools.showsWiFiList.toggle()
                    if tools.showsWiFiList { tools.scan() }
                }
            }
            PillSwitch(isOn: isOn, label: "Wi-Fi") {
                if isOn, model.network.link?.kind == .wifi, !confirmsOff { confirmsOff = true } else {
                    confirmsOff = false
                    tools.setWiFi(on: !isOn)
                }
            }
        }
        .task(id: confirmsOff) {
            guard confirmsOff, (try? await Task.sleep(for: .seconds(4))) != nil else { return }
            confirmsOff = false
        }
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 10).frame(height: 22).background(.primary.opacity(0.16), in: .capsule)
    }
}

/// Công tắc tự vẽ: công tắc của hệ thống xám đi trong cửa sổ không nhận focus như notch.
private struct PillSwitch: View {
    let isOn: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Capsule().fill(isOn ? AnyShapeStyle(Color.green) : AnyShapeStyle(.primary.opacity(0.22)))
                .frame(width: 34, height: 20)
                .overlay(alignment: isOn ? .trailing : .leading) { Circle().fill(.white).padding(2) }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .animation(.smooth(duration: 0.2), value: isOn)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? tr("Bật", "On") : tr("Tắt", "Off"))
        .accessibilityAddTraits(.isToggle)
    }
}

struct WiFiList: View {
    let tools: NetworkTools

    var body: some View {
        Group {
            if tools.needsLocation {
                notice(tr("macOS chỉ cho xem tên Wi-Fi khi app có quyền Vị trí. App không đọc vị trí của bạn.", "macOS only shows Wi-Fi names to apps with Location access. The app does not read your location."), tr("Mở Cài đặt hệ thống", "Open System Settings"), tools.openLocationSettings)
            } else if tools.wifiNetworks.isEmpty {
                HStack(spacing: 8) {
                    if tools.isScanning { ProgressView().controlSize(.small) }
                    Text(tools.isScanning ? tr("Đang tìm Wi-Fi…", "Looking for Wi-Fi…") : tr("Không thấy Wi-Fi nào", "No Wi-Fi networks found")).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) { ForEach(tools.wifiNetworks) { WiFiNetworkRow(network: $0, tools: tools) } }
                }
                .scrollIndicators(.never)
            }
        }
        .frame(height: 170)
    }

    private func notice(_ text: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(title, action: action).buttonStyle(.plain).font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12).frame(height: 26).background(.primary.opacity(0.16), in: .capsule)
        }
        .frame(maxWidth: 340, maxHeight: .infinity)
    }
}

private struct WiFiNetworkRow: View {
    let network: WiFiNetwork
    let tools: NetworkTools
    @State private var isHovering = false

    var body: some View {
        let isCurrent = network.name == tools.currentWiFi
        Button { if !isCurrent { tools.join(network) } } label: {
            HStack(spacing: 10) {
                Image(systemName: "wifi", variableValue: network.strength).font(.system(size: 12, weight: .bold)).frame(width: 18)
                Text(network.name).font(.system(size: 12, weight: isCurrent ? .semibold : .medium)).lineLimit(1)
                Spacer(minLength: 8)
                if tools.joining == network.name { ProgressView().controlSize(.mini) }
                if isCurrent { Image(systemName: "checkmark").foregroundStyle(.green) }
                else if network.isKnown { Text(tr("Đã lưu", "Saved")).foregroundStyle(.secondary) }
                if network.security != .open { Image(systemName: "lock.fill").foregroundStyle(.secondary) }
            }
            .font(.system(size: 10, weight: .bold))
            .padding(.horizontal, 8).frame(height: 28)
            .background(.primary.opacity(isHovering ? 0.12 : 0), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .disabled(tools.joining != nil)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Cài đặt

struct NetworkProfilesSection: View {
    @Bindable var tools: NetworkTools
    @State private var editing: NetworkProfile?

    var body: some View {
        Section(tr("Hồ sơ mạng", "Network profiles")) {
            ForEach(tools.profiles) { profile in
                LabeledContent {
                    Button(tr("Sửa", "Edit")) { editing = profile }
                    Button(tr("Xoá", "Delete")) { tools.profiles.removeAll { $0.id == profile.id } }
                } label: {
                    Text(profile.name)
                    Text(summary(profile)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Button(tr("Thêm hồ sơ…", "Add profile…")) {
                editing = NetworkProfile(name: "", service: SystemNetworkConfigurator.services().first ?? "Wi-Fi", settings: .init())
            }
            Text(tr("Đổi nhanh IP và DNS ở tab Mạng. App lưu cấu hình cũ trước khi đổi, thử lại Internet bằng captive.apple.com, và tự trả lại như cũ nếu mất mạng.", "Switch IP and DNS quickly from the Network tab. The app saves the old settings first, checks the Internet through captive.apple.com, and restores them if the connection breaks."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(item: $editing) { profile in
            ProfileEditor(profile: profile) { saved in
                if let index = tools.profiles.firstIndex(where: { $0.id == saved.id }) { tools.profiles[index] = saved } else { tools.profiles.append(saved) }
                tools.refresh()
            }
        }
        Section(tr("Chạy lệnh khi mạng đổi", "Run scripts when the network changes")) {
            Toggle(tr("Chạy các tệp trong thư mục network.d", "Run the files in the network.d folder"), isOn: $tools.runsScripts)
            Button(tr("Mở thư mục", "Open folder")) { tools.openScriptFolder() }
            if let error = tools.scriptError { Text(error).font(.caption).foregroundStyle(.red) }
            Text(tr("Mỗi tệp nhận tên cổng và việc vừa xảy ra: up, down, vpn-up, vpn-down, connectivity-change. Chỉ chạy tệp của bạn, có quyền thực thi và người khác không sửa được; mỗi tệp tối đa 30 giây.", "Each file gets the interface name and what happened: up, down, vpn-up, vpn-down, connectivity-change. Only executable files that you own and nobody else can edit are run, for at most 30 seconds each."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func summary(_ profile: NetworkProfile) -> String {
        let address = profile.settings.manual?.address ?? tr("IP tự động", "Automatic IP")
        let dns = profile.settings.dns.isEmpty ? tr("DNS tự động", "Automatic DNS") : "DNS " + profile.settings.dns.joined(separator: ", ")
        return "\(profile.service) · \(address) · \(dns)"
    }
}

private struct ProfileEditor: View {
    @State var profile: NetworkProfile
    let save: (NetworkProfile) -> Void
    @State private var isManual = false
    @State private var manual = NetworkSettings.Manual(address: "", mask: "255.255.255.0", router: "")
    @State private var dns = ""
    @Environment(\.dismiss) private var dismiss

    private var result: NetworkProfile {
        var result = profile
        result.name = profile.name.trimmingCharacters(in: .whitespaces)
        result.settings = .init(
            manual: isManual ? manual : nil, dns: dns.split { $0 == "," || $0.isWhitespace }.map(String.init)
        )
        return result
    }

    var body: some View {
        let problem = result.name.isEmpty ? tr("Đặt tên cho hồ sơ", "Name this profile") : result.settings.problem
        VStack(spacing: 0) {
            Form {
                TextField(tr("Tên", "Name"), text: $profile.name, prompt: Text(tr("Công ty", "Office")))
                Picker(tr("Áp dụng cho", "Applies to"), selection: $profile.service) {
                    ForEach(Array(Set(SystemNetworkConfigurator.services() + [profile.service])).sorted(), id: \.self) { Text($0) }
                }
                Picker(tr("Địa chỉ IP", "IP address"), selection: $isManual) {
                    Text(tr("Tự động (DHCP)", "Automatic (DHCP)")).tag(false)
                    Text(tr("Tự nhập", "Manual")).tag(true)
                }
                if isManual {
                    TextField("IP", text: $manual.address, prompt: Text("10.0.0.5"))
                    TextField("Subnet mask", text: $manual.mask)
                    TextField("Router", text: $manual.router, prompt: Text("10.0.0.1"))
                }
                TextField("DNS", text: $dns, prompt: Text(tr("Để trống là tự động", "Leave empty for automatic")))
            }
            .formStyle(.grouped)
            HStack {
                Text(problem ?? "").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(tr("Huỷ", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Lưu", "Save")) { save(result); dismiss() }.keyboardShortcut(.defaultAction).disabled(problem != nil)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 400, height: 380)
        .onAppear {
            isManual = profile.settings.manual != nil
            manual = profile.settings.manual ?? manual
            dns = profile.settings.dns.joined(separator: ", ")
        }
    }
}
