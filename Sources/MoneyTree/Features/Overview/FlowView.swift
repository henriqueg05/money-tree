import MoneyCore
import MoneyUI
import SwiftUI

/// Whether the drawing covers one month or a calendar year.
enum FlowSpan: Hashable { case month, year }

/// One band of the drawing.
enum FlowBand: Hashable {
    case source(UUID?), smallerSources, fromSavings
    case use(UUID?), smallerUses, kept
}

/// What a band stands for and how wide it is.
private struct FlowItem: Identifiable {
    let band: FlowBand
    let cents: Int
    let title: String
    var id: FlowBand { band }
}

/// The money map: income on the left, what it went on in the middle, what was kept on the right.
/// Each band is as wide as its euros, on one scale.
struct FlowCard: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var shell: Shell
    let month: Date
    @Binding var span: FlowSpan
    @Binding var selected: FlowBand?

    var body: some View {
        let months = span == .year ? store.data.flowMonths(yearOf: month) : []
        let flow = span == .year ? MoneyFlow.sum(months.map(\.flow)) : store.data.moneyFlow(month: month)
        Card {
            HStack {
                Text("Money map, \(period)").font(.headline).foregroundStyle(Theme.ink)
                Spacer()
                Picker("Period", selection: $span) {
                    Text("Month").tag(FlowSpan.month)
                    Text("Year").tag(FlowSpan.year)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if flow.total == 0 {
                EmptyState(title: "Nothing to draw", text: "No money came in or went out in \(period). Transfers between your accounts are left out.")
            } else {
                HStack(spacing: 26) {
                    figure("In", flow.income)
                    figure("Out", flow.spent)
                    figure(flow.fromSavings > 0 ? "From earlier savings" : "Kept", flow.fromSavings > 0 ? flow.fromSavings : flow.kept)
                }
                FlowDrawing(left: left(flow), middle: middle(flow), keptCents: flow.kept, total: flow.total,
                            selected: selected, open: open)
                detail(flow, months)
            }
        }
    }

    private var period: String {
        span == .year ? month.formatted(.dateTime.year()) : monthName(month)
    }

    private func figure(_ label: String, _ cents: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).quiet()
            Amount(cents).font(Theme.figureRow).foregroundStyle(Theme.ink)
        }
    }

    // MARK: Bands

    private func name(_ category: UUID?) -> String { category.flatMap { store.category($0)?.name } ?? "No label" }

    private func items(_ list: [FlowAmount], band: (UUID?) -> FlowBand, rest: FlowBand) -> [FlowItem] {
        let parts = MoneyFlow.banded(list)
        var out = parts.shown.map { FlowItem(band: band($0.category), cents: $0.cents, title: name($0.category)) }
        if !parts.smaller.isEmpty {
            out.append(FlowItem(band: rest, cents: parts.smaller.reduce(0) { $0 + $1.cents }, title: smallerTitle(parts.smaller.count)))
        }
        return out
    }

    private func smallerTitle(_ count: Int) -> String { "\(count) smaller label\(count == 1 ? "" : "s")" }

    private func left(_ flow: MoneyFlow) -> [FlowItem] {
        var out = items(flow.sources, band: FlowBand.source, rest: .smallerSources)
        if flow.fromSavings > 0 { out.append(FlowItem(band: .fromSavings, cents: flow.fromSavings, title: "From earlier savings")) }
        return out
    }

    private func middle(_ flow: MoneyFlow) -> [FlowItem] { items(flow.uses, band: FlowBand.use, rest: .smallerUses) }

    // MARK: Clicks

    private func pick(_ category: UUID?) -> Derived.CategoryPick { category.map { .one($0) } ?? .missing }

    private func show(_ month: Date, _ category: Derived.CategoryPick) {
        shell.showTransactions(month: month, category: category, onlyPending: false)
    }

    /// A month's band opens its transactions. A year's, and the band of smaller labels, list below the drawing.
    private func open(_ band: FlowBand) {
        switch band {
        case .smallerSources, .smallerUses: selected = selected == band ? nil : band
        case _ where span == .year: selected = selected == band ? nil : band
        case .source(let id), .use(let id): show(month, pick(id))
        case .kept, .fromSavings: show(month, .any)
        }
    }

    // MARK: Below the drawing

    @ViewBuilder private func detail(_ flow: MoneyFlow, _ months: [FlowMonth]) -> some View {
        switch selected {
        case .smallerSources: smaller(flow.sources, band: FlowBand.source)
        case .smallerUses: smaller(flow.uses, band: FlowBand.use)
        case .source(let id) where span == .year: byMonth(name(id), months, pick(id), sign: false) { amount($0.flow.sources, id) }
        case .use(let id) where span == .year: byMonth(name(id), months, pick(id), sign: false) { amount($0.flow.uses, id) }
        case .kept where span == .year, .fromSavings where span == .year:
            byMonth("Kept", months, .any, sign: true) { $0.hasRows ? $0.net : nil }
        default:
            Text(span == .year ? "Click a band to see it month by month." : "Click a band to see its transactions.").quiet()
        }
    }

    private func amount(_ list: [FlowAmount], _ category: UUID?) -> Int? { list.first { $0.category == category }?.cents }

    @ViewBuilder private func smaller(_ list: [FlowAmount], band: @escaping (UUID?) -> FlowBand) -> some View {
        let rest = MoneyFlow.banded(list).smaller
        if !rest.isEmpty {
            Divider()
            Text(smallerTitle(rest.count)).font(.headline).foregroundStyle(Theme.ink)
            ForEach(rest, id: \.category) { a in
                row(name(a.category), a.cents, sign: false,
                    hint: span == .year ? "Shows it month by month" : "Shows these transactions") { open(band(a.category)) }
            }
        }
    }

    @ViewBuilder private func byMonth(_ title: String, _ months: [FlowMonth], _ category: Derived.CategoryPick, sign: Bool,
                                      cents: (FlowMonth) -> Int?) -> some View {
        let rows = months.compactMap { m in cents(m).map { (month: m.month, cents: $0) } }
        Divider()
        Text("\(title), month by month").font(.headline).foregroundStyle(Theme.ink)
        ForEach(rows, id: \.month) { r in
            row(monthName(r.month), r.cents, sign: sign, hint: "Shows these transactions") { show(r.month, category) }
        }
    }

    private func row(_ title: String, _ cents: Int, sign: Bool, hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Amount(cents, sign: sign).monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(store.money(cents, sign: sign))")
        .accessibilityHint(hint)
    }
}

