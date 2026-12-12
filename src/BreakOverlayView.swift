import AppKit
import SwiftUI

struct BreakOverlayView: View {
    @ObservedObject var timerManager: TimerManager
    let isPrimary: Bool
    @AppStorage(SettingsKey.appLanguage) private var appLanguage: String = AppLanguage.zh.rawValue
    @State private var breathe = false
    @State private var appeared = false
    @State private var ringProgress: CGFloat = 0

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    var body: some View {
        ZStack {
            // Blurred dark background — semi-transparent
            Color.black.opacity(0.75)
                .ignoresSafeArea()
                .background(.ultraThinMaterial)

            if isPrimary {
                // Ambient glow behind the content
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(red: 0.3, green: 0.4, blue: 0.9).opacity(0.15),
                                Color.clear,
                            ],
                            center: .center,
                            startRadius: 40,
                            endRadius: 350
                        )
                    )
                    .frame(width: 700, height: 700)
                    .scaleEffect(breathe ? 1.1 : 0.9)
                    .blur(radius: 60)

                VStack(spacing: 40) {
                    Spacer()

                    // Progress ring with breathing animation
                    ZStack {
                        // Outer breathing ring
                        Circle()
                            .stroke(.white.opacity(0.06), lineWidth: 2)
                            .frame(width: 180, height: 180)
                            .scaleEffect(breathe ? 1.12 : 0.92)

                        // Progress ring
                        Circle()
                            .trim(from: 0, to: ringProgress)
                            .stroke(
                                AngularGradient(
                                    colors: [
                                        Color(red: 0.38, green: 0.76, blue: 1.0).opacity(0.85),
                                        Color(red: 0.46, green: 0.50, blue: 1.0).opacity(0.65),
                                        Color(red: 0.38, green: 0.76, blue: 1.0).opacity(0.28),
                                    ],
                                    center: .center
                                ),
                                style: StrokeStyle(lineWidth: 3, lineCap: .round)
                            )
                            .frame(width: 150, height: 150)
                            .rotationEffect(.degrees(-90))

                        // Inner circle
                        Circle()
                            .fill(.white.opacity(0.04))
                            .frame(width: 130, height: 130)
                            .scaleEffect(breathe ? 1.05 : 0.97)

                        // Animated water cup inside the ring
                        WaterCupView(
                            progress: ringProgress,
                            cupWidth: 60,
                            cupHeight: 72,
                            reduceMotion: reduceMotion
                        )
                        .opacity(appeared ? 1 : 0)
                        .scaleEffect(appeared ? 1 : 0.92)
                    }

                    VStack(spacing: 10) {
                        Text(timerManager.tip.text.title)
                            .font(.system(size: 38, weight: .medium, design: .rounded))
                            .foregroundStyle(.white)
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 10)

                        Text(timerManager.tip.text.subtitle)
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(.white.opacity(0.4))
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 8)
                    }

                    BreakActions(timerManager: timerManager, compact: false)
                    Spacer()
                }
            }
        }
        .onAppear {
            if reduceMotion {
                breathe = true
            } else {
                withAnimation(.easeInOut(duration: 4).repeatForever(autoreverses: true)) {
                    breathe = true
                }
            }
            withAnimation(.easeOut(duration: 0.8)) {
                appeared = true
            }
            updateRingProgress()
        }
        .onChangeCompat(of: timerManager.remainingSeconds) {
            updateRingProgress()
        }
    }

    private func updateRingProgress() {
        guard timerManager.state == .onBreak else { return }
        let total = CGFloat(timerManager.breakDurationSeconds)
        let remaining = CGFloat(timerManager.remainingSeconds)
        let progress = total > 0 ? (total - remaining) / total : 0
        if reduceMotion {
            ringProgress = progress
        } else {
            withAnimation(.linear(duration: 1)) {
                ringProgress = progress
            }
        }
    }

}

private extension View {
    @ViewBuilder
    func onChangeCompat<V: Equatable>(of value: V, perform action: @escaping () -> Void) -> some View {
        if #available(macOS 14.0, *) {
            self.onChange(of: value) { _, _ in action() }
        } else {
            self.onChange(of: value) { _ in action() }
        }
    }
}

struct BreakActions: View {
    @ObservedObject var timerManager: TimerManager
    let compact: Bool
    @AppStorage(SettingsKey.allowSkipBreak) private var allowSkipBreak = true

    var body: some View {
        let minutes = timerManager.nextDelayMinutes
        VStack(spacing: 12) {
            Text(formatTime(timerManager.state == .onBreak ? timerManager.remainingSeconds : 0))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.85))
            HStack(spacing: 12) {
                Button(action: timerManager.deferBreak) {
                    Label(L10n.isZh ? "稍后提醒 · \(minutes) 分钟" : "Snooze · \(minutes) min",
                          systemImage: "clock.arrow.circlepath")
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.white.opacity(0.17), in: Capsule())
                }
                if allowSkipBreak {
                    Button(action: { timerManager.skipBreak() }) {
                        Text("\(L10n.skip)  Esc")
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .background(.white.opacity(0.08), in: Capsule())
                    }
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
        }
        .font(.system(size: compact ? 13 : 15, weight: .medium))
    }
}
