// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import AppKit
import Combine
import DynamicNotchKit
import LappgCore
import SwiftUI

/// Quyết định notch đang ẩn, thu gọn hay mở rộng, và áp dụng tuần tự từng chuyển động.
@MainActor
final class NotchController {
    private enum Presentation { case hidden, compact, expanded }

    private let model: AppModel
    private let notch: DynamicNotch<ExpandedView, CompactLeadingView, CompactTrailingView>
    private var applied = Presentation.hidden
    private var isHovering = false
    private var transition: Task<Void, Never>?
    private var hoverDelay: Task<Void, Never>?
    private var alertTimer: Task<Void, Never>?
    private var timedAlert: AnyHashable?
    private var needsRebuild = false
    private var subscriptions: Set<AnyCancellable> = []
    private var dragDetector: FileDragDetector?

    init(model: AppModel) {
        self.model = model
        // Không dùng .keepVisible: lớp này tự giữ notch mở khi có chuột.
        notch = DynamicNotch(hoverBehavior: [.increaseShadow]) {
            ExpandedView(model: model)
        } compactLeading: {
            CompactLeadingView(model: model)
        } compactTrailing: {
            CompactTrailingView(model: model)
        }
        // Bỏ bước ẩn trung gian để rê chuột vào là bảng mở liền mạch.
        notch.transitionConfiguration = .init(skipIntermediateHides: true)

        notch.$isHovering.removeDuplicates().dropFirst()
            .sink { [weak self] hovering in self?.hoverChanged(hovering) }
            .store(in: &subscriptions)

        // DynamicNotchKit dựng lại cửa sổ trên màn hình đầu tiên khi cấu hình màn hình đổi;
        // đợi nó xong rồi đưa notch về đúng màn hình.
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .debounce(for: .seconds(0.5), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.needsRebuild = true
                self?.reconcile()
            }
            .store(in: &subscriptions)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reconcile() }
            .store(in: &subscriptions)

        dragDetector = FileDragDetector(screen: { Self.preferredScreen }) { [weak model] isNear in
            guard let model else { return }
            model.isDraggingFile = isNear && model.usesShelf
        }

        observeModel()
    }

    private func observeModel() {
        withObservationTracking {
            _ = (
                model.isPinned, model.alwaysShowCompact, model.alerts, model.notices, model.hud,
                model.isDraggingFile, model.hidesInFullScreen
            )
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.observeModel() } }
        }
        updateAlertTimer()
        reconcile()
    }

    private func hoverChanged(_ hovering: Bool) {
        hoverDelay?.cancel()
        hoverDelay = Task { [weak self] in
            // Độ trễ lọc bỏ lúc chuột chỉ lướt qua, và lúc khung đổi kích thước dưới con trỏ.
            try? await Task.sleep(for: .milliseconds(hovering ? 120 : 300))
            guard !Task.isCancelled, let self else { return }
            isHovering = hovering
            timedAlert = nil // rời chuột thì đếm lại từ đầu
            updateAlertTimer()
            reconcile()
        }
    }

    private func updateAlertTimer() {
        let current: (id: AnyHashable, seconds: Double, dismiss: @MainActor (AppModel) -> Void)? =
            if let alert = model.currentAlert {
                (alert.id, seconds(for: alert), { $0.dismiss(alert.id) })
            } else if let notice = model.notices.current {
                // Còn cái khác đang chờ thì lướt nhanh hơn.
                (notice.id, notice.isPersistent ? 12 : model.notices.items.count > 1 ? 3 : 5, { $0.dismissNotice(notice.id) })
            } else { nil }
        guard let (id, seconds, dismiss) = current, !isHovering else {
            alertTimer?.cancel()
            timedAlert = nil
            return
        }
        guard timedAlert != id else { return }
        timedAlert = id
        alertTimer?.cancel()
        alertTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            dismiss(model)
        }
    }

    private func seconds(for alert: ClaudeAlert) -> Double {
        switch alert.kind {
        case .needsInput: 12
        case .failed: 10
        case .done, .info: 6
        case .taskCompleted: 4
        }
    }

    private var desired: Presentation {
        if desiredPanel != nil { return .expanded }
        if model.hud != nil { return .compact }
        guard model.alwaysShowCompact else { return .hidden }
        // Thông báo và HUD vẫn hiện khi toàn màn hình; chỉ phần thường trực là ẩn.
        return model.hidesInFullScreen && Self.preferredScreen?.isShowingFullScreenSpace == true ? .hidden : .compact
    }

    private var desiredPanel: Panel? {
        if model.isDraggingFile { return .dashboard }
        if let alert = model.currentAlert { return .alert(alert) }
        if let notice = model.notices.current { return .notice(notice) }
        if model.isPinned || isHovering { return .dashboard }
        if model.hud != nil, Self.preferredScreen?.hasPhysicalNotch == false { return .hud }
        return nil
    }

    /// Mỗi lúc chỉ một chuyển động chạy; xong thì xét lại trạng thái mong muốn.
    private func reconcile() {
        if let panel = desiredPanel, panel != model.panel { model.panel = panel }
        guard transition == nil else { return }
        transition = Task { [weak self] in
            while let self, needsRebuild || applied != desired {
                if needsRebuild {
                    needsRebuild = false
                    await notch.hide()
                    applied = .hidden
                    continue
                }
                let target = desired
                let screen = Self.preferredScreen
                model.isOnNotch = screen?.hasPhysicalNotch ?? false
                model.notchSize = screen?.physicalNotchSize ?? .zero
                if let screen {
                    switch target {
                    case .expanded: await notch.expand(on: screen)
                    case .compact: await notch.compact(on: screen) // khung nổi: thư viện tự ẩn
                    case .hidden: await notch.hide()
                    }
                }
                applied = target
                if target != .expanded {
                    // Lần mở sau lại bắt đầu từ tổng quan.
                    model.tab = .overview
                    model.networkTools.showsWiFiList = false
                }
            }
            self?.transition = nil
        }
    }

    private static var preferredScreen: NSScreen? {
        NSScreen.screens.first(where: \.hasPhysicalNotch) ?? NSScreen.screens.first
    }
}

private extension NSScreen {
    var hasPhysicalNotch: Bool { auxiliaryTopLeftArea != nil && auxiliaryTopRightArea != nil }

    var physicalNotchSize: CGSize {
        guard let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea else { return .zero }
        return CGSize(width: frame.width - left.width - right.width, height: safeAreaInsets.top)
    }
}
