// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import AppKit
import CoreLocation
import LappgCore
import Observation

/// Các việc đổi mạng thật sự: chỉ chạy khi người dùng bấm.
@MainActor @Observable
final class NetworkTools {
    private(set) var vpns: [VPNService] = []
    private(set) var isWiFiOn: Bool?
    private(set) var wifiNetworks: [WiFiNetwork] = []
    private(set) var currentWiFi: String?
    private(set) var isScanning = false
    /// Mạng đang được nối.
    private(set) var joining: String?
    private(set) var needsLocation = false
    /// Hồ sơ đang được áp dụng.
    private(set) var applying: NetworkProfile.ID?
    private(set) var activeProfile: NetworkProfile.ID?
    private(set) var message: String?
    var showsWiFiList = false

    var profiles: [NetworkProfile] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(profiles), forKey: "networkProfiles") }
    }
    /// Mặc định tắt: chạy tệp trên máy là việc người dùng phải tự chọn.
    var runsScripts = UserDefaults.standard.bool(forKey: "runsNetworkScripts") {
        didSet {
            UserDefaults.standard.set(runsScripts, forKey: "runsNetworkScripts")
            if runsScripts { try? scripts.createFolder() }
        }
    }
    private(set) var scriptError: String?

    private static let support = URL.applicationSupportDirectory.appending(path: "LappgNotch")
    private let scripts = NetworkScripts(folder: NetworkTools.support.appending(path: "network.d"))
    private let switcher = NetworkProfileSwitcher(
        checkpointURL: NetworkTools.support.appending(path: "network-checkpoint.json"), check: { await NetworkMonitor.check() }
    )
    private let location = LocationPermission()
    /// Script chạy lần lượt, không chồng lên nhau khi mạng đổi liên tiếp.
    private let scriptQueue = DispatchQueue(label: "com.lappg.notch.network-scripts")

    init() {
        profiles = UserDefaults.standard.data(forKey: "networkProfiles")
            .flatMap { try? JSONDecoder().decode([NetworkProfile].self, from: $0) } ?? []
    }

    func start() {
        // App bị tắt giữa lúc đổi hồ sơ: trả lại cấu hình cũ.
        Task { [switcher] in
            let result = await Task.detached { Result { try switcher.restoreInterrupted() } }.value
            switch result {
            case .success(true): message = tr("Lần đổi hồ sơ trước chưa xong nên app đã trả lại cấu hình cũ", "The last profile change did not finish, so the app restored the old settings")
            case .success(false): break
            case let .failure(error): message = tr("Chưa trả lại được cấu hình mạng cũ: \(error.localizedDescription)", "The old network settings could not be restored: \(error.localizedDescription)")
            }
        }
        refresh()
    }

    /// Đọc lại từ hệ thống: VPN và Wi-Fi có thể bị đổi ở nơi khác.
    func refresh() {
        Task { [profiles] in
            let (vpns, isOn, name, active) = await Task.detached {
                let active = profiles.first { (try? SystemNetworkConfigurator().settings(of: $0.service)) == $0.settings }?.id
                return (VPNService.all(), WiFiControl.isOn, WiFiControl.currentName, active)
            }.value
            if vpns != self.vpns { self.vpns = vpns }
            if isOn != isWiFiOn { isWiFiOn = isOn }
            if name != currentWiFi { currentWiFi = name }
            if active != activeProfile { activeProfile = active }
        }
    }

    // MARK: VPN

    func toggle(_ vpn: VPNService) {
        message = nil
        Task {
            if let error = await Task.detached(operation: { vpn.set(on: vpn.state == .off) }).value { message = error }
            for _ in 0 ..< 10 { // VPN mất vài giây để nối; theo sát để công tắc đổi đúng lúc
                refresh()
                try? await Task.sleep(for: .milliseconds(700))
            }
            if message == nil, vpn.state != .off, vpns.first(where: { $0.id == vpn.id })?.state == .on {
                message = tr("\(vpn.name) tự nối lại. Hãy tắt chế độ nối theo nhu cầu của nó trong Cài đặt hệ thống.", "\(vpn.name) reconnected by itself. Turn off its connect-on-demand option in System Settings.")
            }
        }
    }

    // MARK: Wi-Fi

    func setWiFi(on: Bool) {
        message = nil
        Task {
            let result = await Task.detached { Result { try WiFiControl.setPower(on) } }.value
            if case let .failure(error) = result { message = tr("Không đổi được Wi-Fi: \(error.localizedDescription)", "Wi-Fi could not be changed: \(error.localizedDescription)") }
            if !on { wifiNetworks = [] }
            refresh()
        }
    }

    func scan() {
        guard !isScanning else { return }
        message = nil
        isScanning = true
        Task {
            defer { isScanning = false }
            needsLocation = !(await location.request())
            guard !needsLocation else { return }
            switch await Task.detached(operation: { Result { try WiFiControl.scan() } }).value {
            case let .success(found): wifiNetworks = found
            case let .failure(error): message = tr("Không quét được Wi-Fi: \(error.localizedDescription)", "Wi-Fi scan failed: \(error.localizedDescription)")
            }
            refresh()
        }
    }

    func join(_ network: WiFiNetwork) {
        guard joining == nil else { return }
        if network.security == .enterprise { openWiFiSettings(); return } // cần chứng chỉ, tài khoản riêng
        message = nil
        var password: String?
        if network.security == .password, !network.isKnown {
            guard let typed = askPassword(for: network.name) else { return }
            password = typed
        }
        joining = network.name
        Task {
            defer { joining = nil }
            var result = await Task.detached { [password] in Result { try WiFiControl.join(network.name, password: password) } }.value
            // Mạng quen nhưng macOS không cho app dùng mật khẩu đã lưu: hỏi lại.
            if case .failure = result, password == nil, network.security == .password {
                guard let typed = askPassword(for: network.name) else { return }
                result = await Task.detached { Result { try WiFiControl.join(network.name, password: typed) } }.value
            }
            if case let .failure(error) = result { message = tr("Không nối được \(network.name): \(error.localizedDescription)", "Could not join \(network.name): \(error.localizedDescription)") }
            refresh()
        }
    }

    /// Mật khẩu chỉ đi thẳng tới macOS, app không giữ lại.
    private func askPassword(for name: String) -> String? {
        let alert = NSAlert()
        alert.messageText = tr("Mật khẩu Wi-Fi “\(name)”", "Password for “\(name)”")
        alert.informativeText = tr("LappgNotch đưa mật khẩu cho macOS để nối mạng và không lưu lại.", "LappgNotch passes the password to macOS to join the network and does not store it.")
        alert.addButton(withTitle: tr("Nối", "Join"))
        alert.addButton(withTitle: tr("Huỷ", "Cancel"))
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn && !field.stringValue.isEmpty ? field.stringValue : nil
    }

    func openWiFiSettings() { open("x-apple.systempreferences:com.apple.wifi-settings-extension") }
    func openLocationSettings() { open("x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") }
    private func open(_ link: String) { NSWorkspace.shared.open(URL(string: link)!) }

    // MARK: Hồ sơ

    func apply(_ profile: NetworkProfile) {
        guard applying == nil else { return }
        applying = profile.id
        message = nil
        Task { [switcher] in
            let result = await Task.detached { () -> String? in
                do { try await switcher.apply(profile); return nil } catch { return error.localizedDescription }
            }.value
            message = result
            applying = nil
            refresh()
        }
    }

    // MARK: Script

    func openScriptFolder() {
        try? scripts.createFolder()
        NSWorkspace.shared.open(scripts.folder)
    }

    func runScripts(for event: NetworkEvent, status: NetworkStatus) {
        guard runsScripts else { return }
        scriptQueue.async { [scripts] in
            let failures = scripts.run(event, status: status)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.scriptError = failures.isEmpty ? nil : failures.joined(separator: "\n") } }
        }
    }
}

/// macOS chỉ cho biết tên Wi-Fi khi app có quyền Vị trí. App không đọc vị trí.
@MainActor
private final class LocationPermission: NSObject, @preconcurrency CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<Bool, Never>] = []

    override init() {
        super.init()
        manager.delegate = self
    }

    private var isGranted: Bool { manager.authorizationStatus == .authorizedAlways }

    func request() async -> Bool {
        guard manager.authorizationStatus == .notDetermined else { return isGranted }
        return await withCheckedContinuation { continuation in
            waiting.append(continuation)
            manager.requestWhenInUseAuthorization()
        }
    }

    func locationManagerDidChangeAuthorization(_: CLLocationManager) {
        guard manager.authorizationStatus != .notDetermined else { return }
        waiting.forEach { $0.resume(returning: isGranted) }
        waiting = []
    }
}
