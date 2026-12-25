// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

// Cách nhận biết kéo tệp tham khảo DragDetector của boring.notch (GPL-3.0).

import AppKit

/// Báo khi người dùng kéo tệp từ app khác tới gần notch, để mở bảng trước khi thả.
@MainActor
final class FileDragDetector {
    private let screen: () -> NSScreen?
    private let onChange: (Bool) -> Void
    private var monitors: [Any] = []
    private var pasteboardCount = 0
    private var isNear = false

    init(screen: @escaping () -> NSScreen?, onChange: @escaping (Bool) -> Void) {
        self.screen = screen
        self.onChange = onChange
        pasteboardCount = NSPasteboard(name: .drag).changeCount
        // Theo dõi chuột toàn cục không cần quyền (chỉ bàn phím mới cần).
        let handlers: [(NSEvent.EventTypeMask, () -> Void)] = [
            (.leftMouseDown, { [weak self] in self?.began() }),
            (.leftMouseDragged, { [weak self] in self?.moved() }),
            (.leftMouseUp, { [weak self] in self?.ended() }),
        ]
        monitors = handlers.compactMap { mask, handler in
            NSEvent.addGlobalMonitorForEvents(matching: mask) { _ in MainActor.assumeIsolated { handler() } }
        }
    }

    private func began() { pasteboardCount = NSPasteboard(name: .drag).changeCount }

    private func moved() {
        guard let frame = screen()?.frame else { return }
        let mouse = NSEvent.mouseLocation
        // Mở khi vào gần notch; đã mở thì giữ trong cả vùng bảng.
        let size = isNear ? CGSize(width: 560, height: 560) : CGSize(width: 340, height: 60)
        let region = CGRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height + 1)
        guard region.contains(mouse) else { return update(false) }
        guard !isNear else { return }
        // Chỉ đọc pasteboard khi chuột đã ở gần. Số đếm không đổi nghĩa là đang kéo thứ khác (cửa sổ, vùng chọn).
        let pasteboard = NSPasteboard(name: .drag)
        if pasteboard.changeCount != pasteboardCount, pasteboard.types?.contains(.fileURL) == true { update(true) }
    }

    private func ended() {
        // Chờ thao tác thả hoàn tất trước khi bảng có thể đóng.
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            update(false)
        }
    }

    private func update(_ value: Bool) {
        guard value != isNear else { return }
        isNear = value
        onChange(value)
    }
}
