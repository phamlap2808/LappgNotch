// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import LappgCore
import SwiftUI

struct ExpandedView: View {
    let model: AppModel

    var body: some View {
        if model.isOnNotch {
            content.environment(\.colorScheme, .dark)
        } else {
            content
        }
    }

    private var content: some View {
        VStack(spacing: 14) {
            if !model.isOnNotch, model.panel == .dashboard { StatusStrip(model: model, gap: nil) }
            if let hud = model.hud { HUDRow(hud: hud) }
            switch model.panel {
            case let .alert(alert):
                let session = model.sessions.first { $0.id == alert.sessionID }
                AlertView(alert: alert, session: session) {
                    model.open(alert.origin)
                    model.dismiss(alert.id)
                } dismiss: {
                    model.dismiss(alert.id)
                }
            case let .notice(notice):
                NoticeView(notice: notice) { model.open(notice) } dismiss: { model.dismissNotice(notice.id) }
            case .dashboard: DashboardView(model: model)
            case .hud: EmptyView()
            }
        }
        // Khung nổi trượt đi sau khi HUD hết: giữ bề rộng để nó không co rúm lại.
        .frame(minWidth: 240)
        .overlay(alignment: .top) {
            // Hai bên notch vật lý là chỗ trống; DynamicNotchKit đặt nội dung bên dưới nó.
            if model.isOnNotch, model.panel == .dashboard {
                StatusStrip(model: model, gap: model.notchSize.width)
                    .frame(height: model.notchSize.height)
                    .offset(y: -model.notchSize.height)
            }
        }
    }
}

// MARK: - Bảng

private struct DashboardView: View {
    let model: AppModel

    private var track: NowPlaying? { model.showsMusic ? model.music.nowPlaying : nil }
    private var showsShelf: Bool { model.usesShelf && (model.isDraggingFile || !model.shelf.items.isEmpty) }

    var body: some View {
        VStack(spacing: 16) {
            DashboardTabs(model: model)
            switch model.isDraggingFile ? .overview : model.tab {
            case .overview: overview
            case .history: HistoryView(model: model)
            case .network: NetworkView(model: model)
            }
        }
        .padding(.top, 6)
        .frame(width: 500)
    }

    private var overview: some View {
        VStack(spacing: 16) {
            ClaudeSection(model: model, limit: track != nil || showsShelf ? 3 : 4)
            metrics
            if track != nil || showsShelf {
                HStack(spacing: 10) {
                    if let track { MusicCard(track: track, music: model.music) }
                    if showsShelf { ShelfView(model: model) }
                }
                .frame(height: 64)
            }
        }
    }

    private var metrics: some View {
        HStack(spacing: 22) {
            MetricColumn(title: "CPU", metric: .cpu, value: model.snapshot.cpu, history: model.cpuHistory)
            MetricColumn(title: "GPU", metric: .gpu, value: model.snapshot.gpu, history: model.gpuHistory)
            MetricColumn(
                title: "RAM", metric: .memory, value: model.snapshot.memory?.fraction,
                note: model.snapshot.memory.map { "\(Format.gigabytes($0.usedBytes)) GB" },
                history: model.memoryHistory
            )
        }
        .padding(.horizontal, 6)
    }
}

/// Mạng ở bên trái notch; Focus và pin ở bên phải.
private struct StatusStrip: View {
    let model: AppModel
    /// Bề rộng notch cần chừa ra; nil khi không có notch.
    let gap: CGFloat?

