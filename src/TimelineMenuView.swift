import SwiftUI

struct TimelineMenuView: View {
    let data: DailyTimelineData
    let startDate: Date
    let endDate: Date
    let isAutoStart: Bool
    let summary: DailyAnalysis
    let now: Date

    private static let activeColor = Color(red: 0.16, green: 0.44, blue: 0.98)
    private static let idleColor = Color(red: 0.30, green: 0.85, blue: 0.34)
    private func color(for result: BreakResult) -> Color {
        switch result {
        case .completed: return .teal
        case .skipped: return .pink
        case .deferred: return .orange
        case .natural: return .green
        case .interrupted: return .secondary
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            // Header + compact color-coded summary
            HStack(spacing: 6) {
                Text(L10n.isZh ? "今日" : "Today")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                HStack(spacing: 8) {
                    legendStat(color: Self.activeColor, text: (L10n.isZh ? "活跃 " : "Active ") + formatShortDuration(summary.active))
                    legendStat(color: Self.idleColor, text: (L10n.isZh ? "休息 " : "Idle ") + formatShortDuration(summary.idle))
                }
            }

            // Timeline progress bar with colored segments & slim break tag markers
            Canvas { context, size in
                let barHeight: CGFloat = 7
                let barY: CGFloat = 7
                let barRect = CGRect(x: 0, y: barY, width: size.width, height: barHeight)
                let trackPath = Path(roundedRect: barRect, cornerRadius: barHeight / 2)

                // Background track (remaining time of day)
                context.fill(trackPath, with: .color(.primary.opacity(0.09)))

                let totalSpan = max(1, endDate.timeIntervalSince(startDate))

                // Clipped colored activity segments
                context.drawLayer { layerCtx in
                    layerCtx.clip(to: trackPath)

                    for segment in data.segments {
                        let segStart = max(segment.start, startDate)
                        let segEnd = min(segment.end, endDate)
                        guard segEnd >= segStart else { continue }

                        let startFrac = CGFloat(segStart.timeIntervalSince(startDate) / totalSpan)
                        let endFrac = CGFloat(segEnd.timeIntervalSince(startDate) / totalSpan)
                        let x = startFrac * size.width
                        let w = max(1.5, (endFrac - startFrac) * size.width)
                        let rect = CGRect(x: x, y: barY, width: w, height: barHeight)

                        guard segment.kind != .paused else { continue }
                        let color = segment.kind == .active ? Self.activeColor : Self.idleColor
                        layerCtx.fill(Path(rect), with: .color(color))
                    }
                }

                // Subtle track border
                context.stroke(trackPath, with: .color(.primary.opacity(0.08)), lineWidth: 0.5)

                // Current time hairline indicator
                if now >= startDate && now <= endDate {
                    let nowFrac = CGFloat(now.timeIntervalSince(startDate) / totalSpan)
                    let nowX = min(max(1, nowFrac * size.width), size.width - 1)
                    let tickRect = CGRect(x: nowX - 0.75, y: barY - 2, width: 1.5, height: barHeight + 4)
                    context.fill(
                        Path(roundedRect: tickRect, cornerRadius: 0.75),
                        with: .color(.primary.opacity(0.45))
                    )
                }

                // Break markers: slim vertical tag + tiny top bookmark pointer
                let tagHalfWidth: CGFloat = 2.4
                for marker in data.breakMarkers where marker.result != .interrupted {
                    guard marker.timestamp >= startDate && marker.timestamp <= endDate else { continue }
                    let frac = CGFloat(marker.timestamp.timeIntervalSince(startDate) / totalSpan)
                    let cx = min(max(tagHalfWidth, frac * size.width), size.width - tagHalfWidth)

                    // Slim vertical hairline across the bar (minimal horizontal occlusion)
                    let stemBacking = CGRect(x: cx - 1.25, y: barY, width: 2.5, height: barHeight)
                    context.fill(Path(stemBacking), with: .color(.black.opacity(0.28)))

                    let stemRect = CGRect(x: cx - 0.75, y: barY - 1, width: 1.5, height: barHeight + 2)
                    context.fill(
                        Path(roundedRect: stemRect, cornerRadius: 0.75),
                        with: .color(color(for: marker.result))
                    )

                    // Compact downward bookmark triangle above the bar
                    var flag = Path()
                    flag.move(to: CGPoint(x: cx - tagHalfWidth, y: 1.0))
                    flag.addLine(to: CGPoint(x: cx + tagHalfWidth, y: 1.0))
                    flag.addLine(to: CGPoint(x: cx, y: 5.5))
                    flag.closeSubpath()

                    context.fill(flag, with: .color(color(for: marker.result)))
                }
            }
            .frame(height: 16)

            // Time axis labels
            HStack {
                Text(startAxisLabel)
                Spacer()
                Text(formatAxisTime(midDate))
                Spacer()
                Text(endAxisLabel)
            }
            .font(.system(size: 10, weight: .regular).monospacedDigit())
            .foregroundStyle(.secondary.opacity(0.85))
            HStack {
                Text(L10n.isZh ? "连续用眼" : "Use (est.)")
                Spacer()
                Text((L10n.isZh ? "当前 " : "Now ") + formatShortDuration(summary.current))
                Text((L10n.isZh ? "最长 " : "Max ") + formatShortDuration(summary.longest))
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            HStack(spacing: 0) {
                ForEach(BreakResult.visible, id: \.self) { result in
                    if result != .completed { Spacer(minLength: 3) }
                    HStack(spacing: 3) {
                        Circle().fill(color(for: result)).frame(width: 5, height: 5)
                        Text(result.label).foregroundStyle(.secondary)
                        Text(String(summary.counts[result, default: 0])).fontWeight(.semibold)
                    }
                }
            }
            .font(.system(size: 11).monospacedDigit())
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(width: 236)
    }

    private func legendStat(color: Color, text: String) -> some View {
        HStack(spacing: 3) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var midDate: Date {
        startDate.addingTimeInterval(endDate.timeIntervalSince(startDate) / 2)
    }

    private var startAxisLabel: String {
        let base = formatAxisTime(startDate)
        return isAutoStart ? "\(base) \(L10n.timelineAutoBadge)" : base
    }

    private var endAxisLabel: String {
        let startOfDay = Calendar.current.startOfDay(for: now)
        let nextMidnight = startOfDay.addingTimeInterval(24 * 3600)
        if abs(endDate.timeIntervalSince(nextMidnight)) < 60 {
            return "24:00"
        }
        return formatAxisTime(endDate)
    }

    private func formatAxisTime(_ date: Date) -> String {
        Self.timeFormatter.string(from: date)
    }

    private func formatShortDuration(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "\(Int(seconds))s" }
        let totalMinutes = Int(seconds) / 60
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        if hours > 0 {
            return "\(hours)h\(mins)m"
        }
        return "\(mins)m"
    }
}
