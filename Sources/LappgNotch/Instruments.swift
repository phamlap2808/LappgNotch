// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import LappgCore
import SwiftUI

/// Mỗi chỉ số giữ một màu ở mọi nơi: vạch thu gọn, cột lịch sử, con số.
enum Metric {
    case cpu, gpu, memory

    var color: Color {
        switch self {
        case .cpu: Color(red: 0.36, green: 0.80, blue: 0.98)
        case .gpu: Color(red: 0.62, green: 0.90, blue: 0.45)
        case .memory: Color(red: 1.00, green: 0.77, blue: 0.33)
        }
    }

    /// Mức coi là quá tải. macOS chủ động dùng nhiều RAM nên ngưỡng RAM cao hơn.
    private var critical: Double { self == .memory ? 0.95 : 0.9 }

    func color(for value: Double?) -> Color { (value ?? 0) >= critical ? .red : color }
}

/// Lịch sử dạng cột. Chỗ chưa có dữ liệu là chấm mờ, nên lúc mới mở app vẫn cân đối.
struct HistoryBars: View {
    static let capacity = 24
    let values: [Double]
    let color: (Double?) -> Color

    var body: some View {
        Canvas { context, size in
            let gap: CGFloat = 2
            let width = (size.width - gap * CGFloat(Self.capacity - 1)) / CGFloat(Self.capacity)
            let missing = Self.capacity - values.count
            for index in 0 ..< Self.capacity {
                let value = index < missing ? nil : values[index - missing]
                let height = max(width, size.height * (value ?? 0))
                let bar = Path(
                    roundedRect: CGRect(x: CGFloat(index) * (width + gap), y: size.height - height, width: width, height: height),
                    cornerRadius: width / 2
                )
                // Cột càng cũ càng mờ, mắt tự dồn về hiện tại.
                let age = 0.3 + 0.7 * Double(index) / Double(Self.capacity - 1)
                context.fill(bar, with: .color(value == nil ? .primary.opacity(0.14) : color(value).opacity(age)))
            }
        }
        .accessibilityHidden(true)
    }
}

struct MetricColumn: View {
    let title: String
    let metric: Metric
    let value: Double?
    var note: String?
    let history: [Double]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(value.map { "\(Int(($0 * 100).rounded()))" } ?? "–")
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .contentTransition(.numericText())
                    .animation(.smooth(duration: 0.3), value: value)
                if value != nil {
                    Text("%").font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if let note {
                    Text(note).font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary).padding(.trailing, 5)
                }
                Text(title).font(.system(size: 11, weight: .bold)).foregroundStyle(metric.color)
            }
            .monospacedDigit()
            .lineLimit(1)
            HistoryBars(values: history, color: metric.color(for:)).frame(height: 26)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Ba vạch CPU, GPU, RAM cho dạng thu gọn.
struct MiniMeters: View {
    let snapshot: SystemSnapshot

    var body: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            meter(.cpu, snapshot.cpu)
            meter(.gpu, snapshot.gpu)
            meter(.memory, snapshot.memory?.fraction)
        }
        .animation(.smooth(duration: 0.4), value: snapshot)
    }

    private func meter(_ metric: Metric, _ value: Double?) -> some View {
        Capsule().fill(metric.color.opacity(0.25))
            .frame(width: 4, height: 14)
            .overlay(alignment: .bottom) {
                Capsule().fill(metric.color(for: value)).frame(height: max(4, 14 * (value ?? 0)))
            }
    }
}

/// Biểu tượng trạng thái phiên.
struct StateGlyph: View {
    let state: ClaudeSession.State
    let agent: Agent
    let size: CGFloat

    /// Đổi ký tự vài lần mỗi giây thay vì chạy hoạt ảnh liên tục: hoạt ảnh trong cửa sổ có
    /// mặt nạ và bóng đổ buộc vẽ lại cả khung, tốn CPU suốt lúc trợ lý làm việc.
    private var frames: [String] {
        agent == .claude ? ["·", "✢", "✳", "✻", "✽", "✻", "✳", "✢"] : ["◐", "◓", "◑", "◒"]
    }

    var body: some View {
        Group {
            switch state {
            case .working:
                TimelineView(.periodic(from: .now, by: 0.3)) { timeline in
                    let tick = Int(timeline.date.timeIntervalSinceReferenceDate / 0.3)
                    Text(frames[tick % frames.count]).font(.system(size: size * 1.25, weight: .bold))
                }
            case .idle:
                Text(agent == .claude ? "✻" : "●").font(.system(size: size * 1.25, weight: .bold))
            case .waiting: symbol("hand.raised.fill")
            case .done: symbol("checkmark")
            case .failed: symbol("exclamationmark.triangle.fill")
            }
        }
        .foregroundStyle(state.color(for: agent))
        .frame(width: size * 1.4, height: size * 1.4)
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: size, weight: .bold))
    }
}

/// Mỗi task một đoạn, đoạn đã xong thì sáng.
struct TaskBar: View {
    let done: Int
    let total: Int
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            if total <= 16 {
                ForEach(0 ..< total, id: \.self) { index in
                    Capsule().fill(index < done ? AnyShapeStyle(color) : AnyShapeStyle(.primary.opacity(0.18)))
                }
            } else {
                LevelBar(level: Double(done) / Double(total), color: color)
            }
        }
        .frame(height: 4)
        .animation(.smooth, value: done)
        .accessibilityHidden(true)
    }
}

struct LevelBar: View {
    let level: Double
    var color: Color = .primary

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(.primary.opacity(0.22))
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: proxy.size.width * min(1, max(0, level)))
                }
        }
        .frame(height: 5)
        .animation(.smooth(duration: 0.15), value: level)
        .accessibilityHidden(true)
    }
}

/// Cục pin có số phần trăm bên trong. Chữ đổi màu đúng ở ranh giới phần tô để mức nào cũng đọc được.
struct BatteryGlyph: View {
    let battery: BatteryStatus
    @Environment(\.colorScheme) private var colorScheme

    private static let size = CGSize(width: 32, height: 15)

    private var fill: Color {
        if battery.isPluggedIn { return .green }
        return battery.fraction <= 0.2 ? .red : .primary
    }

    private var textOnFill: Color {
        if battery.isPluggedIn { return .black }
        return battery.fraction <= 0.2 || colorScheme == .light ? .white : .black
    }

    private var label: some View {
        HStack(spacing: 0.5) {
            Text("\(Int((battery.fraction * 100).rounded()))").monospacedDigit()
            if battery.isPluggedIn { Image(systemName: "bolt.fill").font(.system(size: 7, weight: .black)) }
        }
        .font(.system(size: 10.5, weight: .bold, design: .rounded))
        .fixedSize()
        .frame(width: Self.size.width, height: Self.size.height)
    }

    var body: some View {
        let level = Self.size.width * min(1, max(0, battery.fraction))
        HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                Rectangle().fill(.primary.opacity(0.28))
                label.foregroundStyle(.primary)
                Rectangle().fill(fill).frame(width: level)
                label.foregroundStyle(textOnFill)
                    .mask(alignment: .leading) { Rectangle().frame(width: level) }
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .clipShape(.rect(cornerRadius: 4.5, style: .continuous))
            Capsule().fill(.primary.opacity(0.4)).frame(width: 1.5, height: 5)
        }
    }
}

extension View {
    /// Nền có sắc màu, đậm ở góc trái trên rồi tan dần.
    func tintedCard(_ color: Color, strength: Double = 0.26) -> some View {
        background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(
                    colors: [color.opacity(strength), color.opacity(strength * 0.3)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
        }
    }
}
