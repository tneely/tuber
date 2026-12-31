import SwiftUI

/// A potato on wheels, like the one on the app icon. It hits the road while there is something to wait for.
struct TuberCar: View {
    /// The part of the icon's grid that the car takes up.
    private static let frame = CGRect(x: 60, y: 200, width: 860, height: 590)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var isDriving = false

    var body: some View {
        TimelineView(.animation(paused: !isDriving || reduceMotion)) { context in
            let time = isDriving && !reduceMotion ? context.date.timeIntervalSinceReferenceDate : nil
            Canvas { canvas, size in
                let scale = size.width / Self.frame.width
                canvas.scaleBy(x: scale, y: scale)
                canvas.translateBy(x: -Self.frame.minX, y: -Self.frame.minY)
                draw(in: canvas, at: time)
            }
        }
        .aspectRatio(Self.frame.width / Self.frame.height, contentMode: .fit)
        .accessibilityHidden(true)
    }

    /// Stands still without a `time`.
    private func draw(in canvas: GraphicsContext, at time: TimeInterval?) {
        var body = canvas
        if let time {
            // The potato rides on its suspension, while the wheels stay on the road.
            body.translateBy(x: 0, y: sin(time * 9) * 5)
            drawWind(in: canvas, at: time)
        }
        body.fill(.potato, with: .radialGradient(
            Gradient(colors: [.potatoLight, .potatoSkin, .potatoShade]), center: CGPoint(x: 380, y: 290), startRadius: 0, endRadius: 620
        ))
        for eye in Self.eyes {
            var spot = body
            spot.translateBy(x: eye.x, y: eye.y)
            spot.rotate(by: .degrees(eye.angle))
            spot.fill(Path(ellipseIn: CGRect(x: -eye.width / 2, y: -10, width: eye.width, height: 20)), with: .color(.potatoEye))
        }
        var lamp = body
        lamp.translateBy(x: 850, y: 447)
        lamp.rotate(by: .degrees(28))
        let glass = Path(ellipseIn: CGRect(x: -36, y: -20, width: 72, height: 40))
        lamp.fill(glass, with: .color(.cream))
        lamp.stroke(glass, with: .color(.potatoEye), lineWidth: 10)
        for x in [313.0, 712] { drawWheel(in: canvas, at: CGPoint(x: x, y: 673), angle: .radians((time ?? 0) * 7)) }
    }

    private func drawWheel(in canvas: GraphicsContext, at center: CGPoint, angle: Angle) {
        var wheel = canvas
        wheel.translateBy(x: center.x, y: center.y)
        wheel.rotate(by: angle)
        func disc(_ radius: Double) -> Path { Path(ellipseIn: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)) }
        wheel.fill(disc(102), with: .color(.tire))
        wheel.fill(disc(66), with: .color(.cream))
        wheel.fill(disc(43), with: .color(.tire))
        wheel.fill(disc(27), with: .color(.potatoSkin))
        // Round things need a mark to be seen turning.
        for turn in 0..<3 {
            var bolt = wheel
            bolt.rotate(by: .degrees(Double(turn) * 120))
            bolt.fill(Path(ellipseIn: CGRect(x: -6, y: -60, width: 12, height: 12)), with: .color(.tire))
        }
    }

    private func drawWind(in canvas: GraphicsContext, at time: TimeInterval) {
        for (y, delay) in [(430.0, 0.0), (492, 0.35), (554, 0.7)] {
            let progress = (time * 1.4 + delay).truncatingRemainder(dividingBy: 1)
            let gust = CGRect(x: 130 - progress * 70, y: y, width: 48, height: 10)
            canvas.fill(Path(roundedRect: gust, cornerRadius: 5), with: .color(.potatoSkin.opacity(sin(progress * .pi))))
        }
    }

    private static let eyes: [(x: Double, y: Double, width: Double, angle: Double)] = [
        (408, 312, 42, 0), (273, 449, 66, -28), (535, 504, 48, -10), (684, 384, 36, 0), (370, 573, 30, 0),
    ]
}

extension Path {
    fileprivate static let potato = Path { path in
        path.move(to: CGPoint(x: 137, y: 460))
        path.addCurve(to: CGPoint(x: 193, y: 340), control1: CGPoint(x: 137, y: 405), control2: CGPoint(x: 160, y: 380))
        path.addCurve(to: CGPoint(x: 410, y: 222), control1: CGPoint(x: 250, y: 268), control2: CGPoint(x: 320, y: 222))
        path.addCurve(to: CGPoint(x: 655, y: 302), control1: CGPoint(x: 530, y: 222), control2: CGPoint(x: 560, y: 302))
        path.addCurve(to: CGPoint(x: 898, y: 490), control1: CGPoint(x: 800, y: 292), control2: CGPoint(x: 898, y: 380))
        path.addCurve(to: CGPoint(x: 700, y: 686), control1: CGPoint(x: 898, y: 600), control2: CGPoint(x: 820, y: 682))
        path.addLine(to: CGPoint(x: 350, y: 696))
        path.addCurve(to: CGPoint(x: 137, y: 460), control1: CGPoint(x: 240, y: 696), control2: CGPoint(x: 137, y: 580))
        path.closeSubpath()
    }
}

extension Color {
    fileprivate static let potatoLight = Color(red: 1, green: 0.85, blue: 0.55)
    fileprivate static let potatoSkin = Color(red: 0.93, green: 0.67, blue: 0.33)
    fileprivate static let potatoShade = Color(red: 0.72, green: 0.42, blue: 0.2)
    fileprivate static let potatoEye = Color(red: 0.6, green: 0.35, blue: 0.17)
    fileprivate static let tire = Color(red: 0.13, green: 0.2, blue: 0.18)
    fileprivate static let cream = Color(red: 0.99, green: 0.93, blue: 0.76)
}
