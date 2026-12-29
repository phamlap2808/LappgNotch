// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation
import SystemConfiguration

/// Phần cấu hình của một dịch vụ mạng mà hồ sơ được phép đổi.
public struct NetworkSettings: Codable, Equatable, Sendable {
    public struct Manual: Codable, Equatable, Sendable {
        public var address: String
        public var mask: String
        public var router: String

        public init(address: String, mask: String, router: String) {
            (self.address, self.mask, self.router) = (address, mask, router)
        }
    }

    /// nil: lấy địa chỉ tự động (DHCP).
    public var manual: Manual?
    /// Rỗng: dùng DNS do mạng cấp.
    public var dns: [String]

    public init(manual: Manual? = nil, dns: [String] = []) {
        self.manual = manual
        self.dns = dns
    }

    /// Lỗi đầu tiên tìm thấy; nil khi mọi địa chỉ đều hợp lệ.
    public var problem: String? {
        if let manual {
            if !Self.isIPv4(manual.address) { return tr("Địa chỉ IP không hợp lệ", "Invalid IP address") }
            if !Self.isMask(manual.mask) { return tr("Subnet mask không hợp lệ", "Invalid subnet mask") }
            if !Self.isIPv4(manual.router) { return tr("Router không hợp lệ", "Invalid router") }
            if dns.isEmpty { return tr("Tự nhập IP thì phải nhập cả DNS", "A manual IP also needs a DNS server") }
        }
        return dns.first { !Self.isIPv4($0) && !Self.isIPv6($0) }.map { tr("DNS không hợp lệ: \($0)", "Invalid DNS server: \($0)") }
    }

    static func isIPv4(_ text: String) -> Bool { var address = in_addr(); return inet_pton(AF_INET, text, &address) == 1 }
    static func isIPv6(_ text: String) -> Bool { var address = in6_addr(); return inet_pton(AF_INET6, text, &address) == 1 }

    static func isMask(_ text: String) -> Bool {
        var address = in_addr()
        guard inet_pton(AF_INET, text, &address) == 1 else { return false }
        let bits = UInt32(bigEndian: address.s_addr)
        return bits != 0 && (~bits & (~bits &+ 1)) == 0 // các bit 1 liền nhau từ bên trái
    }

    /// Chỉ những lệnh `networksetup` cần để đi từ `current` tới cấu hình này.
    func commands(from current: NetworkSettings, service: String) -> [[String]] {
        var commands: [[String]] = []
        if manual != current.manual {
            commands.append(manual.map { ["-setmanual", service, $0.address, $0.mask, $0.router] } ?? ["-setdhcp", service])
        }
        // Đổi cách lấy địa chỉ không được kéo theo DNS cũ, nên DNS đặt sau cùng.
        if dns != current.dns { commands.append(["-setdnsservers", service] + (dns.isEmpty ? ["empty"] : dns)) }
        return commands
    }
}

/// Một cấu hình đặt tên sẵn, như "Nhà" hay "Công ty".
public struct NetworkProfile: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    /// Dịch vụ mạng được đổi, theo tên trong Cài đặt hệ thống.
    public var service: String
    public var settings: NetworkSettings

    public init(name: String, service: String, settings: NetworkSettings) {
        (self.name, self.service, self.settings) = (name, service, settings)
    }
}

/// Cấu hình cũ, giữ tới khi biết cấu hình mới dùng được. Ghi ra đĩa để app tắt giữa chừng vẫn hoàn tác được.
public struct NetworkCheckpoint: Codable, Equatable, Sendable {
    public var service: String
    public var settings: NetworkSettings
}

public enum NetworkProfileError: LocalizedError, Equatable {
    case noService(String)
    case unsupported(String)
    case invalid(String)
    case failed(String)
    case rolledBack

    public var errorDescription: String? {
        switch self {
        case let .noService(name): tr("Không thấy dịch vụ mạng \(name)", "Network service \(name) was not found")
        case let .unsupported(name): tr("\(name) đang dùng kiểu cấu hình riêng nên app không đổi, để khỏi làm mất nó", "\(name) uses a special configuration, so the app left it alone")
        case let .invalid(reason): reason
        case let .failed(reason): reason
        case .rolledBack: tr("Cấu hình mới làm mất mạng nên app đã trả lại cấu hình cũ", "The new settings broke the connection, so the app restored the old ones")
        }
    }
}

/// Đọc và đổi cấu hình của dịch vụ mạng.
public protocol NetworkConfigurator: Sendable {
    func settings(of service: String) throws -> NetworkSettings
    func apply(_ settings: NetworkSettings, to service: String) throws
}

public struct SystemNetworkConfigurator: NetworkConfigurator {
    public init() {}

    /// Dịch vụ có địa chỉ IP riêng; VPN tự quản lý cấu hình của nó.
    public static func services() -> [String] {
        all().compactMap { service in
            guard SCNetworkServiceGetEnabled(service), let interface = SCNetworkServiceGetInterface(service),
                  let type = SCNetworkInterfaceGetInterfaceType(interface),
                  type == kSCNetworkInterfaceTypeIEEE80211 || type == kSCNetworkInterfaceTypeEthernet else { return nil }
            return SCNetworkServiceGetName(service) as String?
        }
    }