// MARK: - The drawing

/// Where each piece of the drawing goes, from the top. Nodes are moved apart to make room for their
/// labels; only their positions change, never their thickness.
private struct FlowLayout {
    struct Node { let item: FlowItem; let top, height, trunk: CGFloat }

    static let plot: CGFloat = 320
    /// The least distance between the middles of two nodes of a column: a label's two lines.
    static let step: CGFloat = 40
    static let gap: CGFloat = 6

    let left, middle: [Node]
    let kept: Node?
    let trunkHeight, height: CGFloat

    init(left: [FlowItem], middle: [FlowItem], keptCents: Int, total: Int) {
        let scale = Self.plot / CGFloat(max(total, 1))
        func column(_ items: [FlowItem]) -> (nodes: [Node], end: CGFloat) {
            var out: [Node] = []
            var bottom: CGFloat = 0, center = -Self.step / 2, trunk: CGFloat = 0
            for item in items {
                let h = CGFloat(item.cents) * scale
                let top = max(out.isEmpty ? 0 : bottom + Self.gap, center + Self.step - h / 2)
                out.append(Node(item: item, top: top, height: h, trunk: trunk))
                bottom = top + h
                center = top + h / 2
                trunk += h
            }
            return (out, out.isEmpty ? 0 : max(bottom, center + Self.step / 2))
        }
        let l = column(left), m = column(middle)
        self.left = l.nodes
        self.middle = m.nodes
        trunkHeight = CGFloat(total) * scale
        var end = max(l.end, m.end, trunkHeight)
        if keptCents > 0 {
            let h = CGFloat(keptCents) * scale
            // Below everything in the middle column, so its band passes the labels.
            let top = max(m.end == 0 ? 0 : m.end + Self.gap, Self.step / 2 - h / 2)
            kept = Node(item: FlowItem(band: .kept, cents: keptCents, title: "Kept"), top: top, height: h,
                        trunk: trunkHeight - h)
            end = max(end, top + h, top + h / 2 + Self.step / 2)
        } else {
            kept = nil
        }
        height = end
    }
}

