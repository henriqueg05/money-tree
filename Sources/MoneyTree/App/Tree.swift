import MoneyCore
import MoneyUI
import SwiftUI

/// The tree is a chart. Each branch is a goal, each filled leaf a sixteenth of it saved,
/// and a gold coin means the goal is reached. It never grows for any other reason: new leaves
/// unfold and the coin drops once, when a goal has changed since the tree last showed it.
struct GoalTree: View {
    let goals: [Goal]
    var labels = false
    /// The figures shown for the branch under the pointer. The caller formats them, so hiding works.
    var figures: ((Goal) -> String)? = nil
    /// Called when a branch is clicked. Without it, clicks pass to whatever holds the tree.
    var open: ((Goal) -> Void)? = nil

    @MayMove private var mayMove
    @State private var pointer: CGPoint?
    @State private var grow: Growth?

    private static let slots = 16
    static let limit = 7

    /// What a branch shows. No amounts: only this is remembered between showings.
    private struct Shown: Equatable { var full: Int, reached: Bool }
    private struct Growth { var from: [UUID: Shown], start: Date }
    /// What was last shown, kept in memory only.
    @MainActor private static var seen: [UUID: Shown] = [:]

    private static func fraction(_ g: Goal) -> Double {
        g.targetCents > 0 ? min(1, max(0, Double(g.savedCents) / Double(g.targetCents))) : 0
    }

    private static func state(_ g: Goal) -> Shown {
        let f = fraction(g)
        return Shown(full: f > 0 ? max(1, Int(f * Double(slots))) : 0, reached: f >= 1)
    }

    private var current: [UUID: Shown] {
        Dictionary(goals.prefix(Self.limit).map { ($0.id, Self.state($0)) }, uniquingKeysWith: { a, _ in a })
    }

    /// Where everything sits, for drawing and for finding the branch under the pointer.
    private struct Shape {
        struct Branch { let start, control, tip: CGPoint; let side: Double }
        let size: CGSize
        let u: CGFloat, mid: CGFloat
        let base: CGPoint
        let crown: CGFloat, radius: CGFloat
        let branches: [Branch]

        init(size: CGSize, count n: Int) {
            self.size = size
            let u = size.height / 300, mid = size.width / 2
            self.u = u; self.mid = mid
            base = CGPoint(x: mid, y: 284 * u)
            let top = CGPoint(x: mid, y: 150 * u)
            // The trunk ends where its highest branch starts.
            crown = top.y + (n > 1 && n % 2 == 0 ? 58 * u / CGFloat(n - 1) : 0)
            let spread: Double = n == 1 ? 0 : n == 2 ? 42 : n == 3 ? 64 : 78
            radius = (n <= 4 ? 36 : 27) * u
            branches = (0..<n).map { i in
                let side = n == 1 ? 0 : Double(i) / Double(n - 1) * 2 - 1
                let a = side * spread * .pi / 180
                let start = CGPoint(x: mid, y: top.y + 58 * u * abs(side))
                let tip = CGPoint(x: start.x + sin(a) * 122 * u, y: start.y - cos(a) * 82 * u - 10 * u)
                return Branch(start: start, control: CGPoint(x: start.x + (tip.x - start.x) * 0.6, y: start.y - 6 * u),
                              tip: tip, side: side)
            }
        }

        /// The branch whose leaves or wood are under `p`.
        func branch(at p: CGPoint) -> Int? {
            var best: (index: Int, distance: CGFloat)?
            for (i, b) in branches.enumerated() {
                var d = hypot(p.x - b.tip.x, p.y - b.tip.y) - radius
                for step in 1...10 {
                    let t = CGFloat(step) / 10, r = 1 - t
                    let q = CGPoint(x: r * r * b.start.x + 2 * r * t * b.control.x + t * t * b.tip.x,
                                    y: r * r * b.start.y + 2 * r * t * b.control.y + t * t * b.tip.y)
                    d = min(d, hypot(p.x - q.x, p.y - q.y))
                }
                if d <= 10 * u, d < best?.distance ?? .infinity { best = (i, d) }
            }
            return best?.index
        }
    }

