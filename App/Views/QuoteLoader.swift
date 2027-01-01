import SwiftUI

/// The app icon's quotation mark, one half fading in after the other. Shown while the app is working.
struct QuoteLoader: View {
    var size = 76.0
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        TimelineView(.animation) { context in
            let time = context.date.timeIntervalSinceReferenceDate / 1.8
            ZStack {
                QuoteHalf(offset: -244).fill(color).opacity(0.12 + 0.38 * wave(time))
                QuoteHalf(offset: 0).fill(color).opacity(0.2 + 0.8 * wave(time - 0.22))
            }
        }
        .frame(width: size, height: size * 690 / 772)
        .accessibilityHidden(true)
    }

    private func wave(_ time: Double) -> Double { 0.5 - 0.5 * cos(2 * .pi * time) }

    /// The icon's teal, lightened a little on dark backgrounds.
    private var color: LinearGradient {
        let dark = colorScheme == .dark
        return LinearGradient(colors: [Color(.displayP3, red: dark ? 0.31 : 0.12, green: dark ? 0.89 : 0.78, blue: dark ? 0.8 : 0.69),
                                       Color(.displayP3, red: dark ? 0.07 : 0.03, green: dark ? 0.71 : 0.56, blue: dark ? 0.68 : 0.6)], startPoint: .top, endPoint: .bottom)
    }
}

/// One half of the mark, as drawn in `AppIcon.icon`.
private struct QuoteHalf: Shape {
    let offset: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x + offset, y: y) }
        path.addArc(center: p(634, 440), radius: 264, startAngle: .zero, endAngle: .degrees(103.9), clockwise: true)
        path.addCurve(to: p(502, 809.6), control1: p(581.2, 735.7), control2: p(554.8, 777.9))
        path.addCurve(to: p(523.1, 866.4), control1: p(470.3, 829.4), control2: p(483.5, 870.3))
        path.addCurve(to: p(898, 440), control1: p(744.9, 846.6), control2: p(898, 667))
        path.closeSubpath()
        let scale = min(rect.width / 772, rect.height / 690)
        return path.applying(CGAffineTransform(translationX: -126, y: -176).concatenating(CGAffineTransform(scaleX: scale, y: scale)))
    }
}