/// The columns of a drawing as wide as `width`.
private struct FlowColumns {
    static let node: CGFloat = 8
    static let leftLabel: CGFloat = 140, middleLabel: CGFloat = 140, rightLabel: CGFloat = 110
    let source, trunk, use, kept: CGFloat

    init(width: CGFloat) {
        source = Self.leftLabel + 8
        kept = width - Self.rightLabel - 8 - Self.node
        use = kept - Self.middleLabel - 18 - Self.node
        trunk = source + Self.node + (use - source - Self.node) * 0.4
    }
}

private struct FlowDrawing: View {
    @EnvironmentObject var store: Store
    @WantsContrast private var contrast
    let layout: FlowLayout
    let selected: FlowBand?
    let open: (FlowBand) -> Void

    init(left: [FlowItem], middle: [FlowItem], keptCents: Int, total: Int, selected: FlowBand?, open: @escaping (FlowBand) -> Void) {
        layout = FlowLayout(left: left, middle: middle, keptCents: keptCents, total: total)
        self.selected = selected
        self.open = open
    }

    private var all: [FlowLayout.Node] { layout.left + layout.middle + (layout.kept.map { [$0] } ?? []) }

    var body: some View {
        GeometryReader { geo in
            let x = FlowColumns(width: geo.size.width)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in draw(context, x) }
                    .gesture(SpatialTapGesture().onEnded { tap in
                        if let band = band(at: tap.location, x) { open(band) }
                    })
                ForEach(layout.left, id: \.item.band) { n in
                    label(n, width: FlowColumns.leftLabel, at: x.source - 8 - FlowColumns.leftLabel, alignment: .trailing)
                }
                ForEach(layout.middle, id: \.item.band) { n in
                    label(n, width: FlowColumns.middleLabel, at: x.use + FlowColumns.node + 8, alignment: .leading)
                }
                if let n = layout.kept {
                    label(n, width: FlowColumns.rightLabel, at: x.kept + FlowColumns.node + 8, alignment: .leading)
                }
            }
        }
        .frame(height: layout.height)
        .help("Click a band for more")
        // VoiceOver gets one button for each band instead of the drawing.
        .accessibilityRepresentation {
            VStack {
                ForEach(all, id: \.item.band) { n in
                    Button("\(spoken(n.item)), \(store.money(n.item.cents))") { open(n.item.band) }
                }
            }
        }
    }

    private func spoken(_ item: FlowItem) -> String {
        switch item.band {
        case .source, .smallerSources: "In, \(item.title)"
        case .use, .smallerUses: "Out, \(item.title)"
        case .kept, .fromSavings: item.title
        }
    }

    private func label(_ n: FlowLayout.Node, width: CGFloat, at x: CGFloat, alignment: HorizontalAlignment) -> some View {
        Button { open(n.item.band) } label: {
            VStack(alignment: alignment, spacing: 0) {
                Text(n.item.title).lineLimit(1).foregroundStyle(Theme.ink)
                Amount(n.item.cents).monospacedDigit().quiet()
            }
            .font(.callout)
            .fontWeight(n.item.band == selected ? .semibold : .regular)
            .frame(width: width, height: FlowLayout.step, alignment: Alignment(horizontal: alignment, vertical: .center))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(n.item.title)
        .position(x: x + width / 2, y: n.top + n.height / 2)
    }

    private func colour(_ band: FlowBand) -> Color {
        switch band {
        case .source, .smallerSources, .kept: Theme.leaf
        case .use, .smallerUses: Theme.bark
        case .fromSavings: Theme.clay
        }
    }

    /// A band from a height at one place to a height at another.
    private func ribbon(from a: CGPoint, to b: CGPoint, height: CGFloat) -> Path {
        let mid = (a.x + b.x) / 2
        return Path { p in
            p.move(to: a)
            p.addCurve(to: b, control1: CGPoint(x: mid, y: a.y), control2: CGPoint(x: mid, y: b.y))
            p.addLine(to: CGPoint(x: b.x, y: b.y + height))
            p.addCurve(to: CGPoint(x: a.x, y: a.y + height), control1: CGPoint(x: mid, y: b.y + height),
                       control2: CGPoint(x: mid, y: a.y + height))
            p.closeSubpath()
        }
    }

    /// The kept band bends down before the middle column and runs level past it.
    private func keptRibbon(_ n: FlowLayout.Node, _ x: FlowColumns) -> Path {
        let a = CGPoint(x: x.trunk + FlowColumns.node, y: n.trunk)
        let b = CGPoint(x: x.use + FlowColumns.node, y: n.top)
        let mid = (a.x + b.x) / 2
        return Path { p in
            p.move(to: a)
            p.addCurve(to: b, control1: CGPoint(x: mid, y: a.y), control2: CGPoint(x: mid, y: b.y))
            p.addLine(to: CGPoint(x: x.kept, y: b.y))
            p.addLine(to: CGPoint(x: x.kept, y: b.y + n.height))
            p.addLine(to: CGPoint(x: b.x, y: b.y + n.height))
            p.addCurve(to: CGPoint(x: a.x, y: a.y + n.height), control1: CGPoint(x: mid, y: b.y + n.height),
                       control2: CGPoint(x: mid, y: a.y + n.height))
            p.closeSubpath()
        }
    }

    private func ribbons(_ x: FlowColumns) -> [(band: FlowBand, path: Path)] {
        var out = layout.left.map { n in
            (n.item.band, ribbon(from: CGPoint(x: x.source + FlowColumns.node, y: n.top),
                                 to: CGPoint(x: x.trunk, y: n.trunk), height: n.height))
        }
        out += layout.middle.map { n in
            (n.item.band, ribbon(from: CGPoint(x: x.trunk + FlowColumns.node, y: n.trunk),
                                 to: CGPoint(x: x.use, y: n.top), height: n.height))
        }
        if let n = layout.kept { out.append((n.item.band, keptRibbon(n, x))) }
        return out
    }

    private func nodes(_ x: FlowColumns) -> [(band: FlowBand, rect: CGRect)] {
        func rect(_ n: FlowLayout.Node, _ at: CGFloat) -> (FlowBand, CGRect) {
            (n.item.band, CGRect(x: at, y: n.top, width: FlowColumns.node, height: n.height))
        }
        return layout.left.map { rect($0, x.source) } + layout.middle.map { rect($0, x.use) }
            + (layout.kept.map { [rect($0, x.kept)] } ?? [])
    }

    private func draw(_ context: GraphicsContext, _ x: FlowColumns) {
        for r in ribbons(x) {
            context.fill(r.path, with: .color(colour(r.band).opacity(r.band == selected ? 0.65 : 0.35)))
            if contrast { context.stroke(r.path, with: .color(Theme.ink), lineWidth: 1) }
        }
        for n in nodes(x) {
            context.fill(Path(n.rect), with: .color(colour(n.band)))
            if contrast { context.stroke(Path(n.rect), with: .color(Theme.ink), lineWidth: 1) }
        }
        let trunk = Path(CGRect(x: x.trunk, y: 0, width: FlowColumns.node, height: layout.trunkHeight))
        context.fill(trunk, with: .color(Theme.soft))
    }

    /// The band under a click, on its ribbon or its node.
    private func band(at point: CGPoint, _ x: FlowColumns) -> FlowBand? {
        ribbons(x).first { $0.path.contains(point) }?.band
            ?? nodes(x).first { $0.rect.insetBy(dx: -3, dy: -2).contains(point) }?.band
    }
}

/// The year stepper that takes the month picker's place while a year is shown. No year after this one.
struct YearPicker: View {
    @Binding var month: Date

    private func move(_ n: Int) {
        if let new = Calendar.current.date(byAdding: .year, value: n, to: month) { month = min(new, .now) }
    }

    var body: some View {
        HStack(spacing: 8) {
            Button { move(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Previous year")
            Text(month.formatted(.dateTime.year())).frame(width: 130)
            Button { move(1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Next year")
                .disabled(Calendar.current.isDate(month, equalTo: .now, toGranularity: .year))
        }
    }
}
