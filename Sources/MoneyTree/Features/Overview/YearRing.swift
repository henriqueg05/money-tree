import MoneyCore
import MoneyUI
import SwiftUI

/// The year of the picked month as twelve segments around its net result. A click on one goes to that month.
struct YearRing: View {
    @EnvironmentObject var store: Store
    @WantsContrast private var contrast
    @Binding var month: Date

    private static let size = CGSize(width: 300, height: 262)
    private static let outer: CGFloat = 104, inner: CGFloat = 76, names: CGFloat = 120
    private var centre: CGPoint { CGPoint(x: Self.size.width / 2, y: Self.size.height / 2) }

    var body: some View {
        let months = store.data.flowMonths(yearOf: month)
        let net = months.reduce(0) { $0 + $1.net }
        let year = month.formatted(.dateTime.year())
        ZStack {
            Canvas { context, _ in draw(context, months) }
                .gesture(SpatialTapGesture().onEnded { tap in
                    if let n = segment(at: tap.location), months.indices.contains(n), Self.opens(months[n]) { go(months[n]) }
                })
            ForEach(Array(months.enumerated()), id: \.offset) { n, m in
                let picked = isPicked(m)
                Text(m.month.formatted(.dateTime.month(.abbreviated)))
                    .font(.caption).fontWeight(picked ? .bold : .regular)
                    .foregroundStyle(picked ? Theme.ink : Theme.soft)
                    .position(point(angle: Angle.degrees(Double(n) * 30 - 75), radius: Self.names))
                    .allowsHitTesting(false)
            }
            VStack(spacing: 2) {
                Text(year).quiet()
                Amount(net, sign: true).font(Theme.figureStat).foregroundStyle(net >= 0 ? Theme.leaf : Theme.clay)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text("in less out").font(.caption).quiet()
            }
            .frame(width: Self.inner * 2 - 12)
            .allowsHitTesting(false)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .frame(maxWidth: .infinity)
        .help("Click a month to see it")
        // VoiceOver gets the year's result and one button for each month that has one.
        .accessibilityRepresentation {
            VStack {
                Text("\(year): in less out \(store.money(net, sign: true))")
                ForEach(months.filter(Self.opens), id: \.month) { m in
                    Button("\(monthName(m.month)): in less out \(store.money(m.net, sign: true))") { go(m) }
                        .accessibilityHint("Goes to this month")
                }
            }
        }
    }

    /// A month that has not come, or has no rows, is quiet and cannot be clicked.
    private static func opens(_ m: FlowMonth) -> Bool { m.hasRows && m.month <= .now }

    private func go(_ m: FlowMonth) { month = m.month }

    private func isPicked(_ m: FlowMonth) -> Bool { Calendar.current.isDate(m.month, equalTo: month, toGranularity: .month) }

    private func point(angle: Angle, radius: CGFloat) -> CGPoint {
        CGPoint(x: centre.x + radius * CGFloat(cos(angle.radians)), y: centre.y + radius * CGFloat(sin(angle.radians)))
    }

    /// January starts at the top, and the months go round clockwise.
    private func path(_ n: Int) -> Path {
        let start = Angle.degrees(Double(n) * 30 - 90 + 1), end = Angle.degrees(Double(n + 1) * 30 - 90 - 1)
        return Path { p in
            p.addArc(center: centre, radius: Self.outer, startAngle: start, endAngle: end, clockwise: false)
            p.addArc(center: centre, radius: Self.inner, startAngle: end, endAngle: start, clockwise: true)
            p.closeSubpath()
        }
    }

    private func draw(_ context: GraphicsContext, _ months: [FlowMonth]) {
        for (n, m) in months.enumerated() {
            let shape = path(n)
            context.fill(shape, with: .color(!Self.opens(m) ? Theme.line : m.net >= 0 ? Theme.leaf : Theme.bark))
            if contrast { context.stroke(shape, with: .color(Theme.ink), lineWidth: 1) }
            if isPicked(m) { context.stroke(shape, with: .color(Theme.ink), lineWidth: 2.5) }
        }
    }

    private func segment(at p: CGPoint) -> Int? {
        let dx = p.x - centre.x, dy = p.y - centre.y
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance >= Self.inner, distance <= Self.outer else { return nil }
        let degrees = (atan2(Double(dy), Double(dx)) * 180 / .pi + 450).truncatingRemainder(dividingBy: 360)
        return Int(degrees / 30)
    }
}
