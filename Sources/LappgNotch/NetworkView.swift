// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import LappgCore
import SwiftUI

/// Tab Mạng: đang nối bằng gì, ra được tới đâu, tốc độ và VPN.
struct NetworkView: View {
    let model: AppModel

    private var status: NetworkStatus { model.network }

    var body: some View {
        VStack(spacing: 16) {
            header
            HStack(spacing: 22) {
                RateColumn(title: "TẢI XUỐNG", color: .download, value: model.snapshot.network?.downBytesPerSecond, history: model.downHistory)
                RateColumn(title: "TẢI LÊN", color: .upload, value: model.snapshot.network?.upBytesPerSecond, history: model.upHistory)
            }
            .padding(.horizontal, 6)
            NetworkControls(model: model)
            if model.networkTools.showsWiFiList, model.networkTools.isWiFiOn == true {
                WiFiList(tools: model.networkTools)
            } else if !details.isEmpty {
                VStack(spacing: 7) {
                    ForEach(details, id: \.label) { row in
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.label).foregroundStyle(.secondary)
                            Spacer(minLength: 12)
                            Text(row.value).monospacedDigit().lineLimit(1).truncationMode(.middle)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 6)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: status.symbol).font(.system(size: 17, weight: .bold)).foregroundStyle(status.color)
                .frame(width: 38, height: 38).background(status.color.opacity(0.2), in: .circle)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(status.link?.kind.label ?? "Không có mạng").font(.system(size: 15, weight: .semibold))
                    ForEach(status.vpns, id: \.interface) { vpn in
                        badge("lock.fill", vpn.name, .teal)
                            .help(vpn.carriesAllTraffic ? "Mọi lưu lượng đi qua VPN này" : "Chỉ một phần lưu lượng đi qua VPN này")
                    }
                    if status.isExpensive { badge("personalhotspot", "Tính dung lượng", .orange) }
                    if status.isConstrained { badge("tortoise.fill", "Dữ liệu thấp", .orange) }
                }
                Text(status.summary).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.75))
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            if status.connectivity == .portal {
                Button("Đăng nhập") { model.openLoginPage() }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 28)
                    .background(status.color.opacity(0.35), in: .capsule)
            }
        }
        .padding(14)
        .tintedCard(status.color)
    }

    private func badge(_ symbol: String, _ text: String, _ color: Color) -> some View {
        Text("\(Image(systemName: symbol)) \(text)")
            .font(.system(size: 10, weight: .semibold)).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(color.opacity(0.2), in: .capsule)
    }

    private var details: [(label: String, value: String)] {
        guard let link = status.link else { return [] }
        let rows: [(String, String?)] = [
            ("Địa chỉ IP", link.address.map { "\($0) (\(link.interface))" }),
            ("Router", link.router),
            ("DNS", status.dns.isEmpty ? nil : status.dns.prefix(2).joined(separator: ", ")),
            ("Tốc độ liên kết Wi-Fi", status.wifiRate.flatMap { $0 > 0 ? "\(Int($0)) Mb/s" : nil }),
        ]
        return rows.compactMap { label, value in value.map { (label, $0) } }
    }
}

private struct RateColumn: View {
    let title: String
    let color: Color
    let value: Double?
    let history: [Double]

    var body: some View {
        // Cột cao nhất là đỉnh trong khoảng đang xem; sàn 100 KB/s để mạng rảnh không trông như bận.
        let peak = max(100_000, history.max() ?? 0)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.rate(value)).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                Spacer(minLength: 4)
                Text(title).font(.system(size: 10, weight: .bold)).foregroundStyle(color)
            }
            .lineLimit(1)
            HistoryBars(values: history.map { $0 / peak }) { _ in color }.frame(height: 30)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

extension Color {
    static let download = Color(red: 0.36, green: 0.80, blue: 0.98)
    static let upload = Color(red: 0.70, green: 0.62, blue: 1.00)
}

extension NetworkLink.Kind {
    var label: String {
        switch self {
        case .wifi: "Wi-Fi"
        case .ethernet: "Mạng dây"
        case .other: "Mạng khác"
        }
    }

    var symbol: String {
        switch self {
        case .wifi: "wifi"
        case .ethernet: "cable.connector"
        case .other: "network"
        }
    }
}

extension NetworkStatus {
    var hasProblem: Bool { [.none, .portal, .limited].contains(connectivity) }

    var symbol: String {
        guard let link else { return "wifi.slash" }
        guard hasProblem else { return link.kind.symbol }
        return link.kind == .wifi ? "wifi.exclamationmark" : "exclamationmark.triangle.fill"
    }

    var color: Color {
        switch connectivity {
        case .none: .red
        case .portal, .limited: .orange
        case .unknown, .full: .download
        }
    }

    /// Đủ ngắn để nằm cạnh notch.
    var problem: String? {
        switch connectivity {
        case .none: "Mất mạng"
        case .portal: "Cần đăng nhập"
        case .limited: "Không có Internet"
        case .unknown, .full: nil
        }
    }

    var summary: String {
        switch connectivity {
        case .none: "Mac chưa nối vào mạng nào"
        case .portal: "Mạng này đòi đăng nhập trên trang web"
        case .limited: "Đã nối nhưng không ra được Internet"
        case .full: "Có Internet"
        case .unknown: "Đã kết nối"
        }
    }
}

extension NetworkEvent {
    var symbol: String {
        switch self {
        case let .connected(kind): kind.symbol
        case .disconnected: "wifi.slash"
        case .needsLogin: "wifi.exclamationmark"
        case .noInternet: "exclamationmark.triangle.fill"
        case .online: "checkmark.circle.fill"
        case .vpnUp: "lock.fill"
        case .vpnDown: "lock.open.fill"
        }
    }

    var label: String {
        switch self {
        case let .connected(kind): "Đã nối \(kind.label)"
        case .disconnected: "Mất mạng"
        case .needsLogin: "Mạng cần đăng nhập"
        case .noInternet: "Không có Internet"
        case .online: "Đã có Internet"
        case let .vpnUp(name): "Đã bật \(name)"
        case let .vpnDown(name): "Đã tắt \(name)"
        }
    }

    var color: Color {
        switch self {
        case .connected, .online: .green
        case .disconnected: .red
        case .needsLogin, .noInternet: .orange
        case .vpnUp: .teal
        case .vpnDown: .primary
        }
    }
}
