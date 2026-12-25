// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation
import IOKit.ps

/// Theo dõi âm lượng, độ sáng và nguồn điện bằng thông báo của hệ thống, không hỏi vòng.
/// Chỉ tạo một lần và sống suốt vòng đời app.
@MainActor
public final class HUDMonitor {
    private let onEvent: (HUDEvent) -> Void

    private var device = AudioObjectID(kAudioObjectUnknown)
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var lastVolume: HUDEvent?

    private var brightness: BrightnessFilter?
    private var getBrightness: (() -> Double?)?
    private var setBrightness: ((Double) -> Bool)?
    private var power = PowerFilter()

    /// Callback C của DisplayServices không nhận con trỏ ngữ cảnh.
    private static weak var current: HUDMonitor?

    public init(onEvent: @escaping (HUDEvent) -> Void) {
        self.onEvent = onEvent
        Self.current = self
        startVolume()
        startBrightness()
        startPower()
    }

    // MARK: Âm lượng

    private static let volumeSelectors = [
        kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute,
    ]

    private static func address(
        _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope
    ) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private func startVolume() {
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.followDefaultDevice() }
        }
        followDefaultDevice()
    }

    private func followDefaultDevice() {
        if let deviceListener {
            for selector in Self.volumeSelectors {
                var address = Self.address(selector, kAudioDevicePropertyScopeOutput)
                AudioObjectRemovePropertyListenerBlock(device, &address, .main, deviceListener)
            }
        }
        device = Self.read(
            AudioObjectID(kAudioObjectSystemObject),
            Self.address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal),
            initial: AudioObjectID(kAudioObjectUnknown)
        ) ?? AudioObjectID(kAudioObjectUnknown)
        // Đổi loa hay tai nghe kéo theo mức âm khác, nhưng đó không phải người dùng chỉnh.
        lastVolume = currentVolume()

        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.volumeChanged() }
        }
        deviceListener = listener
        for selector in Self.volumeSelectors {
            var address = Self.address(selector, kAudioDevicePropertyScopeOutput)
            AudioObjectAddPropertyListenerBlock(device, &address, .main, listener)
        }
    }

    private func volumeChanged() {
        // CoreAudio thường báo nhiều lần cho một thay đổi.
        guard let volume = currentVolume(), volume != lastVolume else { return }
        lastVolume = volume
        onEvent(volume)
    }

    /// nil với thiết bị không cho chỉnh âm bằng phần mềm (ví dụ nhiều màn hình HDMI).
    private func currentVolume() -> HUDEvent? {
        guard let level = Self.read(
            device,
            Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput),
            initial: Float32(0)
        ) else { return nil }
        let muted = Self.read(
            device, Self.address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput), initial: UInt32(0)
        )
        return .volume(level: Double(level), isMuted: muted == 1)
    }

    /// Chỉnh âm lượng thay cho macOS. Trả về false nếu thiết bị không cho chỉnh.
    public func stepVolume(up: Bool, fine: Bool) -> Bool {
        guard case let .volume(level, isMuted)? = currentVolume() else { return false }
        let target = Float32(steppedLevel(from: level, up: up, fine: fine))
        guard write(target, kAudioHardwareServiceDeviceProperty_VirtualMainVolume) else { return false }
        if isMuted, up { _ = write(UInt32(0), kAudioDevicePropertyMute) }
        reportVolume()
        return true
    }

    public func toggleMute() -> Bool {
        guard case let .volume(_, isMuted)? = currentVolume(),
              write(UInt32(isMuted ? 0 : 1), kAudioDevicePropertyMute) else { return false }
        reportVolume()
        return true
    }

    /// Luôn báo, kể cả khi đã ở mức tối đa hay tối thiểu, để người dùng thấy phím có tác dụng.
    private func reportVolume() {
        guard let volume = currentVolume() else { return }
        lastVolume = volume
        onEvent(volume)
    }

    private func write<Value: BitwiseCopyable>(_ value: Value, _ selector: AudioObjectPropertySelector) -> Bool {
        var address = Self.address(selector, kAudioDevicePropertyScopeOutput)
        var isSettable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device, &address, &isSettable) == noErr, isSettable.boolValue else { return false }
        var value = value
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Value>.size), &value) == noErr
    }

    private static func read<Value: BitwiseCopyable>(
        _ object: AudioObjectID, _ address: AudioObjectPropertyAddress, initial: Value
    ) -> Value? {
        var address = address
        var value = initial
        var size = UInt32(MemoryLayout<Value>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    // MARK: Độ sáng

    /// macOS không có API công khai cho độ sáng màn hình trong. Thiếu framework riêng này thì
    /// chỉ mất HUD độ sáng.
    private func startBrightness() {
        typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
        typealias Register = @convention(c) (CGDirectDisplayID, CGDirectDisplayID, CFNotificationCallback) -> Int32

        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let library = dlopen(path, RTLD_LAZY),
              let get = dlsym(library, "DisplayServicesGetBrightness"),
              let register = dlsym(library, "DisplayServicesRegisterForBrightnessChangeNotifications"),
              let display = Self.builtInDisplay else { return }

        var value: Float = 0
        guard unsafeBitCast(get, to: Get.self)(display, &value) == 0 else { return }
        brightness = BrightnessFilter(initial: Double(value))
        getBrightness = {
            var value: Float = 0
            return unsafeBitCast(get, to: Get.self)(display, &value) == 0 ? Double(value) : nil
        }
        if let set = dlsym(library, "DisplayServicesSetBrightness") {
            setBrightness = { unsafeBitCast(set, to: Set.self)(display, Float($0)) == 0 }
        }
        // Thông báo đến từ luồng nền.
        _ = unsafeBitCast(register, to: Register.self)(display, display) { _, _, _, _, info in
            guard let value = (info as NSDictionary?)?["value"] as? Double else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { HUDMonitor.current?.brightnessChanged(value) } }
        }
    }

    /// Chỉnh độ sáng màn hình trong thay cho macOS. Trả về false nếu không làm được.
    public func stepBrightness(up: Bool, fine: Bool) -> Bool {
        // Gập máy dùng màn hình ngoài thì để macOS xử lý.
        guard Self.builtInDisplay != nil, let level = getBrightness?() else { return false }
        let target = steppedLevel(from: level, up: up, fine: fine)
        guard setBrightness?(target) == true else { return false }
        onEvent(.brightness(level: target))
        return true
    }

    private static var builtInDisplay: CGDirectDisplayID? {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    private func brightnessChanged(_ value: Double) {
        if brightness?.shouldShow(value, at: .now) == true { onEvent(.brightness(level: value)) }
    }

    // MARK: Nguồn điện

    private func startPower() {
        _ = power.event(for: SystemSampler.batteryStatus())
        let source = IOPSNotificationCreateRunLoopSource({ _ in
            MainActor.assumeIsolated { HUDMonitor.current?.powerChanged() }
        }, nil)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    private func powerChanged() {
        if let event = power.event(for: SystemSampler.batteryStatus()) { onEvent(event) }
    }
}
