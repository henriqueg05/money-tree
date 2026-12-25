import SwiftUI

/// The paper behind the window, with a little light on it as through leaves. It follows the hour of
/// the day and never moves. Plain paper with Increase Contrast.
public struct CanopyLight: View {
    @WantsContrast private var wantsContrast
    public init() {}

    public var body: some View {
        TimelineView(.periodic(from: Calendar.current.dateInterval(of: .hour, for: .now)?.start ?? .now, by: 3600)) { time in
            let hour = Calendar.current.component(.hour, from: time.date)
            Canvas { ctx, size in
                guard !wantsContrast else { return }
                // 0 at six in the morning, 1 at eight in the evening, held there through the night.
                let day = min(1, max(0, Double(hour - 6) / 14))
                let night = hour < 7 || hour >= 20
                let low = hour < 10 || hour >= 17
                // Never above 1, so that Theme's strengths stay the most there is.
                let leaf = Theme.leafLight * (night ? 0.7 : 1)
                let gold = Theme.goldLight * (night ? 0.4 : low ? 1 : 0.7)
                func light(_ color: Color, _ strength: Double, x: Double, y: Double, radius: Double) {
                    let centre = CGPoint(x: size.width * x, y: size.height * y)
                    let r = max(size.width, size.height) * radius
                    ctx.fill(Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2)),
                             with: .radialGradient(Gradient(colors: [color.opacity(strength), color.opacity(0)]),
                                                   center: centre, startRadius: 0, endRadius: r))
                }
                light(Theme.leaf, leaf, x: 0.08 + 0.2 * day, y: 0.05, radius: 0.55)
                light(Theme.gold, gold, x: 0.15 + 0.75 * day, y: low ? 0.25 : 0, radius: 0.45)
                light(Theme.leaf, leaf, x: 0.95 - 0.2 * day, y: 0.95, radius: 0.5)
            }
        }
        .background(Theme.paper)
        .accessibilityHidden(true)
    }
}
