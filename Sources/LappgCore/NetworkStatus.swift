// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

/// Kết nối này ra tới đâu. Cách chia theo NetworkManager.
public enum Connectivity: Equatable, Sendable {
    /// Chưa kiểm tra hoặc không bật kiểm tra: coi như có thể dùng được.
    case unknown
    /// Không có đường ra mạng nào.
    case none
    /// Có mạng nhưng bị trang đăng nhập chặn (quán cà phê, khách sạn).
    case portal
    /// Có mạng nhưng không ra được Internet.
    case limited
    case full
}

public struct NetworkLink: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case wifi, ethernet, other }

    public var interface: String
    public var kind: Kind
    public var address: String?
    public var router: String?

    public init(interface: String, kind: Kind, address: String? = nil, router: String? = nil) {
        self.interface = interface
        self.kind = kind
        self.address = address
        self.router = router
    }
}

public struct VPNLink: Equatable, Sendable {
    public var name: String
    public var interface: String
    /// Mọi lưu lượng đi qua VPN, hay chỉ một phần (như Tailscale mặc định).
    public var carriesAllTraffic: Bool

    public init(name: String, interface: String, carriesAllTraffic: Bool) {
        self.name = name
        self.interface = interface
        self.carriesAllTraffic = carriesAllTraffic
    }
}

public struct NetworkStatus: Equatable, Sendable {
    /// Cổng thật đang mang lưu lượng, kể cả khi VPN đè lên trên; nil khi mất mạng.
    public var link: NetworkLink?
    public var vpns: [VPNLink] = []
    public var dns: [String] = []
    /// Điểm phát từ điện thoại, mạng di động.
    public var isExpensive = false
    /// Chế độ dữ liệu thấp.
    public var isConstrained = false
    /// Tốc độ liên kết Wi-Fi, Mb/s. Không phải tốc độ Internet.
    public var wifiRate: Double?
    public var connectivity = Connectivity.unknown

    public init(link: NetworkLink? = nil) { self.link = link }

    /// Dựng trạng thái từ kho cấu hình động của macOS. `kinds` là loại của từng cổng.
    init(store: [String: [String: Any]], kinds: [String: NetworkLink.Kind]) {
        struct Service { var id: String; var interface: String; var address: String?; var router: String?; var isRoutable = false }

        let prefix = "State:/Network/Service/"
        var services: [String: Service] = [:]
        for family in ["IPv4", "IPv6"] { // IPv4 trước, nên địa chỉ IPv4 được ưu tiên
            for (key, value) in store where key.hasPrefix(prefix) && key.hasSuffix("/" + family) {
                guard let interface = value["InterfaceName"] as? String else { continue }
                let id = String(key.dropFirst(prefix.count).dropLast(family.count + 1))
                let addresses = value["Addresses"] as? [String] ?? []
                let router = value["Router"] as? String
                var service = services[id] ?? Service(id: id, interface: interface)
                service.address = service.address ?? addresses.first
                service.router = service.router ?? router
                if addresses.contains(where: { !$0.lowercased().hasPrefix("fe80:") }) { service.isRoutable = true }
                services[id] = service
            }
        }

        let primary = ["IPv4", "IPv6"].lazy
            .compactMap { store["State:/Network/Global/" + $0]?["PrimaryInterface"] as? String }.first
        let order = store["Setup:/Network/Global/IPv4"]?["ServiceOrder"] as? [String] ?? []
        let ranked = services.values.sorted {
            let ranks = ($0, $1)
            let left = order.firstIndex(of: ranks.0.id) ?? .max, right = order.firstIndex(of: ranks.1.id) ?? .max
            return left == right ? $0.interface < $1.interface : left < right
        }

        if let primary {
            // VPN giữ đường chính thì tìm cổng thật bên dưới: cổng đầu tiên có router.
            let carrier = Self.isTunnel(primary)
                ? ranked.first { !Self.isTunnel($0.interface) && $0.router != nil }
                : ranked.first { $0.interface == primary }
            let interface = carrier?.interface ?? primary
            link = NetworkLink(
                interface: interface, kind: kinds[interface] ?? .other,
                address: carrier?.address, router: carrier?.router
            )
        }
        // macOS tự mở nhiều utun cho dịch vụ nội bộ; chúng chỉ có địa chỉ fe80 và không phải VPN.
        vpns = ranked.filter { Self.isTunnel($0.interface) && ($0.isRoutable || $0.interface == primary) }.map {
            VPNLink(
                name: store["Setup:/Network/Service/" + $0.id]?["UserDefinedName"] as? String ?? "VPN",
                interface: $0.interface, carriesAllTraffic: $0.interface == primary
            )
        }
        dns = store["State:/Network/Global/DNS"]?["ServerAddresses"] as? [String] ?? []
        connectivity = link == nil ? .none : .unknown
    }

    private static func isTunnel(_ interface: String) -> Bool {
        ["utun", "ipsec", "ppp", "tun", "tap"].contains { interface.hasPrefix($0) }
    }
}

/// Đọc câu trả lời của trang kiểm tra. Mạng có trang đăng nhập sẽ trả lời thay cho trang thật.
enum ConnectivityProbe {
    /// Phải là HTTP: trang đăng nhập không chen được vào HTTPS nên sẽ chỉ thấy lỗi.
    static let url = URL(string: "http://captive.apple.com/hotspot-detect.html")!

    static func evaluate(status: Int, body: String) -> Connectivity {
        if status == 200, body.contains("<BODY>Success</BODY>") { return .full }
        return status >= 500 && status != 511 ? .limited : .portal // 511: mạng đòi đăng nhập
    }
}

public enum NetworkEvent: Equatable, Sendable {
    case connected(NetworkLink.Kind)
    case disconnected
    case needsLogin
    case noInternet
    case online
    case vpnUp(String)
    case vpnDown(String)
}

/// So hai trạng thái đã ổn định và chọn một điều đáng báo nhất.
struct NetworkEventFilter {
    private var last: NetworkStatus?

    mutating func event(for status: NetworkStatus) -> NetworkEvent? {
        defer { last = status }
        guard let last else { return nil }
        guard let link = status.link else { return last.link == nil ? nil : .disconnected }

        if status.connectivity != last.connectivity {
            if status.connectivity == .portal { return .needsLogin }
            if status.connectivity == .limited { return .noInternet }
        }
        if last.link?.interface != link.interface { return .connected(link.kind) }
        if status.connectivity == .full, last.connectivity == .limited || last.connectivity == .portal { return .online }

        let (old, new) = (last.vpns.map(\.name), status.vpns.map(\.name))
        if let name = new.first(where: { !old.contains($0) }) { return .vpnUp(name) }
        if let name = old.first(where: { !new.contains($0) }) { return .vpnDown(name) }
        return nil
    }
}
