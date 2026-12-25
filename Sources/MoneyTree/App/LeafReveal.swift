import MoneyUI
import SwiftUI

/// Lies over the window. When it opens, the mark's leaves part and uncover it.
/// Only decoration: it takes no clicks or keys and holds no data, and the window below is already live.
struct LeafReveal: View {
    var open: Bool
    @MayMove private var mayMove
    /// True once the leaves have left, or when there was never anything to uncover.
    @State private var parted: Bool

    init(open: Bool) {
        self.open = open
        _parted = State(initialValue: open)
    }

    var body: some View {
        GeometryReader { area in
            let side = min(area.size.width, area.size.height) * 1.15
            let moving = mayMove
            ZStack {
                ForEach(Array(Blade.layers.enumerated()), id: \.offset) { _, blade in
                    // Each leaf goes to the side it points to.
                    let way: CGFloat = blade.tip.x < blade.base.x ? -1 : 1
                    blade.fill(LinearGradient(colors: blade.tint, startPoint: UnitPoint(x: blade.base.x, y: blade.base.y), endPoint: UnitPoint(x: blade.tip.x, y: blade.tip.y)))
                        .frame(width: side, height: side)
                        .rotationEffect(.degrees(parted && moving ? way * 35 : 0), anchor: .bottom)
                        .offset(x: parted && moving ? way * area.size.width * 0.6 : 0)
                }
            }
            .frame(width: area.size.width, height: area.size.height)
            // Animated only on the way out, so that closing again is at once.
            .animation(parted ? .easeOut(duration: Theme.Motion.slow) : nil, value: parted)
            .opacity(parted ? 0 : 1)
            .animation(parted ? .easeIn(duration: Theme.Motion.slow) : nil, value: parted)
        }
        .opacity(open ? 1 : 0)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: open) { parted = open }
    }
}
