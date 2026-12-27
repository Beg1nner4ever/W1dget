import SwiftUI

/// W1dget's character: a small widget looking out of a pocket. The numbers are those of the app
/// icon (`scripts/icon.swift`), in its 1024 pt space, cropped to the drawing.
public struct Pocket: View {
    public enum Mood { case calm, working, happy }

    private let mood: Mood
    private let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ mood: Mood = .calm, width: CGFloat = 66) {
        self.mood = mood
        self.width = width
    }

    public static let butter = Color(red: 1, green: 0.839, blue: 0.353)
    public static let bubblegum = Color(red: 1, green: 0.62, blue: 0.733)
    public static let spruce = Color(red: 0.071, green: 0.318, blue: 0.247)
    public static let ink = Color(red: 0.071, green: 0.231, blue: 0.196)

    /// The drawing's bounds in the icon.
    static let bounds = CGRect(x: 199, y: 170, width: 626, height: 632)

    public var body: some View {
        let s = width / Self.bounds.width
        Group {
            if mood == .working, !reduceMotion {
                // Looks left and right while it waits.
                TimelineView(.animation(minimumInterval: 1 / 30)) { time in
                    let t = time.date.timeIntervalSinceReferenceDate
                    drawing(s, look: CGFloat(max(-1, min(1, sin(t * 1.9) * 2.4))), rise: CGFloat(sin(t * 3.8)) * 8, blink: t.truncatingRemainder(dividingBy: 3.1) < 0.12)
                }
            } else {
                drawing(s, look: 0, rise: mood == .happy ? 46 : 0, blink: false)
                    .animation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.5), value: mood)
            }
        }
        .frame(width: width, height: Self.bounds.height * s)
        .accessibilityHidden(true)
    }

    private func drawing(_ s: CGFloat, look: CGFloat, rise: CGFloat, blink: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            ZStack {
                RoundedRectangle(cornerRadius: 131 * s, style: .continuous).fill(Self.butter)
                HStack(spacing: 70 * s) {
                    ForEach(0..<2, id: \.self) { _ in
                        Capsule().fill(Self.ink).frame(width: 76 * s, height: (blink ? 20 : 128) * s)
                    }
                }
                .offset(x: look * 46 * s, y: -50 * s)
            }
            .frame(width: 478 * s, height: 471 * s)
            .rotationEffect(.degrees(-12))
            .offset(x: (273 - Self.bounds.minX) * s, y: (221 - Self.bounds.minY - rise) * s)
            PocketShape().fill(Self.bubblegum)
                .frame(width: 626 * s, height: 323 * s)
                .offset(y: (479 - Self.bounds.minY) * s)
        }
        .frame(width: width, height: Self.bounds.height * s, alignment: .topLeading)
    }
}

/// The pocket's front, with its dipping edge.
struct PocketShape: Shape {
    func path(in r: CGRect) -> Path {
        let s = r.width / 626
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * s, y: r.minY + y * s) }
        var path = Path()
        path.move(to: p(0, 0))
        path.addQuadCurve(to: p(626, 0), control: p(313, 154))
        path.addLine(to: p(626, 161))
        path.addQuadCurve(to: p(464, 323), control: p(626, 323))
        path.addLine(to: p(162, 323))
        path.addQuadCurve(to: p(0, 161), control: p(0, 323))
        path.closeSubpath()
        return path
    }
}
