import SwiftUI

func leaf(at p: CGPoint, angle: CGFloat, size: CGFloat) -> Path {
    var l = Path()
    l.move(to: CGPoint(x: -size / 2, y: 0))
    l.addQuadCurve(to: CGPoint(x: size / 2, y: 0), control: CGPoint(x: 0, y: -size * 0.62))
    l.addQuadCurve(to: CGPoint(x: -size / 2, y: 0), control: CGPoint(x: 0, y: size * 0.62))
    return l.applying(CGAffineTransform(translationX: p.x, y: p.y).rotated(by: angle))
}

/// A leaf of the mark, from its stalk to its tip, in a square of side 1.
struct Blade: Shape {
    var base: CGPoint
    var tip: CGPoint
    /// How far the control points sit from the midrib: the leaf is half as wide.
    var fat: CGFloat
    var tint: [Color]

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let dx = tip.x - base.x, dy = tip.y - base.y, long = max(hypot(dx, dy), 0.001)
        let side = CGPoint(x: -dy / long * fat, y: dx / long * fat)
        let mid = CGPoint(x: (base.x + tip.x) / 2, y: (base.y + tip.y) / 2)
        func p(_ a: CGPoint) -> CGPoint { CGPoint(x: rect.minX + a.x * w, y: rect.minY + a.y * w) }
        var l = Path()
        l.move(to: p(base))
        l.addQuadCurve(to: p(tip), control: p(CGPoint(x: mid.x + side.x, y: mid.y + side.y)))
        l.addQuadCurve(to: p(base), control: p(CGPoint(x: mid.x - side.x, y: mid.y - side.y)))
        return l
    }

    func shading(in rect: CGRect) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: tint),
                        startPoint: CGPoint(x: rect.minX + base.x * rect.width, y: rect.minY + base.y * rect.width),
                        endPoint: CGPoint(x: rect.minX + tip.x * rect.width, y: rect.minY + tip.y * rect.width))
    }

    private static let deep = [Color(red: 0.17, green: 0.40, blue: 0.25), Color(red: 0.30, green: 0.59, blue: 0.34)]
    private static let light = [Color(red: 0.36, green: 0.65, blue: 0.36), Color(red: 0.62, green: 0.85, blue: 0.50)]
    private static let pale = [Color(red: 0.50, green: 0.75, blue: 0.42), Color(red: 0.82, green: 0.94, blue: 0.66)]

    /// The full mark, back to front.
    static let layers = [
        Blade(base: CGPoint(x: 0.50, y: 0.72), tip: CGPoint(x: 0.15, y: 0.26), fat: 0.30, tint: deep),
        Blade(base: CGPoint(x: 0.50, y: 0.72), tip: CGPoint(x: 0.85, y: 0.26), fat: 0.30, tint: deep),
        Blade(base: CGPoint(x: 0.50, y: 0.80), tip: CGPoint(x: 0.12, y: 0.55), fat: 0.30, tint: light),
        Blade(base: CGPoint(x: 0.50, y: 0.73), tip: CGPoint(x: 0.88, y: 0.48), fat: 0.30, tint: pale),
    ]
    /// Two broad leaves, for the sizes where four would blur into one.
    static let small = [
        Blade(base: CGPoint(x: 0.50, y: 0.82), tip: CGPoint(x: 0.08, y: 0.45), fat: 0.42, tint: light),
        Blade(base: CGPoint(x: 0.50, y: 0.82), tip: CGPoint(x: 0.92, y: 0.45), fat: 0.42, tint: pale),
    ]
}

/// App mark: layered leaves with a coin on top.
struct Mark: View {
    var size: CGFloat
    var body: some View {
        Canvas { ctx, s in
            let w = s.width
            let simple = w <= 40
            let all = CGRect(origin: .zero, size: s)
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * w) }
            func shadowed(_ draw: (inout GraphicsContext) -> Void) {
                ctx.drawLayer { layer in
                    if !simple { layer.addFilter(.shadow(color: Color(red: 0, green: 0.07, blue: 0.03).opacity(0.45), radius: w * 0.025, x: 0, y: w * 0.018)) }
                    draw(&layer)
                }
            }

            ctx.fill(Path(roundedRect: all, cornerRadius: w * 0.22),
                     with: .linearGradient(Gradient(colors: [Color(red: 0.14, green: 0.37, blue: 0.24), Color(red: 0.04, green: 0.17, blue: 0.11)]),
                                           startPoint: p(0.3, 0), endPoint: p(0.7, 1)))
            var stem = Path()
            stem.move(to: p(0.5, 0.87)); stem.addLine(to: p(0.5, 0.36))
            ctx.stroke(stem, with: .color(Color(red: 0.86, green: 0.93, blue: 0.80)), style: StrokeStyle(lineWidth: w * (simple ? 0.09 : 0.04), lineCap: .round))

            for blade in simple ? Blade.small : Blade.layers {
                shadowed { $0.fill(blade.path(in: all), with: blade.shading(in: all)) }
                if !simple {
                    var rib = Path()
                    rib.move(to: p(blade.base.x, blade.base.y))
                    rib.addLine(to: p(blade.base.x + (blade.tip.x - blade.base.x) * 0.78, blade.base.y + (blade.tip.y - blade.base.y) * 0.78))
                    ctx.stroke(rib, with: .color(Color(red: 0.07, green: 0.25, blue: 0.14).opacity(0.35)), style: StrokeStyle(lineWidth: w * 0.009, lineCap: .round))
                }
            }

            let r = w * (simple ? 0.18 : 0.155)
            let centre = p(0.5, simple ? 0.29 : 0.30)
            let coin = CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2)
            shadowed { layer in
                layer.fill(Path(ellipseIn: coin), with: .linearGradient(
                    Gradient(colors: [Color(red: 1.00, green: 0.86, blue: 0.45), Color(red: 0.90, green: 0.63, blue: 0.17)]),
                    startPoint: CGPoint(x: coin.minX, y: coin.minY), endPoint: CGPoint(x: coin.maxX, y: coin.maxY)))
            }
            if !simple {
                ctx.stroke(Path(ellipseIn: coin.insetBy(dx: r * 0.24, dy: r * 0.24)),
                           with: .color(Color(red: 1.00, green: 0.93, blue: 0.66).opacity(0.85)), lineWidth: w * 0.014)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
