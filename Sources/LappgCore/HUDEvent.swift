// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

/// Thay đổi tức thời của máy, đáng hiện thoáng qua ở notch.
public enum HUDEvent: Equatable, Sendable {
    case volume(level: Double, isMuted: Bool)
    case brightness(level: Double)
    case pluggedIn(battery: Double)
    case unplugged(battery: Double)
    case lowBattery(battery: Double)
    case network(NetworkEvent)
}

/// Mức kế tiếp khi bấm phím: làm tròn về nấc gần nhất rồi đi một nấc.
/// `fine` là nấc nhỏ khi giữ ⇧⌥.
func steppedLevel(from level: Double, up: Bool, fine: Bool) -> Double {
    let steps = fine ? 64.0 : 16.0
    return min(1, max(0, ((level * steps).rounded() + (up ? 1 : -1)) / steps))
}

/// Phân biệt người dùng chỉnh độ sáng với cảm biến ánh sáng tự chỉnh từng chút một.
struct BrightnessFilter {
    /// Một nấc phím là 1/16, nấc nhỏ (⇧⌥) là 1/64.
    private static let threshold = 0.012
    private static let window: TimeInterval = 0.5

    private var last: Double
    private var reference: Double
    private var referenceTime: Date = .distantPast

    init(initial: Double) {
        last = initial
        reference = initial
    }

    mutating func shouldShow(_ value: Double, at now: Date) -> Bool {
        if now.timeIntervalSince(referenceTime) > Self.window {
            reference = last
            referenceTime = now
        }
        last = value
        guard abs(value - reference) >= Self.threshold else { return false }
        referenceTime = now // đang chỉnh liên tục thì giữ HUD
        return true
    }
}

/// Chỉ báo lúc cắm, rút sạc, hoặc khi pin tụt qua mốc 20% và 10%.
struct PowerFilter {
    private static let lowMarks = [0.2, 0.1]
    private var last: BatteryStatus?

    mutating func event(for status: BatteryStatus?) -> HUDEvent? {
        defer { last = status }
        guard let status, let last else { return nil }
        if status.isPluggedIn != last.isPluggedIn {
            return status.isPluggedIn ? .pluggedIn(battery: status.fraction) : .unplugged(battery: status.fraction)
        }
        let crossed = Self.lowMarks.contains { last.fraction > $0 && status.fraction <= $0 }
        return !status.isPluggedIn && crossed ? .lowBattery(battery: status.fraction) : nil
    }
}