    var body: some View {
        HStack(spacing: 0) {
            network.frame(maxWidth: .infinity, alignment: .leading)
            if let gap { Color.clear.frame(width: gap) }
            HStack(spacing: 10) {
                focus
                battery
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 6)
    }

    private var network: some View {
        Button { model.tab = .network } label: {
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    Image(systemName: model.network.symbol)
                    if !model.network.vpns.isEmpty { Image(systemName: "lock.fill").font(.system(size: 8, weight: .bold)) }
                }
                .foregroundStyle(model.network.hasProblem ? model.network.color : .secondary)
                if let problem = model.network.problem {
                    Text(problem).foregroundStyle(model.network.color)
                } else {
                    rate("arrow.down", model.snapshot.network?.downBytesPerSecond)
                    rate("arrow.up", model.snapshot.network?.upBytesPerSecond)
                }
            }
            .minimumScaleFactor(0.8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(tr("Xem chi tiết mạng", "Show network details"))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(tr("Mạng: \(model.network.link?.kind.label ?? "không có"), \(model.network.summary)", "Network: \(model.network.link?.kind.label ?? "none"), \(model.network.summary)"))
    }

    private func rate(_ symbol: String, _ value: Double?) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
            Text(Format.rate(value))
        }
    }

    private var focus: some View {
        let (symbol, name, help): (String, String?, String) = switch model.focus {
        case .off: ("moon", nil, tr("Focus đang tắt", "Focus is off"))
        case let .on(name, symbol): (symbol ?? "moon.fill", name, "Focus: \(name)")
        case .needsPermission: ("moon.zzz", "?", tr("Focus: cần cấp quyền trong Cài đặt", "Focus: needs permission, see Settings"))
        case .unavailable: ("moon.zzz", "?", tr("Không đọc được Focus", "Focus could not be read"))
        }
        let isOn = if case .on = model.focus { true } else { false }
        return HStack(spacing: 3) {
            Image(systemName: symbol)
            if let name { Text(name).truncationMode(.tail) }
        }
        .foregroundStyle(isOn ? AnyShapeStyle(Color(red: 0.62, green: 0.60, blue: 1.0)) : AnyShapeStyle(.secondary))
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(help)
    }

    @ViewBuilder private var battery: some View {
        if let battery = model.snapshot.battery {
            BatteryGlyph(battery: battery)
                .fixedSize()
                .help(batteryDetail(battery))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(tr("Pin \(Format.percent(battery.fraction)), \(batteryDetail(battery))", "Battery \(Format.percent(battery.fraction)), \(batteryDetail(battery))"))
        }
    }

    private func batteryDetail(_ battery: BatteryStatus) -> String {
        let time = battery.minutesRemaining.map(Format.minutes)
        if battery.isCharging { return time.map { tr("đầy sau \($0)", "full in \($0)") } ?? tr("đang sạc", "charging") }
        if battery.isPluggedIn { return tr("đang cắm điện", "plugged in") }
        return time.map { tr("còn \($0)", "\($0) left") } ?? tr("đang dùng pin", "on battery")
    }
}

// MARK: - Claude

private struct ClaudeSection: View {
    let model: AppModel
    let limit: Int

    private var idleText: String {
        switch (model.isHookInstalled, model.isHermesConnected) {
        case (true, true): tr("Claude và Hermes đang rảnh", "Claude and Hermes are idle")
        case (true, false): tr("Claude đang rảnh", "Claude is idle")
        case (false, true): tr("Hermes đang rảnh", "Hermes is idle")
        case (false, false): tr("Chưa kết nối Claude Code hay Hermes. Mở Cài đặt từ thanh menu.", "Claude Code and Hermes are not connected. Open Settings from the menu bar.")
        }
    }

    var body: some View {
        if let first = model.sessions.first {
            VStack(spacing: 10) {
                OpenSessionButton(session: first, model: model) { SessionCard(session: first) }
                ForEach(model.sessions.dropFirst().prefix(limit - 1)) { session in
                    OpenSessionButton(session: session, model: model) { SessionRow(session: session) }
                }
                if model.sessions.count > limit {
                    Text(tr("và \(model.sessions.count - limit) phiên khác", "and \(model.sessions.count - limit) more"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        } else {
            HStack(spacing: 10) {
                StateGlyph(state: .idle, agent: model.isHookInstalled || !model.isHermesConnected ? .claude : .hermes, size: 14)
                Text(idleText)
                    .font(.system(size: 13, weight: .medium))
                Spacer()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .frame(height: 48)
            .tintedCard(.claude, strength: 0.16)
        }
    }
}

private struct OpenSessionButton<Content: View>: View {
    let session: ClaudeSession
    let model: AppModel
    @ViewBuilder let content: Content
    @State private var isHovering = false

    var body: some View {
        if session.origin == nil {
            content // phiên có từ trước khi hook được cập nhật: chưa biết mở ở đâu
        } else {
            Button { model.open(session.origin) } label: { content.contentShape(.rect) }
                .buttonStyle(.plain)
                .brightness(isHovering ? 0.08 : 0)
                .onHover { isHovering = $0 }
                .help(session.origin?.conversationURL == nil ? tr("Mở app đang chạy phiên này", "Open the app running this session") : tr("Mở cuộc trò chuyện", "Open the conversation"))
        }
    }
}

private struct SessionCard: View {
    let session: ClaudeSession

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            StateGlyph(state: session.state, agent: session.agent, size: 18)
                .frame(width: 38, height: 38)
                .background(session.color.opacity(0.2), in: .circle)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(session.project).font(.system(size: 15, weight: .semibold))
                    SessionBadges(session: session)
                    if let title = session.title {
                        Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    SessionStatus(session: session)
                }
                .lineLimit(1)
                if let detail = session.detail, !detail.isEmpty {
                    Text(detail).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.75)).lineLimit(2)
                }
                if !session.tasks.isEmpty {
                    HStack(spacing: 8) {
                        TaskBar(done: session.completedTaskCount, total: session.tasks.count, color: session.color)
                        Text("\(session.completedTaskCount)/\(session.tasks.count)")
                            .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                }
            }
            .frame(minHeight: 38)
        }
        .padding(14)
        .tintedCard(session.color)
        .animation(.smooth, value: session.state)
        .accessibilityElement(children: .combine)
    }
}

/// Nhãn cho phiên Hermes và phiên trên máy khác; Claude ở máy này là mặc định nên không cần nhãn.
private struct SessionBadges: View {
    let session: ClaudeSession

