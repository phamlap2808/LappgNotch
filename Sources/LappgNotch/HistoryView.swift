// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import LappgCore
import SwiftUI

/// Các tab ở đầu bảng.
struct DashboardTabs: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            tab(.overview, tr("Tổng quan", "Overview"), "gauge.with.dots.needle.50percent")
            tab(.history, tr("Thông báo", "Notifications"), "bell.fill", badge: model.history.unreadCount)
            tab(.network, tr("Mạng", "Network"), "network")
            Spacer()
            if model.tab == .history, !model.history.entries.isEmpty {
                Button(tr("Xoá hết", "Clear all")) { model.clearHistory() }
                    .buttonStyle(.plain).foregroundStyle(.secondary).padding(.trailing, 6)
            }
        }
        .font(.system(size: 12, weight: .semibold))
    }

    private func tab(_ tab: DashboardTab, _ title: String, _ symbol: String, badge: Int = 0) -> some View {
        let isSelected = model.tab == tab
        return Button { model.tab = tab } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10, weight: .bold))
                Text(title)
                if badge > 0 {
                    Text("\(badge)").font(.system(size: 10, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 16)
                        .background(.red, in: .capsule)
                        .accessibilityLabel(tr("\(badge) chưa đọc", "\(badge) unread"))
                }
            }
            .foregroundStyle(isSelected ? .primary : .secondary)
            .padding(.horizontal, 11).frame(height: 26)
            .background(.primary.opacity(isSelected ? 0.16 : 0), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct HistoryView: View {
    let model: AppModel

    var body: some View {
        Group {
            if model.history.entries.isEmpty { empty } else { list }
        }
        .frame(height: 300)
        .onAppear { model.markHistoryRead() }
        .onChange(of: model.history.unreadCount) { model.markHistoryRead() }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "bell.slash").font(.system(size: 24))
            Text(tr("Chưa có thông báo nào", "No notifications yet")).font(.system(size: 13, weight: .semibold))
            if !model.replacesSystemNotifications {
                Text(tr("Bật “Thay thông báo của macOS” trong Cài đặt để thấy cả thông báo của app khác.", "Turn on “Replace macOS notifications” in Settings to see other apps here too."))
                    .font(.system(size: 12)).multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: 320, maxHeight: .infinity)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(model.history.entries) { entry in
                    HistoryRow(entry: entry) { model.open(entry) } remove: { model.removeFromHistory(entry.id) }
                }
            }
        }
        .scrollIndicators(.never)
        .clipShape(.rect(cornerRadius: 14))
    }
}

private struct HistoryRow: View {
    let entry: NoticeHistory.Entry
    let open: () -> Void
    let remove: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 12) {
                icon.frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(source).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(Format.moment(entry.date)).font(.system(size: 11, design: .rounded)).monospacedDigit()
                            .foregroundStyle(.secondary).opacity(isHovering ? 0 : 1)
                    }
                    Text(title).font(.system(size: 13, weight: .semibold))
                    if !subtitle.isEmpty { Text(subtitle).font(.system(size: 12, weight: .medium)) }
                    if !message.isEmpty {
                        Text(message).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.75)).lineLimit(8)
                    }
                }
                .multilineTextAlignment(.leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(isHovering ? 0.14 : 0.07), in: .rect(cornerRadius: 14))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if isHovering {
                Button(action: remove) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 24, height: 24).contentShape(.rect)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).padding(4)
                .help(tr("Xoá khỏi lịch sử", "Remove from history")).accessibilityLabel(tr("Xoá khỏi lịch sử", "Remove from history"))
            }
        }
        .onHover { isHovering = $0 }
    }

    @ViewBuilder private var icon: some View {
        switch entry.source {
        case let .agent(alert):
            Image(systemName: alert.icon.name).font(.system(size: 14, weight: .bold)).foregroundStyle(alert.icon.color)
                .frame(width: 32, height: 32).background(alert.icon.color.opacity(0.22), in: .circle)
        case let .app(notice): AppIcon(name: notice.app)
        }
    }

    private var source: String {
        switch entry.source {
        case let .agent(alert): [alert.agent.name, alert.project, alert.host].compactMap(\.self).joined(separator: " · ")
        case let .app(notice): notice.app
        }
    }

    private var title: String {
        switch entry.source {
        case let .agent(alert): alert.title + (alert.turnDuration.map { tr(" sau \(Format.duration($0))", " · \(Format.duration($0))") } ?? "")
        case let .app(notice): notice.title.isEmpty ? notice.app : notice.title
        }
    }

    private var subtitle: String { if case let .app(notice) = entry.source { notice.subtitle } else { "" } }

    private var message: String {
        switch entry.source {
        case let .agent(alert): alert.message
        case let .app(notice): notice.body
        }
    }
}

struct AppIcon: View {
    let name: String

    var body: some View {
        if let url = AppLookup.url(named: name) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        } else {
            Image(systemName: "bell.fill").font(.system(size: 14, weight: .bold))
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(.primary.opacity(0.14), in: .circle)
        }
    }
}

extension ClaudeAlert {
    var icon: (name: String, color: Color) {
        switch kind {
        case .needsInput: ("hand.raised.fill", .orange)
        case .done: ("checkmark", .green)
        case .failed: ("exclamationmark.triangle.fill", .red)
        case .taskCompleted: ("checklist.checked", agent.color)
        case .info: ("info", .secondary)
        }
    }
}
