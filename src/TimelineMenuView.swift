import SwiftUI

struct TimelineMenuView: View {
    let data: DailyTimelineData
    let startDate: Date
    let endDate: Date
    let isAutoStart: Bool
    let activeSeconds: TimeInterval
    let idleSeconds: TimeInterval
    let breakCount: Int
    let now: Date

    private static let activeColor = Color(red: 0.16, green: 0.44, blue: 0.98)
    private static let idleColor = Color(red: 0.30, green: 0.85, blue: 0.34)
    private static let breakColor = Color(red: 1.0, green: 0.58, blue: 0.12)

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Header + compact color-coded summary
            HStack(spacing: 6) {
                Text(L10n.timelineTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                HStack(spacing: 8) {
                    legendStat(color: Self.activeColor, text: formatShortDuration(activeSeconds))
                    legendStat(color: Self.idleColor, text: formatShortDuration(idleSeconds))
                    breakLegendStat(text: L10n.timelineBreakCount(breakCount))
                }
            }

            // Timeline progress bar with colored segments & slim break tag markers
            Canvas { context, size in
                let barHeight: CGFloat = 10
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
                for marker in data.breakMarkers {
                    guard marker.timestamp >= startDate && marker.timestamp <= endDate else { continue }
                    let frac = CGFloat(marker.timestamp.timeIntervalSince(startDate) / totalSpan)
                    let cx = min(max(tagHalfWidth, frac * size.width), size.width - tagHalfWidth)

                    // Slim vertical hairline across the bar (minimal horizontal occlusion)
                    let stemBacking = CGRect(x: cx - 1.25, y: barY, width: 2.5, height: barHeight)
                    context.fill(Path(stemBacking), with: .color(.black.opacity(0.28)))

                    let stemRect = CGRect(x: cx - 0.75, y: barY - 1, width: 1.5, height: barHeight + 2)
                    context.fill(
                        Path(roundedRect: stemRect, cornerRadius: 0.75),
                        with: .color(marker.skipped ? Self.breakColor.opacity(0.75) : Self.breakColor)
                    )

                    // Compact downward bookmark triangle above the bar
                    var flag = Path()
                    flag.move(to: CGPoint(x: cx - tagHalfWidth, y: 1.0))
                    flag.addLine(to: CGPoint(x: cx + tagHalfWidth, y: 1.0))
                    flag.addLine(to: CGPoint(x: cx, y: 5.5))
                    flag.closeSubpath()

                    if marker.skipped {
                        context.fill(flag, with: .color(.white.opacity(0.9)))
                        context.stroke(flag, with: .color(Self.breakColor), lineWidth: 1.0)
                    } else {
                        context.fill(flag, with: .color(Self.breakColor))
                    }
                }
            }
            .frame(height: 20)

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
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(width: 280)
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

    private func breakLegendStat(text: String) -> some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 1)
                .fill(Self.breakColor)
                .frame(width: 2.5, height: 8)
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
        let totalMinutes = Int(seconds) / 60
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        if hours > 0 {
            return "\(hours)h\(mins)m"
        }
        return "\(mins)m"
    }
}
