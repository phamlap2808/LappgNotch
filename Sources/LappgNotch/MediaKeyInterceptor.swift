// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

// Cách bắt phím tham khảo MediaKeyInterceptor của boring.notch (GPL-3.0).

import AppKit
import ApplicationServices
import LappgCore

/// Nhận phím âm lượng và độ sáng trước macOS. Phím nào app không xử lý được thì trả lại nguyên vẹn.
@MainActor
final class MediaKeyInterceptor {
    private enum Key: Int { case soundUp = 0, soundDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7 }

    /// NX_SYSDEFINED: loại sự kiện chứa phím media, CGEventType không có tên cho nó.
    private static let systemDefined: UInt32 = 14

    weak var monitor: HUDMonitor?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    static func requestPermission() {
        // Giá trị của kAXTrustedCheckOptionPrompt; hằng gốc là biến toàn cục nên Swift 6 không cho dùng.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func openPermissionSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// Bật hoặc tắt cho khớp với cài đặt và quyền hiện có. Trả về true nếu đang bắt phím.
    func sync(enabled: Bool) -> Bool {
        if enabled, AXIsProcessTrusted() {
            if tap == nil { start() }
        } else {
            stop()
        }
        return tap != nil
    }

    private func start() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << Self.systemDefined,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                // Nguồn sự kiện gắn vào run loop chính nên callback luôn ở luồng chính.
                nonisolated(unsafe) let event = event
                let isHandled = MainActor.assumeIsolated {
                    Unmanaged<MediaKeyInterceptor>.fromOpaque(context).takeUnretainedValue().handle(type, event)
                }
                return isHandled ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: context
        ) else { return }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap
        self.source = source
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard type.rawValue == Self.systemDefined, let monitor,
              let key = NSEvent(cgEvent: event), key.subtype.rawValue == 8, // phím media
              (key.data1 & 0xFF00) >> 8 == 0x0A, // nhấn xuống
              let code = Key(rawValue: (key.data1 & 0xFFFF_0000) >> 16) else { return false }

        // ⌥ một mình là lối tắt mở Cài đặt của macOS: để hệ thống xử lý.
        let hasOption = key.modifierFlags.contains(.option)
        let isFine = hasOption && key.modifierFlags.contains(.shift)
        if hasOption, !isFine { return false }

        return switch code {
        case .soundUp: monitor.stepVolume(up: true, fine: isFine)
        case .soundDown: monitor.stepVolume(up: false, fine: isFine)
        case .mute: monitor.toggleMute()
        case .brightnessUp: monitor.stepBrightness(up: true, fine: isFine)
        case .brightnessDown: monitor.stepBrightness(up: false, fine: isFine)
        }
    }
}
