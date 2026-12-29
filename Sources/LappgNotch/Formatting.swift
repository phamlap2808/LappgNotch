// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation
import LappgCore
import SwiftUI

enum Format {
    static func percent(_ value: Double?) -> String {
        value.map { "\(Int(($0 * 100).rounded()))%" } ?? "–"
    }

    static func gigabytes(_ bytes: UInt64) -> String {
        (Double(bytes) / 1_073_741_824).formatted(.number.precision(.fractionLength(1)))
    }

    static func rate(_ bytesPerSecond: Double?) -> String {
        guard let value = bytesPerSecond else { return "–" }
        if value < 1_000_000 { return "\(Int((value / 1000).rounded())) KB/s" }
        let megabytes = value / 1_000_000
        return megabytes.formatted(.number.precision(.fractionLength(megabytes < 100 ? 1 : 0))) + " MB/s"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total) giây" }
        if total < 3600 { return "\(total / 60) phút \(total % 60) giây" }
        return "\(total / 3600) giờ \(total % 3600 / 60) phút"
    }

    /// Giờ của thông báo; khác ngày thì kèm ngày.
    static func moment(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.day, .month, .hour, .minute], from: date)
        let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        return "\(parts.day ?? 0)/\(parts.month ?? 0) \(time)"
    }

    static func minutes(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) phút" : "\(minutes / 60)g\(String(format: "%02d", minutes % 60))"
    }
}

extension ClaudeSession.State {
    func color(for agent: Agent) -> Color {
        switch self {
        case .idle: .secondary
        case .working: agent.color
        case .waiting: .orange
        case .done: .green
        case .failed: .red
        }
    }

    var label: String {
        switch self {
        case .idle: "Sẵn sàng"
        case .working: "Đang chạy"
        case .waiting("approval"): "Chờ duyệt"
        case .waiting("clarify"), .waiting("elicitation"), .waiting("sudo"), .waiting("secret"): "Chờ bạn"
        case let .waiting(tool): tool.map { "Chờ duyệt \($0)" } ?? "Chờ bạn"
        case .done(0): "Đã xong"
        case let .done(count): "Còn \(count) tác vụ nền"
        case .failed: "Lỗi"
        }
    }
}

extension ClaudeSession {
    var color: Color { state.color(for: agent) }
}

extension Agent {
    var color: Color { self == .claude ? .claude : Color(red: 0.70, green: 0.62, blue: 1.00) }
}

extension HUDEvent {
    /// Tắt tiếng thì coi như mức 0, giống HUD của macOS. Sự kiện mạng không có mức.
    var level: Double? {
        switch self {
        case let .volume(level, isMuted): isMuted ? 0 : level
        case let .brightness(level): level
        case let .pluggedIn(battery), let .unplugged(battery), let .lowBattery(battery): battery
        case .network: nil
        }
    }

    var symbol: String {
        switch self {
        case .volume:
            switch level ?? 0 {
            case 0: "speaker.slash.fill"
            case ..<0.34: "speaker.wave.1.fill"
            case ..<0.67: "speaker.wave.2.fill"
            default: "speaker.wave.3.fill"
            }
        case .brightness: (level ?? 0) < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .pluggedIn: "powerplug.fill"
        case .unplugged: "battery.75percent"
        case .lowBattery: "battery.25percent"
        case let .network(event): event.symbol
        }
    }

    var label: String {
        switch self {
        case let .volume(_, isMuted): isMuted ? "Tắt tiếng" : "Âm lượng"
        case .brightness: "Độ sáng"
        case .pluggedIn: "Đã cắm điện"
        case .unplugged: "Đang dùng pin"
        case .lowBattery: "Pin yếu"
        case let .network(event): event.label
        }
    }

    var color: Color {
        switch self {
        case .volume, .unplugged: .primary
        case .brightness: Color(red: 1.00, green: 0.84, blue: 0.40)
        case .pluggedIn: .green
        case .lowBattery: .red
        case let .network(event): event.color
        }
    }

    /// Âm lượng và độ sáng là thứ đang được chỉnh nên cần thanh mức; pin chỉ cần con số.
    var showsBar: Bool {
        switch self {
        case .volume, .brightness: true
        case .pluggedIn, .unplugged, .lowBattery, .network: false
        }
    }
}

extension Color {
    static let claude = Color(red: 0.93, green: 0.53, blue: 0.38)
}