    /// Tên dịch vụ của một cổng như `en0`.
    public static func service(for interface: String) -> String? {
        all().first {
            SCNetworkServiceGetInterface($0).flatMap { SCNetworkInterfaceGetBSDName($0) } as String? == interface
        }.flatMap { SCNetworkServiceGetName($0) as String? }
    }

    private static func all() -> [SCNetworkService] {
        guard let preferences = SCPreferencesCreate(nil, "LappgNotch" as CFString, nil),
              let set = SCNetworkSetCopyCurrent(preferences) else { return [] }
        return SCNetworkSetCopyServices(set) as? [SCNetworkService] ?? []
    }

    public func settings(of name: String) throws -> NetworkSettings {
        guard let service = Self.all().first(where: { SCNetworkServiceGetName($0) as String? == name }) else {
            throw NetworkProfileError.noService(name)
        }
        func configuration(_ type: CFString) -> [String: Any] {
            SCNetworkServiceCopyProtocol(service, type).flatMap { SCNetworkProtocolGetConfiguration($0) } as? [String: Any] ?? [:]
        }
        return try Self.parse(ipv4: configuration(kSCNetworkProtocolTypeIPv4), dns: configuration(kSCNetworkProtocolTypeDNS), name: name)
    }

    /// Chỉ nhận những cấu hình mà app biết cách khôi phục nguyên vẹn.
    static func parse(ipv4: [String: Any], dns: [String: Any], name: String) throws -> NetworkSettings {
        var settings = NetworkSettings(dns: dns["ServerAddresses"] as? [String] ?? [])
        switch ipv4["ConfigMethod"] as? String {
        case "DHCP" where ipv4["DHCPClientID"] == nil: break
        case "Manual":
            guard let addresses = ipv4["Addresses"] as? [String], let masks = ipv4["SubnetMasks"] as? [String],
                  let router = ipv4["Router"] as? String, addresses.count == 1, masks.count == 1 else {
                throw NetworkProfileError.unsupported(name)
            }
            settings.manual = .init(address: addresses[0], mask: masks[0], router: router)
        default: throw NetworkProfileError.unsupported(name)
        }
        return settings
    }

    public func apply(_ settings: NetworkSettings, to service: String) throws {
        for arguments in settings.commands(from: try self.settings(of: service), service: service) {
            let process = Process(), output = Pipe()
            process.executableURL = URL(filePath: "/usr/sbin/networksetup")
            process.arguments = arguments // không qua shell nên tên dịch vụ có ký tự lạ vẫn an toàn
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            // networksetup có lúc báo lỗi mà vẫn thoát mã 0.
            if process.terminationStatus != 0 || text.contains("** Error") {
                throw NetworkProfileError.failed(text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }
}

/// Đổi hồ sơ có điểm quay về, như checkpoint của NetworkManager: mất mạng thì tự trả lại cấu hình cũ.
public struct NetworkProfileSwitcher: Sendable {
    let configurator: any NetworkConfigurator
    let checkpointURL: URL
    /// Mức kết nối ngay lúc này.
    let check: @Sendable () async -> Connectivity
    let wait: @Sendable () async -> Void

    public init(
        configurator: any NetworkConfigurator = SystemNetworkConfigurator(), checkpointURL: URL,
        check: @escaping @Sendable () async -> Connectivity,
        wait: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(3)) }
    ) {
        (self.configurator, self.checkpointURL, self.check, self.wait) = (configurator, checkpointURL, check, wait)
    }

    /// Mỗi lần tối đa 3 giây chờ và 4 giây thử, nên cấu hình hỏng bị trả lại sau chừng nửa phút.
    private static let attempts = 5

    public func apply(_ profile: NetworkProfile) async throws {
        if let problem = profile.settings.problem { throw NetworkProfileError.invalid(problem) }
        try restoreInterrupted()
        let old = try configurator.settings(of: profile.service)
        guard old != profile.settings else { return }
        let before = await check()

        let checkpoint = NetworkCheckpoint(service: profile.service, settings: old)
        try JSONEncoder().encode(checkpoint).write(to: checkpointURL, options: .atomic)
        do {
            try configurator.apply(profile.settings, to: profile.service)
        } catch {
            try restoreInterrupted() // có thể đã đổi được một nửa
            throw error
        }
        var successes = 0
        for _ in 0 ..< Self.attempts {
            await wait()
            successes = Self.isAsGood(await check(), as: before) ? successes + 1 : 0
            if successes == 2 { // lần đầu có thể vẫn đi trên cấu hình cũ chưa kịp đổi
                try FileManager.default.removeItem(at: checkpointURL)
                return
            }
        }
        try restoreInterrupted()
        throw NetworkProfileError.rolledBack
    }

    /// Trước đó đã không có Internet thì chỉ đòi còn nối vào mạng.
    static func isAsGood(_ now: Connectivity, as before: Connectivity) -> Bool {
        before == .full ? now == .full : now != .none
    }

    /// Có điểm quay về nghĩa là lần đổi trước chưa xong: trả lại cấu hình cũ. Trả về true nếu có việc để làm.
    @discardableResult
    public func restoreInterrupted() throws -> Bool {
        guard let data = try? Data(contentsOf: checkpointURL) else { return false }
        let checkpoint = try JSONDecoder().decode(NetworkCheckpoint.self, from: data)
        try configurator.apply(checkpoint.settings, to: checkpoint.service)
        try FileManager.default.removeItem(at: checkpointURL)
        return true
    }
}
