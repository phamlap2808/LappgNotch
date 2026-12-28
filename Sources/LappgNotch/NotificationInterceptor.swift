// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import AppKit
import ApplicationServices
import LappgCore

/// Đọc banner thông báo của macOS qua Accessibility rồi dời nó ra ngoài màn hình.
/// Không đóng banner, nên thông báo vẫn vào Trung tâm thông báo như thường.
/// macOS không có API chính thức cho việc này: nếu cấu trúc banner đổi, app để nguyên banner.
@MainActor
final class NotificationInterceptor {
    private static let bundleID = "com.apple.notificationcenterui"
    private static let hiddenY: CGFloat = -4000

    var onNotice: ((SystemNotice) -> Void)?
    /// Notch còn đang giữ thông báo này. Hết giữ thì thông báo kiểu Alert phải hiện lại, kẻo bị mất.
    var isShowing: ((SystemNotice.ID) -> Bool)?

    private var pid: pid_t = 0
    private var app: AXUIElement?
    private var observer: AXObserver?
    private var timer: Timer?
    private var seen: [SystemNotice.ID] = []
    private var elements: [SystemNotice.ID: AXUIElement] = [:]

    /// Gọi đều đặn: bật, tắt theo cài đặt và quyền, gắn lại khi tiến trình thông báo khởi động lại.
    func sync(enabled: Bool) -> Bool {
        guard enabled, AXIsProcessTrusted(),
              let current = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first?.processIdentifier
        else { stop(); return false }
        if current != pid { stop(); start(current) }
        scan()
        return observer != nil
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let app { Self.windows(app).forEach(restore) }
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = nil
        app = nil
        pid = 0
        elements = [:]
    }

    /// Mở đúng nơi thông báo trỏ tới. Trả về false khi banner không còn.
    func open(_ id: SystemNotice.ID) -> Bool {
        guard let element = elements[id] else { return false }
        return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    private func start(_ pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        var created: AXObserver?
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard AXObserverCreate(pid, { _, _, _, context in
            guard let context else { return }
            // Nguồn sự kiện gắn vào run loop chính nên callback luôn ở luồng chính.
            MainActor.assumeIsolated { Unmanaged<NotificationInterceptor>.fromOpaque(context).takeUnretainedValue().scan() }
        }, &created) == .success, let created,
            AXObserverAddNotification(created, app, kAXWindowCreatedNotification as CFString, context) == .success
        else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        self.pid = pid
        self.app = app
        observer = created
    }

    private func scan() {
        guard let app else { return }
        let windows = Self.windows(app)
        // Banner tiếp theo dùng lại cửa sổ đang có và không báo gì, nên phải hỏi lại khi cửa sổ còn.
        if windows.isEmpty {
            timer?.invalidate()
            timer = nil
            elements = [:]
        } else if timer == nil {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.scan() } }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        windows.forEach(handle)
    }

    private func handle(_ window: AXUIElement) {
        var items: [AXUIElement] = [], count = 0
        collect(window, depth: 0, into: &items, count: &count)
        // Banner đang trượt đi không còn được đánh dấu là thông báo: để yên, kẻo nó nháy lại ở góc màn hình.
        if items.isEmpty, count < 20 { return }
        guard SystemNotice.isBannerWindow(itemCount: items.count, elementCount: count) else { restore(window); return }

        var canHide = true
        for item in items {
            guard let notice = Self.read(item) else { canHide = false; continue }
            if notice.hasOwnAlerts { canHide = false; continue }
            elements[notice.id] = item
            if !seen.contains(notice.id) {
                seen = (seen + [notice.id]).suffix(200)
                onNotice?(notice)
            }
            if notice.isPersistent, isShowing?(notice.id) != true { canHide = false }
        }
        if canHide { move(window, to: Self.hiddenY) } else { restore(window) }
    }

    private func collect(_ element: AXUIElement, depth: Int, into items: inout [AXUIElement], count: inout Int) {
        count += 1
        guard depth < 12, count < 60 else { return }
        let subrole = Self.value(element, kAXSubroleAttribute) ?? ""
        if subrole.hasPrefix("AXNotificationCenter") { items.append(element) }
        for child in Self.elements(element, kAXChildrenAttribute) { collect(child, depth: depth + 1, into: &items, count: &count) }
    }

    private static func read(_ element: AXUIElement) -> SystemNotice? {
        guard let id = value(element, kAXIdentifierAttribute), !id.isEmpty else { return nil }
        var texts: [String: String] = [:]
        func gather(_ parent: AXUIElement, _ depth: Int) {
            for child in elements(parent, kAXChildrenAttribute) {
                if let key = value(child, kAXIdentifierAttribute), let text = value(child, kAXValueAttribute) {
                    texts[key] = text
                }
                if depth < 4 { gather(child, depth + 1) }
            }
        }
        gather(element, 0)
        let title = texts["title"] ?? "", body = texts["body"] ?? ""
        guard !title.isEmpty || !body.isEmpty else { return nil }
        let app = SystemNotice.appName(description: value(element, kAXDescriptionAttribute) ?? "", title: title.isEmpty ? body : title)
        let subrole = value(element, kAXSubroleAttribute) ?? ""
        return SystemNotice(id: id, app: app, title: title, subtitle: texts["subtitle"] ?? "", body: body,
                            isPersistent: subrole.contains("Alert"))
    }

    private func restore(_ window: AXUIElement) {
        if Self.origin(window).y < -1000 { move(window, to: 0) }
    }

    private func move(_ window: AXUIElement, to y: CGFloat) {
        var point = Self.origin(window)
        guard point.y != y else { return }
        point.y = y
        if let value = AXValueCreate(.cgPoint, &point) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
    }

    private static func origin(_ window: AXUIElement) -> CGPoint {
        var point = CGPoint.zero, raw: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &raw) == .success,
           let raw, CFGetTypeID(raw) == AXValueGetTypeID() {
            AXValueGetValue(raw as! AXValue, .cgPoint, &point)
        }
        return point
    }

    private static func windows(_ app: AXUIElement) -> [AXUIElement] { elements(app, kAXWindowsAttribute) }

    private static func value(_ element: AXUIElement, _ name: String) -> String? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &raw) == .success else { return nil }
        return raw as? String
    }

    private static func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &raw) == .success else { return [] }
        return raw as? [AXUIElement] ?? []
    }
}

/// Tìm app theo tên hiển thị, vì banner không cho biết bundle id.
@MainActor
enum AppLookup {
    private static var cache: [String: URL] = [:]

    static func url(named name: String) -> URL? {
        if let url = cache[name] { return url }
        let url = NSWorkspace.shared.runningApplications.first { $0.localizedName == name }?.bundleURL ?? installed(name)
        if let url { cache[name] = url }
        return url
    }

    private static func installed(_ name: String) -> URL? {
        guard !name.contains("/") else { return nil }
        let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                       "/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        return folders.map { URL(filePath: "\($0)/\(name).app") }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
