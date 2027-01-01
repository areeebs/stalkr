import SwiftUI

/// A custom shark-fin silhouette — cuts cleanly at small menu-bar sizes,
/// unlike a detailed animal face, and reads as aggressive/predatory at a glance.
struct FinShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var path = Path()

        path.move(to: CGPoint(x: w * 0.06, y: h * 0.98))
        path.addCurve(
            to: CGPoint(x: w * 0.52, y: h * 0.04),
            control1: CGPoint(x: w * 0.16, y: h * 0.58),
            control2: CGPoint(x: w * 0.30, y: h * 0.16)
        )
        path.addCurve(
            to: CGPoint(x: w * 0.74, y: h * 0.58),
            control1: CGPoint(x: w * 0.60, y: h * 0.26),
            control2: CGPoint(x: w * 0.66, y: h * 0.42)
        )
        path.addCurve(
            to: CGPoint(x: w * 0.96, y: h * 0.98),
            control1: CGPoint(x: w * 0.82, y: h * 0.74),
            control2: CGPoint(x: w * 0.90, y: h * 0.88)
        )
        path.addLine(to: CGPoint(x: w * 0.72, y: h * 0.84))
        path.addCurve(
            to: CGPoint(x: w * 0.36, y: h * 0.80),
            control1: CGPoint(x: w * 0.58, y: h * 0.92),
            control2: CGPoint(x: w * 0.46, y: h * 0.88)
        )
        path.addLine(to: CGPoint(x: w * 0.06, y: h * 0.98))
        path.closeSubpath()
        return path
    }
}

struct PredatorMark: View {
    var color: Color = .chip
    var size: CGFloat = 16

    var body: some View {
        FinShape()
            .fill(color)
            .frame(width: size, height: size * 0.92)
    }
}