    var body: some View {
        GeometryReader { geo in
            let shown = Array(goals.prefix(Self.limit))
            let shape = Shape(size: geo.size, count: shown.count)
            let hovered = pointer.flatMap { shape.branch(at: $0) }
            // A slight parallax: the tree and the ground under it shift against each other.
            let shift = mayMove ? pointer.map { CGSize(width: $0.x / max(1, geo.size.width) - 0.5,
                                                       height: $0.y / max(1, geo.size.height) - 0.5) } ?? .zero : .zero
            ZStack {
                Canvas { ctx, _ in ground(ctx, shape) }
                    .offset(x: -2 * shift.width)
                TimelineView(.animation(paused: grow == nil)) { timeline in
                    let elapsed = grow.map { max(0, timeline.date.timeIntervalSince($0.start)) } ?? 0
                    ZStack {
                        Canvas { ctx, _ in trunk(ctx, shape) }
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, g in
                            let now = Self.state(g)
                            let old = mayMove ? grow?.from[g.id] ?? Self.seen[g.id] ?? now : now
                            Canvas { ctx, _ in branch(ctx, shape, shape.branches[i], g, now: now, old: old, elapsed: elapsed) }
                                // Lifted from where it leaves the trunk, so it stays attached.
                                .scaleEffect(hovered == i ? 1.06 : 1,
                                             anchor: UnitPoint(x: shape.branches[i].start.x / max(1, geo.size.width),
                                                               y: shape.branches[i].start.y / max(1, geo.size.height)))
                        }
                    }
                }
                .offset(x: 4 * shift.width, y: 2 * shift.height)
                if let i = hovered, let figures { callout(figures(shown[i]), shape, shape.branches[i]) }
            }
            .animation(mayMove ? .easeOut(duration: Theme.Motion.quick) : nil, value: pointer)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let p) = phase { pointer = p } else { pointer = nil }
            }
            .gesture(SpatialTapGesture().onEnded { tap in
                if let i = shape.branch(at: tap.location) { open?(shown[i]) }
            }, including: open == nil ? .subviews : .all)
        }
        .onAppear(perform: noteChange)
        .onChange(of: current) { noteChange() }
        .task(id: grow?.start) {
            guard grow != nil else { return }
            try? await Task.sleep(for: .seconds(Theme.Motion.slow + Theme.Motion.settle))
            if !Task.isCancelled { grow = nil }
        }
        .accessibilityElement()
        .accessibilityLabel(goals.isEmpty ? "A seedling. No goals yet." : "Goal tree. " + goals.prefix(Self.limit).map { "\($0.name), \(Int(Self.fraction($0) * 100)) percent" }.joined(separator: ". "))
    }

    /// Starts the one movement for what has grown since the last showing. A goal never shown
    /// before is only remembered.
    private func noteChange() {
        var from: [UUID: Shown] = [:]
        for (id, now) in current {
            if let last = Self.seen[id], now.full > last.full || (now.reached && !last.reached) { from[id] = last }
            Self.seen[id] = now
        }
        if mayMove && !from.isEmpty { grow = Growth(from: from, start: .now) }
    }

    private func ground(_ ctx: GraphicsContext, _ s: Shape) {
        let u = s.u
        ctx.fill(Path(ellipseIn: CGRect(x: s.mid - 100 * u, y: 276 * u, width: 200 * u, height: 18 * u)), with: .color(Theme.line))
    }

    private func trunk(_ ctx: GraphicsContext, _ s: Shape) {
        let u = s.u, mid = s.mid, base = s.base
        guard !s.branches.isEmpty else {
            // No goals yet: a seedling.
            var stem = Path()
            stem.move(to: base)
            stem.addQuadCurve(to: CGPoint(x: mid, y: 200 * u), control: CGPoint(x: mid + 8 * u, y: 240 * u))
            ctx.stroke(stem, with: .color(Theme.bark), style: StrokeStyle(lineWidth: 5 * u, lineCap: .round))
            ctx.fill(leaf(at: CGPoint(x: mid - 24 * u, y: 192 * u), angle: 0.45, size: 52 * u), with: .color(Theme.leaf))
            ctx.fill(leaf(at: CGPoint(x: mid + 24 * u, y: 188 * u), angle: -0.55, size: 52 * u), with: .color(Theme.leaf))
            return
        }
        var trunk = Path()
        trunk.move(to: CGPoint(x: mid - 15 * u, y: base.y))
        trunk.addQuadCurve(to: CGPoint(x: mid - 3 * u, y: s.crown), control: CGPoint(x: mid - 5 * u, y: 250 * u))
        trunk.addLine(to: CGPoint(x: mid + 3 * u, y: s.crown))
        trunk.addQuadCurve(to: CGPoint(x: mid + 15 * u, y: base.y), control: CGPoint(x: mid + 5 * u, y: 250 * u))
        trunk.closeSubpath()
        ctx.fill(trunk, with: .color(Theme.bark))
    }

    /// How far a movement of `Theme.Motion.settle` seconds has got, from 0 to 1.
    private static func progress(_ elapsed: Double, after delay: Double) -> Double {
        min(1, max(0, (elapsed - delay) / Theme.Motion.settle))
    }

    private func branch(_ ctx: GraphicsContext, _ s: Shape, _ b: Shape.Branch, _ g: Goal,
                        now: Shown, old: Shown, elapsed: Double) {
        let u = s.u, tip = b.tip, radius = s.radius
        var wood = Path()
        wood.move(to: b.start)
        wood.addQuadCurve(to: tip, control: b.control)
        ctx.stroke(wood, with: .color(Theme.bark), style: StrokeStyle(lineWidth: 5 * u, lineCap: .round))

        for k in 0..<Self.slots {
            let r = radius * (Double(k) + 0.7).squareRoot() / Double(Self.slots).squareRoot()
            let t = Double(k) * 2.39996
            let p = CGPoint(x: tip.x + cos(t) * r, y: tip.y + sin(t) * r * 0.9)
            let size = (s.branches.count <= 4 ? 19 : 15) * u
            // New leaves open one after another.
            var open = 1.0
            if k >= old.full && k < now.full {
                let step = (Theme.Motion.slow - Theme.Motion.settle) / Double(max(1, now.full - old.full - 1))
                let q = Self.progress(elapsed, after: Double(k - old.full) * step)
                open = 1 - (1 - q) * (1 - q)
            }
            if k >= now.full || open < 1 {
                ctx.stroke(leaf(at: p, angle: t, size: size), with: .color(Theme.soft.opacity(0.55)), lineWidth: 1)
            }
            if k < now.full && open > 0 {
                ctx.fill(leaf(at: p, angle: t - (1 - open) * 1.2, size: size * open),
                         with: .color(k % 3 == 0 ? Theme.sprout : Theme.leaf))
            }
        }
        if now.reached {
            // A new coin falls into place after the leaves.
            let q = old.reached ? 1 : Self.progress(elapsed, after: Theme.Motion.slow)
            if q > 0 {
                let c = 11 * u, y = tip.y - (1 - q * q) * 40 * u
                ctx.fill(Path(ellipseIn: CGRect(x: tip.x - c, y: y - c, width: c * 2, height: c * 2)), with: .color(Theme.gold))
            }
        }
        if labels {
            let text = ctx.resolve(Text("\(g.name)  \(Int(Self.fraction(g) * 100))%").font(.callout.weight(.medium)).foregroundColor(Theme.ink))
            let gap = radius + 12 * u
            if b.side < -0.1 { ctx.draw(text, at: CGPoint(x: tip.x - gap, y: tip.y), anchor: .trailing) }
            else if b.side > 0.1 { ctx.draw(text, at: CGPoint(x: tip.x + gap, y: tip.y), anchor: .leading) }
            else { ctx.draw(text, at: CGPoint(x: tip.x, y: tip.y - radius - 8 * u), anchor: .bottom) }
        }
    }

    private func callout(_ text: String, _ s: Shape, _ b: Shape.Branch) -> some View {
        let half: CGFloat = 90
        return Text(text).font(.callout).monospacedDigit().foregroundStyle(Theme.ink).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.boxRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.boxRadius).strokeBorder(Theme.line))
            .position(x: min(max(b.tip.x, half), max(half, s.size.width - half)),
                      y: min(b.tip.y + s.radius + 12, s.size.height - 14))
            .allowsHitTesting(false)
    }
}
