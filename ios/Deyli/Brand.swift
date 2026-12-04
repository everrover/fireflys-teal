import SwiftUI

/// The Deyli mark: an arrow into a "D" (same paths as deyli-icon-bw.svg, 1024 viewBox).
struct BrandMark: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 1024
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
        var path = Path()
        path.move(to: p(352, 232)); path.addLine(to: p(492, 232))
        path.addCurve(to: p(792, 512), control1: p(668, 232), control2: p(792, 346))
        path.addCurve(to: p(492, 792), control1: p(792, 678), control2: p(668, 792))
        path.addLine(to: p(352, 792))
        path.move(to: p(192, 512)); path.addLine(to: p(576, 512))
        path.move(to: p(464, 396)); path.addLine(to: p(580, 512)); path.addLine(to: p(464, 628))
        return path
    }
}

struct BrandTile: View {
    @Environment(\.palette) private var palette
    var size: CGFloat = 43
    var body: some View {
        BrandMark().stroke(palette.buttonInk, style: StrokeStyle(lineWidth: size * 0.66 * 0.086, lineCap: .round, lineJoin: .round))
            .frame(width: size * 0.66, height: size * 0.66)
            .frame(width: size, height: size)
            .background(palette.primaryFill, in: RoundedRectangle(cornerRadius: size * 0.256))
            .accessibilityHidden(true)
    }
}

/// Opening animation: the tile pops in and the name rises, then fades. Skipped with Reduce Motion.
struct Splash: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var done = false
    var body: some View {
        if !done && !reduceMotion {
            ZStack {
                palette.canvas.ignoresSafeArea()
                VStack(spacing: 18) {
                    BrandTile(size: 104).scaleEffect(shown ? 1 : 0.6).rotationEffect(.degrees(shown ? 0 : -8)).opacity(shown ? 1 : 0)
                    Text("Deyli").font(Fonts.text(30, bold: true)).foregroundStyle(palette.emphasis).offset(y: shown ? 0 : 8).opacity(shown ? 1 : 0)
                }
            }
            .allowsHitTesting(false)
            .transition(.opacity)
            .onAppear {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.65)) { shown = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { withAnimation(.easeOut(duration: 0.45)) { done = true } }
            }
        }
    }
}
