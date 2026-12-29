// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import CoreWLAN
import Foundation
import SystemConfiguration

/// VPN đã cài trong Cài đặt hệ thống, kể cả VPN của app khác như Tailscale.
public struct VPNService: Equatable, Identifiable, Sendable {
    public enum State: Equatable, Sendable { case off, changing, on }

    public var id: String
    public var name: String
    public var state: State

    /// Tailscale tự nối lại ngay khi bị ngắt qua macOS, nên phải tắt bằng chính công cụ của nó.
    private var isTailscale = false

    public init(id: String, name: String, state: State) { (self.id, self.name, self.state) = (id, name, state) }

    private static let tailscale = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"

    /// `up` không kèm tuỳ chọn nào thì giữ nguyên cài đặt của người dùng. Trả về nil khi lỗi hoặc quá giờ.
    private static func runTailscale(_ arguments: [String], seconds: Double) -> Data? {
        let process = Process(), output = Pipe(), finished = DispatchSemaphore(value: 0)
        process.executableURL = URL(filePath: tailscale)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["TAILSCALE_BE_CLI": "1"]) { $1 }
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in finished.signal() }
        guard (try? process.run()) != nil else { return nil }
        // Quá giờ thì dừng nó; đầu ra đóng lại và lần đọc bên dưới kết thúc.
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { if process.isRunning { process.terminate() } }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        finished.wait()
        return process.terminationStatus == 0 ? data : nil
    }

    static func tailscaleState(_ json: Data) -> State {
        let status = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any]
        return switch status?["BackendState"] as? String {
        case "Running": .on
        case "Starting": .changing
        default: .off
        }
    }

    public static func all() -> [VPNService] {
        guard let preferences = SCPreferencesCreate(nil, "LappgNotch" as CFString, nil),
              let set = SCNetworkSetCopyCurrent(preferences) else { return [] }
        return (SCNetworkSetCopyServices(set) as? [SCNetworkService] ?? []).compactMap { service in
            guard SCNetworkServiceGetEnabled(service), let interface = SCNetworkServiceGetInterface(service),
                  isVPN(interface), let id = SCNetworkServiceGetServiceID(service),
                  let connection = SCNetworkConnectionCreateWithServiceID(nil, id, nil, nil) else { return nil }
            let state: State = switch SCNetworkConnectionGetStatus(connection) {
            case .connected: .on
            case .connecting, .disconnecting: .changing
            default: .off
            }
            var vpn = VPNService(id: id as String, name: SCNetworkServiceGetName(service) as String? ?? "VPN", state: state)
            let provider = SCNetworkInterfaceGetInterface(interface).flatMap { SCNetworkInterfaceGetInterfaceType($0) } as String?
            if provider?.hasPrefix("io.tailscale.") == true, FileManager.default.isExecutableFile(atPath: tailscale) {
                vpn.isTailscale = true
                // macOS vẫn báo "đã nối" khi Tailscale tắt, nên hỏi thẳng nó.
                vpn.state = runTailscale(["status", "--json", "--peers=false"], seconds: 5).map(tailscaleState) ?? .off
            }
            return vpn
        }
    }

    /// PPP qua modem hay cổng nối tiếp là đường quay số, không phải VPN.
    private static func isVPN(_ interface: SCNetworkInterface) -> Bool {
        let type = SCNetworkInterfaceGetInterfaceType(interface)
        if type == kSCNetworkInterfaceTypePPP {
            return SCNetworkInterfaceGetInterface(interface).flatMap { SCNetworkInterfaceGetInterfaceType($0) } == kSCNetworkInterfaceTypeL2TP
        }
        return type == kSCNetworkInterfaceTypeIPSec || type as String? == "VPN"
    }

    /// Trả về lỗi của hệ thống; nil khi yêu cầu đã được nhận. Kết quả thật xem ở `state` sau đó.
    public func set(on: Bool) -> String? {
        if isTailscale {
            return Self.runTailscale([on ? "up" : "down"], seconds: 30) == nil ? tr("\(name) chưa trả lời, có thể đang cần bạn đăng nhập", "\(name) did not respond. It may need you to sign in") : nil
        }
        guard let connection = SCNetworkConnectionCreateWithServiceID(nil, id as CFString, nil, nil) else {
            return tr("Không thấy VPN \(name)", "VPN \(name) was not found")
        }
        // linger: VPN không phụ thuộc vào việc app này còn chạy hay không.
        let accepted = on ? SCNetworkConnectionStart(connection, nil, true) : SCNetworkConnectionStop(connection, true)
        return accepted ? nil : "\(name): \(String(cString: SCErrorString(SCError())))"
    }
}

