// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import LappgCore
import SwiftUI

struct CompactLeadingView: View {
    let model: AppModel

    var body: some View {
        Group {
            if let hud = model.hud {
                Image(systemName: hud.symbol)
                    .foregroundStyle(hud.color)
                    .frame(width: 22)
                    .accessibilityLabel(hud.label)
            } else {
                HStack(spacing: 6) {
                    MiniMeters(snapshot: model.snapshot)
                    Text(Format.percent(model.snapshot.cpu)).monospacedDigit()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("CPU \(Format.percent(model.snapshot.cpu))")
            }
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .environment(\.colorScheme, .dark)
    }
}

/// Pin, kèm trạng thái Claude hoặc Hermes khi có phiên đang hoạt động. Máy không có pin thì hiện RAM khi rảnh.
struct CompactTrailingView: View {
    let model: AppModel

    var body: some View {
        Group {
            if let hud = model.hud {
                HStack(spacing: 6) {
                    if hud.showsBar { LevelBar(level: hud.level, color: hud.color).frame(width: 52) }
                    Text(Format.percent(hud.level)).monospacedDigit().foregroundStyle(hud.color)
                        .frame(width: 36, alignment: .trailing) // vừa "100%", để mép notch không giật
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Format.percent(hud.level))
            } else if let session = model.sessions.first, session.state != .idle {
                HStack(spacing: 8) {
                    sessionStatus(session)
                    if let battery = model.snapshot.battery { batteryGlyph(battery) }
                }
            } else if let battery = model.snapshot.battery {
                batteryGlyph(battery)
            } else {
                Text(Format.percent(model.snapshot.memory?.fraction)).monospacedDigit()
                    .foregroundStyle(Metric.memory.color)
                    .accessibilityLabel("RAM \(Format.percent(model.snapshot.memory?.fraction))")
            }
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .environment(\.colorScheme, .dark)
    }

    private func sessionStatus(_ session: ClaudeSession) -> some View {
        HStack(spacing: 4) {
            StateGlyph(state: session.state, agent: session.agent, size: 11)
            if !session.tasks.isEmpty {
                Text("\(session.completedTaskCount)/\(session.tasks.count)").monospacedDigit()
            } else if activeCount > 1 {
                Text("\(activeCount)").monospacedDigit()
            }
        }
        .foregroundStyle(session.color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(session.agent.name), \(session.project): \(session.state.label)")
    }

    private func batteryGlyph(_ battery: BatteryStatus) -> some View {
        BatteryGlyph(battery: battery)
            .accessibilityElement()
            .accessibilityLabel("Pin \(Format.percent(battery.fraction))")
    }

    private var activeCount: Int {
        model.sessions.count { $0.state == .working || $0.isWaiting }
    }
}
