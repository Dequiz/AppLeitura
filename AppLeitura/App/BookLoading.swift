import SwiftUI

struct BookLoading: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var closing = false
    let title: String
    let size: CGFloat

    init(_ title: String, size: CGFloat = 40) {
        self.title = title
        self.size = size
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                LinearGradient(colors: [Brand.ink, Color(red: 0.024, green: 0.176, blue: 0.22)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().fill(Color(red: 1, green: 0.58, blue: 0.42))
                    .frame(width: size * 0.243).offset(y: -size * 0.193)
                ForEach([false, true], id: \.self) { right in
                    LogoPage(right: right)
                        .scaleEffect(x: right ? -1 : 1, y: 1)
                        .rotation3DEffect(.degrees(closing && !reduced ? (right ? 76 : -76) : 0),
                                          axis: (x: 0, y: 1, z: 0), perspective: 0.55)
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.235, style: .continuous))
            .accessibilityHidden(true)
            .onAppear { closing = true }
            .animation(reduced ? nil : .easeInOut(duration: 0.88).repeatForever(autoreverses: true), value: closing)
            Text(title).font(.subheadline.weight(.medium))
        }.accessibilityElement(children: .combine)
    }
}

// Mesmas curvas do arquivo Design/Logo.swift, separadas para girar em torno da lombada.
private struct LogoPage: View {
    let right: Bool
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 1024, y: size.height / 1024)
            var page = Path()
            page.move(to: CGPoint(x: 215, y: 334))
            page.addCurve(to: CGPoint(x: 494, y: 516), control1: CGPoint(x: 338, y: 342), control2: CGPoint(x: 451, y: 417))
            page.addLine(to: CGPoint(x: 494, y: 713))
            page.addCurve(to: CGPoint(x: 230, y: 571), control1: CGPoint(x: 417, y: 616), control2: CGPoint(x: 336, y: 579))
            page.addQuadCurve(to: CGPoint(x: 200, y: 540), control: CGPoint(x: 200, y: 569))
            page.addLine(to: CGPoint(x: 200, y: 349))
            page.addQuadCurve(to: CGPoint(x: 215, y: 334), control: CGPoint(x: 200, y: 332))
            context.fill(page, with: .color(right ? Color(red: 1, green: 0.85, blue: 0.68) : Color(red: 1, green: 0.96, blue: 0.86)))
            var cover = Path()
            cover.move(to: CGPoint(x: 182, y: 633))
            cover.addCurve(to: CGPoint(x: 486, y: 796), control1: CGPoint(x: 306, y: 647), control2: CGPoint(x: 400, y: 695))
            context.stroke(cover, with: .color(Color(red: 0.44, green: 0.83, blue: 0.73)),
                           style: StrokeStyle(lineWidth: 42, lineCap: .round))
        }
    }
}
