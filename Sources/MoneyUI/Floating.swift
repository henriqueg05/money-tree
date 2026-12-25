import SwiftUI

// The surface of what floats over the window: sidebar, bars, never cards, tables, charts or figures,
// and never one on top of another.

public extension View {
    /// Glass in `shape`. Solid with Reduce Transparency, with a clear border with Increase Contrast.
    func floating(in shape: some InsettableShape) -> some View { modifier(FloatingSurface(shape: shape)) }
}

/// Holds floating pieces that are neighbours, so that their glass is drawn together.
public struct FloatingGroup<Content: View>: View {
    let spacing: CGFloat?
    let content: Content
    public init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing; self.content = content()
    }
    public var body: some View {
        LiquidGlass(shape: Rectangle?.none, spacing: spacing, content: content)
    }
}

private struct FloatingSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    @SeesThrough private var seesThrough
    @WantsContrast private var wantsContrast

    func body(content: Content) -> some View {
        Group {
            if seesThrough {
                LiquidGlass(shape: shape, spacing: nil, content: content)
            } else {
                content.background {
                    shape.fill(Theme.side).shadow(color: Theme.shadow, radius: Theme.shadowRadius, y: 2)
                    // Clipped, not strokeBorder: that leaves a short line at both ends of a capsule.
                    shape.stroke(Theme.edge, lineWidth: 2).clipShape(shape)
                }
            }
        }
        .overlay {
            if wantsContrast { shape.stroke(Theme.soft, lineWidth: 2).clipShape(shape).allowsHitTesting(false) }
        }
    }
}
