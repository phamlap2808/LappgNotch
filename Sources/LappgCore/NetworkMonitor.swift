// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import CoreWLAN
import Foundation
import Network
import SystemConfiguration

/// Theo dõi kết nối mạng bằng thông báo của hệ thống. Chỉ đọc; việc đổi mạng nằm ở NetworkControl và NetworkProfile.
/// Chỉ tạo một lần và sống suốt vòng đời app.
///
/// Cách tổ chức học từ NetworkManager (cổng chính, mức kết nối, bộ phát sự kiện), mã viết riêng.
@MainActor
public final class NetworkMonitor {
    private static let patterns = [
        "State:/Network/Global/(IPv4|IPv6|DNS)", "State:/Network/Service/[^/]+/(IPv4|IPv6)",
        "Setup:/Network/Global/IPv4", "Setup:/Network/Service/[^/]+",
    ]

    public private(set) var status = NetworkStatus()
    private let onChange: (NetworkStatus) -> Void
    private let onEvent: (NetworkEvent) -> Void

    private var store: SCDynamicStore?
    private let path = NWPathMonitor()
    private var filter = NetworkEventFilter()
    private var settling: Task<Void, Never>?
    private var checking: Task<Void, Never>?

    /// Gửi yêu cầu nhỏ tới captive.apple.com để biết có Internet thật không.
    public var checksInternet: Bool {
        didSet {
            guard checksInternet != oldValue else { return }
            if !checksInternet { setConnectivity(status.link == nil ? .none : .unknown) }
            startChecking()
        }
    }

    public init(
        checksInternet: Bool, onChange: @escaping (NetworkStatus) -> Void, onEvent: @escaping (NetworkEvent) -> Void
    ) {
        self.checksInternet = checksInternet
        self.onChange = onChange
        self.onEvent = onEvent

        var context = SCDynamicStoreContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil
        )
        store = SCDynamicStoreCreate(nil, "LappgNotch" as CFString, { _, _, info in
            guard let info else { return }
            let monitor = Unmanaged<NetworkMonitor>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.refresh() }
        }, &context)
        if let store {
            SCDynamicStoreSetNotificationKeys(store, nil, Self.patterns as CFArray)
            SCDynamicStoreSetDispatchQueue(store, .main)
        }
        path.pathUpdateHandler = { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        path.start(queue: .main)
        refresh()
    }

    // MARK: Trạng thái

    public func refresh() {
        let values = store.flatMap { SCDynamicStoreCopyMultiple($0, nil, Self.patterns as CFArray) } as? [String: [String: Any]]
        var new = NetworkStatus(store: values ?? [:], kinds: Self.interfaceKinds())
        new.isExpensive = new.link != nil && path.currentPath.isExpensive
        new.isConstrained = new.link != nil && path.currentPath.isConstrained
        if new.link?.kind == .wifi {
            new.wifiRate = CWWiFiClient.shared().interface()?.transmitRate()
        }

        let isSameNetwork = new.link?.interface == status.link?.interface && new.link?.router == status.link?.router
        if isSameNetwork, new.link != nil { new.connectivity = status.connectivity }
        var comparable = new
        comparable.wifiRate = status.wifiRate // tốc độ Wi-Fi dao động liên tục, không phải đổi mạng
        let changed = comparable != status
        publish(new)
        if changed { startChecking() }
    }

    private func setConnectivity(_ connectivity: Connectivity) {
        var new = status
        new.connectivity = connectivity
        publish(new)
    }

    private func publish(_ new: NetworkStatus) {
        guard new != status else { return }
        status = new
        onChange(new)
        settle()
    }

    /// Đổi mạng là một chuỗi thay đổi nhỏ; đợi yên rồi mới báo, để đứt một nhịp không thành báo động.
    /// Dùng đồng hồ dừng khi máy ngủ: mở nắp máy thì vẫn đợi đủ cho Wi-Fi nối lại.
    private func settle() {
        settling?.cancel()
        settling = Task { [weak self, isDown = status.link == nil] in
            try? await Task.sleep(for: .seconds(isDown ? 4 : 1.5), clock: .suspending)
            guard !Task.isCancelled, let self else { return }
            if let event = filter.event(for: status) { onEvent(event) }
        }
    }

    private static func interfaceKinds() -> [String: NetworkLink.Kind] {
        var kinds: [String: NetworkLink.Kind] = [:]
        for interface in SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? [] {
            guard let name = SCNetworkInterfaceGetBSDName(interface) as String? else { continue }
            let type = SCNetworkInterfaceGetInterfaceType(interface)
            kinds[name] = type == kSCNetworkInterfaceTypeIEEE80211 ? .wifi : type == kSCNetworkInterfaceTypeEthernet ? .ethernet : .other
        }
        return kinds
    }

    // MARK: Kiểm tra Internet

    private func startChecking() {
        checking?.cancel()
        guard checksInternet, status.link != nil else { return }
        checking = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            while !Task.isCancelled {
                var result = await Self.probe()
                if result == .limited { // một gói lạc không đủ để kết luận mất Internet
                    try? await Task.sleep(for: .seconds(3))
                    if Task.isCancelled { return }
                    result = await Self.probe()
                }
                guard !Task.isCancelled, let self else { return }
                setConnectivity(result)
                try? await Task.sleep(for: .seconds(result == .full ? 300 : 20))
            }
        }
    }

    /// Mức kết nối ngay lúc này, kể cả khi không còn đường ra mạng nào.
    nonisolated public static func check() async -> Connectivity {
        let hasRoute = ["IPv4", "IPv6"].contains { SCDynamicStoreCopyValue(nil, "State:/Network/Global/\($0)" as CFString) != nil }
        return hasRoute ? await probe(timeout: 4) : .none
    }

    nonisolated public static func probe(timeout: TimeInterval = 10) async -> Connectivity {
        let configuration = URLSessionConfiguration.ephemeral // không cookie, không bộ nhớ đệm
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration, delegate: RedirectBlocker(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(from: ConnectivityProbe.url),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .limited }
        return ConnectivityProbe.evaluate(status: status, body: String(decoding: data.prefix(4096), as: UTF8.self))
    }
}

/// Bị chuyển hướng tức là gặp trang đăng nhập; không đi theo.
private final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest _: URLRequest
    ) async -> URLRequest? { nil }
}
