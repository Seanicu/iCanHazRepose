import AppKit
import SwiftUI

struct CompactBreakOverlayView: View {
    @ObservedObject var timerManager: TimerManager
    @AppStorage(SettingsKey.allowSkipBreak) private var allowSkipBreak: Bool = true
    @AppStorage(SettingsKey.appLanguage) private var appLanguage: String = AppLanguage.zh.rawValue
    @State private var breathe = false
    @State private var appeared = false
    @State private var ringProgress: CGFloat = 0

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    var body: some View {
        ZStack {
            // Dark tint over the window's blur material (added in OverlayManager)
            Color.black.opacity(0.3)

            VStack(spacing: 28) {
                // Progress ring with breathing animation
                ZStack {
                    // Outer breathing ring
                    Circle()
                        .stroke(.white.opacity(0.08), lineWidth: 2)
                        .frame(width: 140, height: 140)
                        .scaleEffect(breathe ? 1.1 : 0.9)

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
                        .frame(width: 115, height: 115)
                        .rotationEffect(.degrees(-90))

                    // Inner circle
                    Circle()
                        .fill(.white.opacity(0.05))
                        .frame(width: 100, height: 100)
                        .scaleEffect(breathe ? 1.04 : 0.97)

                    // Animated water cup inside the ring
                    WaterCupView(
                        progress: ringProgress,
                        cupWidth: 46,
                        cupHeight: 56,
                        reduceMotion: reduceMotion
                    )
                    .opacity(appeared ? 1 : 0)
                    .scaleEffect(appeared ? 1 : 0.92)
                }

                VStack(spacing: 8) {
                    Text(L10n.breakTitle)
                        .font(.system(size: 24, weight: .medium, design: .rounded))
                        .foregroundStyle(.white)
                        .opacity(appeared ? 1 : 0)

                    Text(L10n.breakSubtitle)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(.white.opacity(0.4))
                        .opacity(appeared ? 1 : 0)
                }

                // Escape hint with countdown (non-clickable — mouse passes through to fullscreen app)
                if allowSkipBreak {
                    HStack(spacing: 8) {
                        Text(L10n.skip)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))

                        Rectangle()
                            .fill(.white.opacity(0.16))
                            .frame(width: 1, height: 11)

                        Text(formatTime(timerManager.remainingSeconds))
                            .font(.system(size: 13, weight: .regular, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.9))
                            .contentTransition(.numericText())
                            .opacity(reduceMotion ? 1 : timerManager.graceProgress)
                            .animation(.easeOut(duration: 1), value: timerManager.graceProgress)

                        Text("Esc")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.28))
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 8)
                    .background(.white.opacity(0.08), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 0.5))
                    .opacity(appeared ? 1 : 0)
                } else {
                    Text(formatTime(timerManager.remainingSeconds))
                        .font(.system(size: 13, weight: .regular, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.85))
                        .contentTransition(.numericText())
                        .opacity(reduceMotion ? 1 : timerManager.graceProgress)
                        .animation(.easeOut(duration: 1), value: timerManager.graceProgress)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 7)
                        .background(.white.opacity(0.06), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.1), lineWidth: 0.5))
                        .opacity(appeared ? 1 : 0)
                }
            }
            .padding(40)
        }
        .frame(width: 360, height: 420)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(.white.opacity(0.1), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.5), radius: 40, y: 20)
        .onAppear {
            if reduceMotion {
                breathe = true
            } else {
                withAnimation(.easeInOut(duration: 4).repeatForever(autoreverses: true)) {
                    breathe = true
                }
            }
            withAnimation(.easeOut(duration: 0.6)) {
                appeared = true
            }
            updateRingProgress()
        }
        .onChangeCompat(of: timerManager.remainingSeconds) {
            updateRingProgress()
        }
    }

    private func updateRingProgress() {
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

