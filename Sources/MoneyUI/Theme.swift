import SwiftUI

// Look: a tree in daylight and at night. Colour carries meaning: leaf for your figures and money in,
// bark for money out, gold only for a goal reached, clay for "look at this".
public enum Theme {
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
    public static let paper = adaptive(0xF3F6F0, 0x0F1612)
    public static let card = adaptive(0xFFFFFF, 0x18211B)
    public static let side = adaptive(0xE3EADF, 0x0A100C)
    public static let line = adaptive(0xD6DFD2, 0x2B382F)
    public static let ink = adaptive(0x15241B, 0xE9F1EA)
    public static let soft = adaptive(0x566359, 0xA0B0A4)
    public static let leaf = adaptive(0x25663B, 0x7CCB8B)
    public static let sprout = adaptive(0x5C9E4A, 0xA9DE86)
    public static let bark = adaptive(0xA87B4B, 0xB08A5E)
    public static let gold = adaptive(0xE3A91F, 0xF2C04A)
    public static let clay = adaptive(0xA9431E, 0xF2936B)
    public static let green = leaf

    // MARK: Fonts

    private static func figure(_ size: CGFloat) -> Font { .system(size: size, weight: .medium, design: .serif).monospacedDigit() }
    /// Large figures, from the one in a list row to the net worth.
    public static let figureRow = figure(18)
    public static let figureStat = figure(21)
    public static let figureCard = figure(26)
    public static let figureTotal = figure(38)
    public static let figureHero = figure(50)
    public static let pageTitle = Font.system(size: 26, weight: .semibold, design: .serif)
    public static let sheetTitle = Font.system(size: 22, weight: .semibold, design: .serif)
    /// A key, or part of one.
    public static let keyText = Font.system(.body, design: .monospaced)

    // MARK: Spacing and corners

    /// Around a screen.
    public static let pageInset: CGFloat = 26
    /// Between the parts of a screen.
    public static let sectionSpacing: CGFloat = 18
    public static let cardSpacing: CGFloat = 12
    public static let cardInset: CGFloat = 18
    /// Above and below a row of a list.
    public static let rowInset: CGFloat = 4
    /// Left free at the end of what scrolls, so that the floating bar never covers the last rows.
    public static let barRoom: CGFloat = 72
    /// The edge of a floating piece that is solid.
    public static let edge = soft.opacity(0.5)

    // Corners step down together from the window's: an inner corner is the outer one minus the space between.
    public static let windowRadius: CGFloat = 24
    /// Between the window's edge and a panel that floats in it.
    public static let panelInset: CGFloat = 8
    public static let panelRadius = windowRadius - panelInset
    public static let cardRadius = panelRadius - 4
    public static let controlRadius = panelRadius - panelInset
    public static let boxRadius = controlRadius

    // MARK: Depth and light

    /// Under floating pieces only.
    static let shadow = Color.black.opacity(0.16)
    static let shadowRadius: CGFloat = 8
    /// The top edge of a card in the dark.
    static let highlight = Color.white.opacity(0.09)
    /// The strongest the light behind the window ever is. Text on it was checked against these.
    static let leafLight = 0.06
    static let goldLight = 0.04

    // MARK: Motion

    /// Seconds. Ask `MayMove` before using any of them.
    public enum Motion {
        public static let quick = 0.15
        public static let settle = 0.3
        public static let slow = 0.6
    }
}

/// The only place that asks which system this is. With a shape, `content` gets glass in that shape,
/// or a solid surface before there was glass. Without one, `content` holds neighbouring glass pieces.
struct LiquidGlass<Content: View, S: Shape>: View {
    let shape: S?
    let spacing: CGFloat?
    let content: Content

    var body: some View {
        if #available(macOS 26, iOS 26, *) {
            if let shape {
                content.glassEffect(.regular, in: shape)
            } else {
                GlassEffectContainer(spacing: spacing) { content }
            }
        } else if let shape {
            // No glass here: a solid surface.
            content.background {
                shape.fill(Theme.side).shadow(color: Theme.shadow, radius: Theme.shadowRadius, y: 2)
                shape.stroke(Theme.edge)
            }
        } else {
            content
        }
    }
}
