import SwiftUI

/// A minimalist frosted-glass water cup with animated dual-wave water and gentle rising bubbles,
/// designed to harmonize with the dark translucent break overlay.
struct WaterCupView: View {
    let progress: CGFloat
    let cupWidth: CGFloat
    let cupHeight: CGFloat
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let elapsed = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                drawCup(in: &context, size: size, time: elapsed)
            }
            .frame(width: cupWidth, height: cupHeight)
        }
    }

    private func drawCup(in context: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let w = size.width
        let h = size.height
        let topInset: CGFloat = 4
        let bottomInset: CGFloat = 3
        let topWidth = w - 6
        let bottomWidth = topWidth * 0.74
        let topLeftX = (w - topWidth) / 2
        let bottomLeftX = (w - bottomWidth) / 2
        let cornerR = w * 0.14

        let outerCup = makeCupPath(
            topLeftX: topLeftX,
            topRightX: topLeftX + topWidth,
            bottomLeftX: bottomLeftX,
            bottomRightX: bottomLeftX + bottomWidth,
            topY: topInset,
            bottomY: h - bottomInset,
            cornerRadius: cornerR
        )

        let wallThickness: CGFloat = 2.5
        let innerCup = makeCupPath(
            topLeftX: topLeftX + wallThickness,
            topRightX: topLeftX + topWidth - wallThickness,
            bottomLeftX: bottomLeftX + wallThickness,
            bottomRightX: bottomLeftX + bottomWidth - wallThickness,
            topY: topInset + 2,
            bottomY: h - bottomInset - wallThickness,
            cornerRadius: max(2, cornerR - 2)
        )

        // Subtle frosted glass body tint
        context.fill(outerCup, with: .color(.white.opacity(0.05)))

        // Water level gently rises with break progress (30% -> 82%)
        let clampedProgress = min(max(progress, 0), 1)
        let fillFraction: CGFloat = 0.30 + 0.52 * clampedProgress
        let innerTopY = topInset + 2
        let innerBottomY = h - bottomInset - wallThickness
        let innerHeight = innerBottomY - innerTopY
        let baseWaterY = innerBottomY - innerHeight * fillFraction

        let waveAmp: CGFloat = reduceMotion ? 1.2 : max(2.2, w * 0.052)
        let phase = CGFloat(time * 2.1)

        // Draw water waves and rising micro-bubbles clipped inside the inner cup
        context.drawLayer { waterCtx in
            waterCtx.clip(to: innerCup)

            // Back wave (softer, deeper hue, offset phase)
            let backWave = makeWavePath(
                width: w,
                waterY: baseWaterY + 1.0,
                bottomY: innerBottomY + 4,
                amplitude: waveAmp * 0.85,
                wavelength: w * 1.15,
                phase: phase * 0.78 + 2.1
            )
            waterCtx.fill(
                backWave,
                with: .color(Color(red: 0.30, green: 0.56, blue: 0.98).opacity(0.42))
            )

            // Front wave (luminous aqua-to-indigo gradient matching overlay glow)
            let frontWave = makeWavePath(
                width: w,
                waterY: baseWaterY,
                bottomY: innerBottomY + 4,
                amplitude: waveAmp,
                wavelength: w * 1.05,
                phase: phase
            )
            let waterGradient = Gradient(colors: [
                Color(red: 0.44, green: 0.82, blue: 1.0).opacity(0.88),
                Color(red: 0.33, green: 0.55, blue: 0.98).opacity(0.78),
            ])
            waterCtx.fill(
                frontWave,
                with: .linearGradient(
                    waterGradient,
                    startPoint: CGPoint(x: w / 2, y: baseWaterY - waveAmp),
                    endPoint: CGPoint(x: w / 2, y: innerBottomY)
                )
            )

            // Luminous surface highlight along front wave crest
            let surfaceLine = makeWaveCrestPath(
                width: w,
                waterY: baseWaterY,
                amplitude: waveAmp,
                wavelength: w * 1.05,
                phase: phase
            )
            waterCtx.stroke(
                surfaceLine,
                with: .color(.white.opacity(0.45)),
                style: StrokeStyle(lineWidth: 1.2, lineCap: .round)
            )

            // Gentle rising micro-bubbles inside the water
            if !reduceMotion {
                let bubbleSpecs: [(xFrac: CGFloat, radius: CGFloat, speed: Double, offset: Double)] = [
                    (0.36, 1.8, 0.32, 0.00),
                    (0.54, 1.3, 0.40, 0.35),
                    (0.65, 2.0, 0.27, 0.68),
                    (0.45, 1.2, 0.36, 0.82),
                ]
                let waterDepth = max(8, innerBottomY - baseWaterY)
                for bubble in bubbleSpecs {
                    let cycle = (time * bubble.speed + bubble.offset).truncatingRemainder(dividingBy: 1.0)
                    let progressY = CGFloat(cycle)
                    let by = innerBottomY - 4 - progressY * (waterDepth - 6)
                    let wobble = sin(CGFloat(time * 2.5 + bubble.offset * 6.28)) * 2.0
                    let bx = w * bubble.xFrac + wobble
                    let alpha = sin(progressY * .pi) * 0.55

                    let rect = CGRect(
                        x: bx - bubble.radius,
                        y: by - bubble.radius,
                        width: bubble.radius * 2,
                        height: bubble.radius * 2
                    )
                    waterCtx.fill(Path(ellipseIn: rect), with: .color(.white.opacity(alpha)))
                }
            }
        }

        // Glass specular reflection streak on the left inner wall
        var highlightPath = Path()
        let hlTopX = topLeftX + 7
        let hlBottomX = bottomLeftX + 6
        let hlTopY = topInset + 9
        let hlBottomY = h - bottomInset - 12
        highlightPath.move(to: CGPoint(x: hlTopX, y: hlTopY))
        highlightPath.addLine(to: CGPoint(x: hlBottomX, y: hlBottomY))
        context.stroke(
            highlightPath,
            with: .linearGradient(
                Gradient(colors: [.white.opacity(0.28), .white.opacity(0.03)]),
                startPoint: CGPoint(x: hlTopX, y: hlTopY),
                endPoint: CGPoint(x: hlBottomX, y: hlBottomY)
            ),
            style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
        )

        // Cup outer glass outline
        let rimGradient = Gradient(colors: [
            .white.opacity(0.45),
            .white.opacity(0.18),
            .white.opacity(0.28),
        ])
        context.stroke(
            outerCup,
            with: .linearGradient(
                rimGradient,
                startPoint: CGPoint(x: w / 2, y: topInset),
                endPoint: CGPoint(x: w / 2, y: h - bottomInset)
            ),
            style: StrokeStyle(lineWidth: 1.5, lineJoin: .round)
        )

        // Subtle elliptical glass rim highlight at the top
        let rimRect = CGRect(x: topLeftX, y: topInset - 2, width: topWidth, height: 4.5)
        context.stroke(
            Path(ellipseIn: rimRect),
            with: .color(.white.opacity(0.22)),
            lineWidth: 0.9
        )
    }

    private func makeCupPath(
        topLeftX: CGFloat,
        topRightX: CGFloat,
        bottomLeftX: CGFloat,
        bottomRightX: CGFloat,
        topY: CGFloat,
        bottomY: CGFloat,
        cornerRadius: CGFloat
    ) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: topLeftX, y: topY))
        path.addLine(to: CGPoint(x: topRightX, y: topY))
        path.addLine(to: CGPoint(x: bottomRightX, y: bottomY - cornerRadius))
        path.addQuadCurve(
            to: CGPoint(x: bottomRightX - cornerRadius, y: bottomY),
            control: CGPoint(x: bottomRightX, y: bottomY)
        )
        path.addLine(to: CGPoint(x: bottomLeftX + cornerRadius, y: bottomY))
        path.addQuadCurve(
            to: CGPoint(x: bottomLeftX, y: bottomY - cornerRadius),
            control: CGPoint(x: bottomLeftX, y: bottomY)
        )
        path.closeSubpath()
        return path
    }

    private func makeWavePath(
        width: CGFloat,
        waterY: CGFloat,
        bottomY: CGFloat,
        amplitude: CGFloat,
        wavelength: CGFloat,
        phase: CGFloat
    ) -> Path {
        var path = Path()
        let step: CGFloat = 2
        let startY = waterY + sin(phase) * amplitude
        path.move(to: CGPoint(x: 0, y: startY))
        var x: CGFloat = step
        while x <= width + step {
            let clampedX = min(x, width)
            let angle = (clampedX / wavelength) * .pi * 2 + phase
            let y = waterY + sin(angle) * amplitude
            path.addLine(to: CGPoint(x: clampedX, y: y))
            x += step
        }
        path.addLine(to: CGPoint(x: width, y: bottomY))
        path.addLine(to: CGPoint(x: 0, y: bottomY))
        path.closeSubpath()
        return path
    }

    private func makeWaveCrestPath(
        width: CGFloat,
        waterY: CGFloat,
        amplitude: CGFloat,
        wavelength: CGFloat,
        phase: CGFloat
    ) -> Path {
        var path = Path()
        let step: CGFloat = 2
        let startY = waterY + sin(phase) * amplitude
        path.move(to: CGPoint(x: 0, y: startY))
        var x: CGFloat = step
        while x <= width + step {
            let clampedX = min(x, width)
            let angle = (clampedX / wavelength) * .pi * 2 + phase
            let y = waterY + sin(angle) * amplitude
            path.addLine(to: CGPoint(x: clampedX, y: y))
            x += step
        }
        return path
    }
}
