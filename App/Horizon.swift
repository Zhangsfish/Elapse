import SwiftUI

enum EverPalette {
    static func paper(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.063, green: 0.102, blue: 0.141)
                        : Color(red: 0.965, green: 0.961, blue: 0.941)
    }

    static func tide(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.44, green: 0.84, blue: 0.84)
                        : Color(red: 0.07, green: 0.4, blue: 0.467)
    }

    static let ink = Color(red: 0.063, green: 0.169, blue: 0.239)
    static let amber = Color(red: 1, green: 0.76, blue: 0.52)
}

/// Decorative evening light. Neither the sun nor its reflection encodes usage.
struct Horizon: View {
    let isOn: Bool

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let sky = [EverPalette.ink, Color(red: 0.08, green: 0.33, blue: 0.42),
                       Color(red: 0.47, green: 0.68, blue: 0.67), Color(red: 0.98, green: 0.66, blue: 0.42)]
            let horizon = h * 0.73
            let box = CGRect(origin: .zero, size: size)
            context.fill(Path(box), with: .linearGradient(Gradient(colors: sky),
                startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: horizon)))
            let radius = min(0.1 * w, 0.265 * h)
            let sun = CGPoint(x: 0.735 * w, y: horizon - radius * (isOn ? 1.32 : 0.64))
            context.fill(Path(box), with: .radialGradient(
                Gradient(colors: [.orange.opacity(0.55), .orange.opacity(0)]),
                center: sun, startRadius: radius * 0.4, endRadius: radius * 3.4))
            context.fill(Path(ellipseIn: CGRect(x: sun.x - radius, y: sun.y - radius,
                width: radius * 2, height: radius * 2)), with: .color(Color(red: 1, green: 0.9, blue: 0.68)))
            for layer in 0..<3 {
                let base = horizon - CGFloat(2 - layer) * h * 0.055
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: horizon + 1))
                for i in 0...120 {
                    let x = CGFloat(i) / 120
                    let roll = 0.45 + 0.38 * cos(8.2 * x - CGFloat(layer) * 0.7) + 0.13 * sin(24 * x + CGFloat(layer))
                    let depth = (1 - x) * (0.33 - 0.072 * CGFloat(layer))
                    ridge.addLine(to: CGPoint(x: w * x, y: base - h * depth * roll))
                }
                ridge.addLine(to: CGPoint(x: w, y: horizon + 1))
                ridge.closeSubpath()
                context.fill(ridge, with: .color(EverPalette.ink.opacity([0.34, 0.52, 0.88][layer])))
            }
            context.fill(Path(CGRect(x: 0, y: horizon, width: w, height: h - horizon)),
                with: .linearGradient(Gradient(colors: [Color(red: 0.16, green: 0.43, blue: 0.48), EverPalette.ink]),
                    startPoint: CGPoint(x: 0, y: horizon), endPoint: CGPoint(x: 0, y: h)))
            for line in 0..<13 {
                let t = CGFloat(line) / 13
                let width = radius * (1.45 - t) * (0.8 + 0.24 * sin(t * 40))
                let x = sun.x + sin(t * 26) * radius * 0.23
                let glint = CGRect(x: x - width / 2, y: horizon + h * 0.26 * t, width: width, height: 1.3)
                context.fill(Path(roundedRect: glint, cornerRadius: 0.65),
                             with: .color(EverPalette.amber.opacity(0.86 * (1 - t))))
            }
        }
        .accessibilityHidden(true)
    }
}