    var body: some View {
        if session.agent == .hermes { badge(Text(session.agent.name), session.agent.color) }
        if let host = session.host { badge(Text("\(Image(systemName: "server.rack")) \(host)"), .teal) }
    }

    private func badge(_ text: Text, _ color: Color) -> some View {
        text
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(color.opacity(0.2), in: .capsule)
            .frame(maxWidth: 130)
            .fixedSize()
    }
}

private struct SessionRow: View {
    let session: ClaudeSession

    var body: some View {
        HStack(spacing: 8) {
            StateGlyph(state: session.state, agent: session.agent, size: 11).frame(width: 38).padding(.trailing, 4) // thẳng lề với thẻ phía trên
            Text(session.project).font(.system(size: 12, weight: .semibold)).layoutPriority(1)
            SessionBadges(session: session)
            Text(session.detail ?? session.title ?? "").font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if !session.tasks.isEmpty {
                Text("\(session.completedTaskCount)/\(session.tasks.count)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
            }
            SessionStatus(session: session)
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
    }
}

private struct SessionStatus: View {
    let session: ClaudeSession

    var body: some View {
        HStack(spacing: 5) {
            Text(session.state.label)
            if let start = session.turnStartedAt { Text(start, style: .timer).monospacedDigit() }
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .foregroundStyle(session.color)
        .fixedSize()
    }
}

// MARK: - Thông báo và HUD

private struct AlertView: View {
    let alert: ClaudeAlert
    let session: ClaudeSession?
    let open: () -> Void
    let dismiss: () -> Void

    private var icon: (name: String, color: Color) { alert.icon }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                Image(systemName: icon.name)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(icon.color)
                    .frame(width: 46, height: 46)
                    .background(icon.color.opacity(0.22), in: .circle)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(alert.title).font(.system(size: 15, weight: .semibold))
                        Spacer(minLength: 8)
                        Text(alert.turnDuration.map(Format.duration) ?? "")
                            .font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(icon.color)
                    }
                    (Text(alert.project + (alert.host.map { " · \($0)" } ?? "")).fontWeight(.semibold) + Text(alert.message.isEmpty ? "" : "  " + alert.message))
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.75))
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                    if alert.kind == .taskCompleted, let session, !session.tasks.isEmpty {
                        TaskBar(done: session.completedTaskCount, total: session.tasks.count, color: icon.color)
                            .padding(.top, 5)
                    }
                }
            }
            .padding(12)
            .frame(width: 400, alignment: .leading)
            .tintedCard(icon.color)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(alert.origin == nil ? tr("Đóng thông báo", "Dismiss") : tr("Mở cuộc trò chuyện", "Open the conversation"))
        .closable(dismiss)
    }
}

/// Thông báo của app khác. Thẻ trung tính để màu cam, tím vẫn là dấu riêng của Claude và Hermes.
private struct NoticeView: View {
    let notice: SystemNotice
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                AppIcon(name: notice.app).frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(notice.title.isEmpty ? notice.app : notice.title)
                            .font(.system(size: 15, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        if !notice.title.isEmpty, notice.title != notice.app {
                            Text(notice.app).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    if !notice.subtitle.isEmpty {
                        Text(notice.subtitle).font(.system(size: 12, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    if !notice.body.isEmpty {
                        Text(notice.body).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.75))
                            .lineLimit(6).multilineTextAlignment(.leading)
                    }
                }
            }
            .padding(12)
            .frame(width: 400, alignment: .leading)
            .tintedCard(.gray)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(tr("Mở \(notice.app)", "Open \(notice.app)"))
        .closable(dismiss)
    }
}

/// Nút × hiện khi rê chuột lên thông báo.
private struct Closable: ViewModifier {
    let dismiss: () -> Void
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content.overlay(alignment: .topTrailing) {
            if isHovering {
                Button(action: dismiss) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(Color(white: 0.25), in: .circle)
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .offset(x: 6, y: -6)
                .help(tr("Đóng thông báo", "Dismiss"))
                .accessibilityLabel(tr("Đóng thông báo", "Dismiss"))
            }
        }
        .onHover { isHovering = $0 }
        .padding(.top, 6)
    }
}

private extension View {
    func closable(_ dismiss: @escaping () -> Void) -> some View { modifier(Closable(dismiss: dismiss)) }
}

private struct HUDRow: View {
    let hud: HUDEvent

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: hud.symbol).frame(width: 20)
            Text(hud.label)
            if hud.showsBar { LevelBar(level: hud.level ?? 0, color: hud.color) } else { Spacer(minLength: 8) }
            if let level = hud.level {
                Text(Format.percent(level)).monospacedDigit().frame(width: 38, alignment: .trailing)
            }
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .foregroundStyle(hud.color)
        .padding(.horizontal, 6)
        .frame(minWidth: 240)
        .accessibilityElement(children: .combine)
    }
}