public struct WiFiNetwork: Equatable, Identifiable, Sendable {
    public enum Security: Equatable, Sendable { case open, password, enterprise }

    public var name: String
    /// dBm, càng gần 0 càng mạnh.
    public var signal: Int
    public var security: Security
    public var isKnown: Bool
    public var id: String { name }

    public init(name: String, signal: Int, security: Security, isKnown: Bool) {
        (self.name, self.signal, self.security, self.isKnown) = (name, signal, security, isKnown)
    }

    /// 0...1 cho biểu tượng sóng.
    public var strength: Double { min(1, max(0, Double(signal + 90) / 40)) }

    /// Một mạng thường có nhiều trạm phát: giữ trạm mạnh nhất. Mạng quen lên trước, rồi tới sóng mạnh.
    static func merged(_ found: [WiFiNetwork]) -> [WiFiNetwork] {
        Dictionary(grouping: found, by: \.name).values
            .compactMap { $0.max { $0.signal < $1.signal } }
            .sorted { ($0.isKnown ? 0 : 1, -$0.signal, $0.name) < ($1.isKnown ? 0 : 1, -$1.signal, $1.name) }
    }
}

/// Các việc với Wi-Fi. Quét và nối mất vài giây nên phải gọi ngoài main thread.
public enum WiFiControl {
    public static var isOn: Bool? { CWWiFiClient.shared().interface()?.powerOn() }
    /// nil khi chưa có quyền Vị trí.
    public static var currentName: String? { CWWiFiClient.shared().interface()?.ssid() }

    public static func setPower(_ on: Bool) throws { try CWWiFiClient.shared().interface()?.setPower(on) }

    /// Không có quyền Vị trí thì macOS giấu tên, và danh sách sẽ rỗng.
    public static func scan() throws -> [WiFiNetwork] {
        guard let interface = CWWiFiClient.shared().interface() else { return [] }
        let known = Set((interface.configuration()?.networkProfiles.array as? [CWNetworkProfile] ?? []).compactMap(\.ssid))
        return WiFiNetwork.merged(try interface.scanForNetworks(withSSID: nil).compactMap { network in
            guard let name = network.ssid, !name.isEmpty else { return nil }
            return WiFiNetwork(name: name, signal: network.rssiValue, security: security(of: network), isKnown: known.contains(name))
        })
    }

    private static func security(of network: CWNetwork) -> WiFiNetwork.Security {
        if network.supportsSecurity(.none) || network.supportsSecurity(.OWE) { return .open }
        let enterprise: [CWSecurity] = [.enterprise, .wpaEnterprise, .wpaEnterpriseMixed, .wpa2Enterprise, .wpa3Enterprise, .wpa3Transition]
        let personal: [CWSecurity] = [.personal, .wpaPersonal, .wpaPersonalMixed, .wpa2Personal, .wpa3Personal, .WEP]
        if personal.contains(where: network.supportsSecurity) { return .password }
        return enterprise.contains(where: network.supportsSecurity) ? .enterprise : .password
    }

    public static func join(_ name: String, password: String?) throws {
        guard let interface = CWWiFiClient.shared().interface() else { return }
        let found = try interface.scanForNetworks(withName: name)
        guard let network = found.max(by: { $0.rssiValue < $1.rssiValue }) else {
            throw NetworkProfileError.failed(tr("Không còn thấy mạng \(name)", "\(name) is no longer in range"))
        }
        try interface.associate(to: network, password: password)
    }
}
