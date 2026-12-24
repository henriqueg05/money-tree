import MoneyCore
import MoneyUI
import SwiftUI

private func leaf(at p: CGPoint, angle: CGFloat, size: CGFloat) -> Path {
    var l = Path()
    l.move(to: CGPoint(x: -size / 2, y: 0))
    l.addQuadCurve(to: CGPoint(x: size / 2, y: 0), control: CGPoint(x: 0, y: -size * 0.62))
    l.addQuadCurve(to: CGPoint(x: -size / 2, y: 0), control: CGPoint(x: 0, y: size * 0.62))
    return l.applying(CGAffineTransform(translationX: p.x, y: p.y).rotated(by: angle))
}

/// The tree is a chart. Each branch is a goal, each filled leaf a sixteenth of it saved,
/// and a gold coin means the goal is reached. It never moves or grows for any other reason.
struct GoalTree: View {
    let goals: [Goal]
    var labels = false
    private static let slots = 16
    static let limit = 7

    private static func fraction(_ g: Goal) -> Double {
        g.targetCents > 0 ? min(1, max(0, Double(g.savedCents) / Double(g.targetCents))) : 0
    }

    var body: some View {
        Canvas { ctx, s in
            let u = s.height / 300, mid = s.width / 2
            let base = CGPoint(x: mid, y: 284 * u)
            ctx.fill(Path(ellipseIn: CGRect(x: mid - 100 * u, y: 276 * u, width: 200 * u, height: 18 * u)), with: .color(Theme.line))
            let shown = Array(goals.prefix(Self.limit)), n = shown.count
            guard n > 0 else {
                // No goals yet: a seedling.
                var stem = Path()
                stem.move(to: base)
                stem.addQuadCurve(to: CGPoint(x: mid, y: 200 * u), control: CGPoint(x: mid + 8 * u, y: 240 * u))
                ctx.stroke(stem, with: .color(Theme.bark), style: StrokeStyle(lineWidth: 5 * u, lineCap: .round))
                ctx.fill(leaf(at: CGPoint(x: mid - 24 * u, y: 192 * u), angle: 0.45, size: 52 * u), with: .color(Theme.leaf))
                ctx.fill(leaf(at: CGPoint(x: mid + 24 * u, y: 188 * u), angle: -0.55, size: 52 * u), with: .color(Theme.leaf))
                return
            }
            let top = CGPoint(x: mid, y: 150 * u)
            // The trunk ends where its highest branch starts.
            let crown = top.y + (n % 2 == 0 ? 58 * u / CGFloat(n - 1) : 0)
            var trunk = Path()
            trunk.move(to: CGPoint(x: mid - 15 * u, y: base.y))
            trunk.addQuadCurve(to: CGPoint(x: mid - 3 * u, y: crown), control: CGPoint(x: mid - 5 * u, y: 250 * u))
            trunk.addLine(to: CGPoint(x: mid + 3 * u, y: crown))
            trunk.addQuadCurve(to: CGPoint(x: mid + 15 * u, y: base.y), control: CGPoint(x: mid + 5 * u, y: 250 * u))
            trunk.closeSubpath()
            ctx.fill(trunk, with: .color(Theme.bark))

            let spread: Double = n == 1 ? 0 : n == 2 ? 42 : n == 3 ? 64 : 78
            let radius: CGFloat = (n <= 4 ? 36 : 27) * u
            for (i, g) in shown.enumerated() {
                let side = n == 1 ? 0 : Double(i) / Double(n - 1) * 2 - 1
                let a = side * spread * .pi / 180
                let start = CGPoint(x: mid, y: top.y + 58 * u * abs(side))
                let tip = CGPoint(x: start.x + sin(a) * 122 * u, y: start.y - cos(a) * 82 * u - 10 * u)
                var branch = Path()
                branch.move(to: start)
                branch.addQuadCurve(to: tip, control: CGPoint(x: start.x + (tip.x - start.x) * 0.6, y: start.y - 6 * u))
                ctx.stroke(branch, with: .color(Theme.bark), style: StrokeStyle(lineWidth: 5 * u, lineCap: .round))

                let f = Self.fraction(g)
                let full = f > 0 ? max(1, Int(f * Double(Self.slots))) : 0
                for k in 0..<Self.slots {
                    let r = radius * (Double(k) + 0.7).squareRoot() / Double(Self.slots).squareRoot()
                    let t = Double(k) * 2.39996
                    let p = CGPoint(x: tip.x + cos(t) * r, y: tip.y + sin(t) * r * 0.9)
                    let shape = leaf(at: p, angle: t, size: (n <= 4 ? 19 : 15) * u)
                    if k < full { ctx.fill(shape, with: .color(k % 3 == 0 ? Theme.sprout : Theme.leaf)) }
                    else { ctx.stroke(shape, with: .color(Theme.soft.opacity(0.55)), lineWidth: 1) }
                }
                if f >= 1 {
                    let c = 11 * u
                    ctx.fill(Path(ellipseIn: CGRect(x: tip.x - c, y: tip.y - c, width: c * 2, height: c * 2)), with: .color(Theme.gold))
                }
                if labels {
                    let text = ctx.resolve(Text("\(g.name)  \(Int(f * 100))%").font(.callout.weight(.medium)).foregroundColor(Theme.ink))
                    let gap = radius + 12 * u
                    if side < -0.1 { ctx.draw(text, at: CGPoint(x: tip.x - gap, y: tip.y), anchor: .trailing) }
                    else if side > 0.1 { ctx.draw(text, at: CGPoint(x: tip.x + gap, y: tip.y), anchor: .leading) }
                    else { ctx.draw(text, at: CGPoint(x: tip.x, y: tip.y - radius - 8 * u), anchor: .bottom) }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(goals.isEmpty ? "A seedling. No goals yet." : "Goal tree. " + goals.prefix(Self.limit).map { "\($0.name), \(Int(Self.fraction($0) * 100)) percent" }.joined(separator: ". "))
    }
}

/// App mark: a sprout whose flower is a coin.
struct Mark: View {
    var size: CGFloat
    var body: some View {
        Canvas { ctx, s in
            let w = s.width
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * w) }
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: w * 0.22), with: .color(Color(red: 0.09, green: 0.27, blue: 0.17)))
            var stem = Path()
            stem.move(to: p(0.5, 0.86)); stem.addLine(to: p(0.5, 0.38))
            ctx.stroke(stem, with: .color(Color(red: 0.86, green: 0.93, blue: 0.80)), style: StrokeStyle(lineWidth: w * 0.045, lineCap: .round))
            let light = Color(red: 0.56, green: 0.80, blue: 0.47), pale = Color(red: 0.76, green: 0.90, blue: 0.62)
            ctx.fill(leaf(at: p(0.32, 0.60), angle: 0.5, size: w * 0.40), with: .color(light))
            ctx.fill(leaf(at: p(0.68, 0.60), angle: -0.5, size: w * 0.40), with: .color(pale))
            let c = w * 0.135
            ctx.fill(Path(ellipseIn: CGRect(x: w * 0.5 - c, y: w * 0.28 - c, width: c * 2, height: c * 2)), with: .color(Color(red: 0.95, green: 0.74, blue: 0.27)))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
