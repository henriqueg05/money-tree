import Charts
import MoneyCore
import MoneyUI
import SwiftUI

/// The two things Overview can show.
enum OverviewPart: Hashable { case summary, flow }

/// What the owner has, what needs him, and where the money went.
struct OverviewScreen: View {
    @EnvironmentObject var store: Store
    @State private var month: Date
    @State private var shown: OverviewPart
    @State private var span: FlowSpan
    @State private var band: FlowBand?
    var go: (String) -> Void

    init(go: @escaping (String) -> Void = { _ in }, shown: OverviewPart = .summary, span: FlowSpan = .month,
         band: FlowBand? = nil, month: Date = .now) {
        self.go = go
        _shown = State(initialValue: shown)
        _span = State(initialValue: span)
        _band = State(initialValue: band)
        _month = State(initialValue: month)
    }

    var body: some View {
        let d = store.data
        Page(title: "Overview") {
            if !d.accounts.isEmpty {
                Picker("View", selection: $shown) {
                    Text("Summary").tag(OverviewPart.summary)
                    Text("Flow").tag(OverviewPart.flow)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if shown == .flow && span == .year && !d.accounts.isEmpty { YearPicker(month: $month) } else { MonthPicker(month: $month) }
        } content: {
            if d.accounts.isEmpty {
                Card(title: "Start with one account") {
                    Text("Add your Montepio account, then import a statement. The rest of the app fills itself in from there.")
                        .quiet()
                    Button("Add an account") { go("Accounts") }.buttonStyle(.borderedProminent)
                }
            } else if shown == .flow {
                FlowCard(month: month, span: $span, selected: $band)
                    .onChange(of: month) { _, _ in band = nil }
                    .onChange(of: span) { _, _ in band = nil }
            } else {
                // Where the tree does not fit beside the figures, it goes below what needs the owner.
                ViewThatFits(in: .horizontal) {
                    VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                        HStack(alignment: .center, spacing: 18) {
                            figures
                            Spacer(minLength: 0)
                            tree
                        }
                        NeedsCard(go: go)
                    }
                    VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                        figures
                        NeedsCard(go: go)
                        tree.frame(maxWidth: .infinity)
                    }
                }

                HStack(alignment: .top, spacing: 18) {
                    Card(title: "Accounts") {
                        ForEach(d.accounts) { a in
                            HStack(alignment: .firstTextBaseline) { Text(a.name); Spacer(); Balances(account: a) }
                        }
                        if !d.holdings.isEmpty {
                            HStack { Text("Investments"); Spacer(); Amount(d.investedCents).monospacedDigit() }
                        }
                    }.frame(width: 300)
                    Card(title: "Net worth over time") { WorthChart() }
                }.fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .top, spacing: 18) {
                    Card(title: "Six months, in and out") { SixMonths(month: month) }
                    Card(title: "Where it went") { TopCategories(month: month) }.frame(width: 340)
                }.fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .top, spacing: 18) {
                    Card(title: "Next charges") { nextCharges }
                    Card(title: "The year") { YearRing(month: $month) }.frame(width: 340)
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var figures: some View {
        let totals = store.derived.month(month)
        let income = totals.income, spent = totals.spent
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Net worth today").quiet()
                Amount(store.derived.netWorthCents).font(Theme.figureHero).foregroundStyle(Theme.ink)
            }
            HStack(spacing: 26) {
                stat("In", income, Theme.leaf)
                stat("Out", spent, Theme.ink)
                stat("Kept", income - spent, income >= spent ? Theme.leaf : Theme.clay)
            }
        }
        .fixedSize()
    }

    private var tree: some View {
        Button { go("Goals") } label: {
            GoalTree(goals: store.data.goals, labels: true,
                     figures: { "\(store.money($0.savedCents)) of \(store.money($0.targetCents))" })
                .frame(width: 520, height: 200).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Open goals")
    }

    private struct Upcoming: Identifiable {
        let id: String
        let name: String
        let date: Date
        let monthOnly: Bool
        let cents: Int
    }

    /// Subscriptions no regular cost covers, and the costs still to pay within 30 days, at the owner's part.
    private var upcoming: [Upcoming] {
        let data = store.data
        var list = data.regularItems().compactMap { item -> Upcoming? in
            guard case .subscription(let s) = item, s.active, s.expects(s.next) else { return nil }
            return Upcoming(id: item.id, name: s.name, date: s.next, monthOnly: false, cents: s.cents)
        }
        let names = Dictionary(data.regularCosts.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let end = Calendar.current.date(byAdding: .day, value: 30, to: .now)!
        list += data.costBook(pending: true).due(from: .distantPast, to: end).filter { $0.myCents > 0 }.map {
            Upcoming(id: "\($0.costID) \($0.date)", name: names[$0.costID] ?? "", date: $0.date, monthOnly: $0.monthOnly,
                     cents: $0.myCents)
        }
        return list.sorted { ($0.date, $0.name) < ($1.date, $1.name) }
    }

    @ViewBuilder private var nextCharges: some View {
        let charges = store.derived.charges()
        let list = upcoming
        if list.isEmpty { Text("Nothing regular found yet. It takes three charges to spot one.").quiet() }
        ForEach(list.prefix(4)) { item in
            HStack {
                Text(item.name)
                Spacer()
                Text(item.date.formatted(item.monthOnly ? .dateTime.month(.wide) : .dateTime.day().month())).quiet()
                Amount(item.cents).monospacedDigit().frame(width: 90, alignment: .trailing)
            }
        }
        if !list.isEmpty {
            Divider()
            HStack {
                Text("Left after 30 days of regular charges").quiet()
                Spacer()
                Amount(charges.left).font(.body.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(charges.left < 0 ? Theme.clay : Theme.leaf)
            }
        }
    }

    private func stat(_ label: String, _ cents: Int, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).quiet()
            Amount(cents).font(Theme.figureStat).foregroundStyle(color)
        }
    }
}

/// At most four lines, each with one action.
private struct NeedsCard: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var shell: Shell
    let go: (String) -> Void

    var body: some View {
        let copyDue = !store.isDemo && store.data.copyIsDue()
        let needs = OverviewNeeds.shown(store.derived.needsYou(), copyDue: copyDue)
        Card(title: "Needs you") {
            ForEach(Array(needs.enumerated()), id: \.offset) { _, need in line(need) }
            ForEach(Features.all, id: \.name) { $0.overviewNotice(go: go) }
            if needs.isEmpty && !copyDue && !Features.all.contains(where: { $0.hasNeeds(store) }) { Text("Nothing needs you today.").quiet() }
        }
    }

    private func line(_ need: Need) -> some View {
        let (text, button) = words(need)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            Button(button) {
                switch OverviewNeeds.action(for: need) {
                case .screen(let name): go(name)
                case .transactions(let month, let category, let onlyPending):
                    shell.showTransactions(month: month, category: category, onlyPending: onlyPending)
                }
            }
            .buttonStyle(.link)
            .accessibilityLabel("\(button): \(text)")
            if case .unlabelled = need, VaultData.offersLabelAll(merchants: store.derived.waitingMerchants) {
                Button("Suggest labels for all (\(store.derived.waitingMerchants))") { shell.showLabelSuggestions() }
                    .buttonStyle(.link)
            }
        }
    }

    private func words(_ need: Need) -> (String, String) {
        switch need {
        case .unlabelled(let n):
            ("\(n) row\(n == 1 ? " has" : "s have") no label.", "Review by merchant")
        case .stalePending(let n):
            ("\(n) payment\(n == 1 ? " has" : "s have") been pending for more than two weeks.", "Show")
        case .balanceMismatch(let id, let difference):
            ("\(store.account(id)?.name ?? "An account"): the app has \(store.money(abs(difference))) \(difference > 0 ? "more" : "less") than the bank.",
             "Open accounts")
        case .consent(let days):
            (days == 0 ? "The bank's consent has ended." : "The bank's consent ends in \(days) day\(days == 1 ? "" : "s").", "Open accounts")
        case .overBudget(let id, let over):
            ("\(store.category(id)?.name ?? "A category") is \(store.money(over)) over its budget.", "Show")
        case .priceRise(let name, let from, let to):
            ("\(name) went from \(store.money(from)) to \(store.money(to)).", "Open subscriptions")
        }
    }
}

extension Array where Element == WorthPoint {
    /// The point closest in time to `date`, the earlier one when two are as close.
    func nearest(to date: Date) -> WorthPoint? {
        self.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }
}

/// Uncovers a chart's plot once, when it appears.
private struct DrawsIn: ViewModifier {
    let from: UnitPoint
    let id: String
    /// Charts already drawn in during this run.
    @MainActor private static var seen: Set<String> = []
    @MayMove private var mayMove
    @State private var drawn = false

    func body(content: Content) -> some View {
        let done = drawn || !mayMove || Self.seen.contains(id)
        content
            .chartPlotStyle { plot in
                plot.mask {
                    // A little wider than the plot, so a line along its edge keeps its full width.
                    Rectangle().padding(-4).scaleEffect(x: done || from != .leading ? 1 : 0, y: done || from != .bottom ? 1 : 0, anchor: from)
                        .animation(mayMove ? .easeOut(duration: Theme.Motion.slow) : nil, value: done)
                }
            }
            .onAppear { drawn = true; Self.seen.insert(id) }
    }
}

/// The figures beside a chart's crosshair.
private struct Readout: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).quiet()
            Text(value).font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(Theme.ink)
        }
        .fixedSize()
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.boxRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.boxRadius).strokeBorder(Theme.line))
    }
}

/// The upright line of a crosshair, with the readout at the top, kept inside the chart.
private struct Crosshair: View {
    let x: CGFloat
    let plot: CGRect
    let width: CGFloat
    let readout: Readout

    var body: some View {
        let half: CGFloat = 90
        ZStack {
            Path { p in p.move(to: CGPoint(x: x, y: plot.minY)); p.addLine(to: CGPoint(x: x, y: plot.maxY)) }
                .stroke(Theme.soft, lineWidth: 1)
            readout.position(x: Swift.min(Swift.max(x, half), Swift.max(half, width - half)), y: plot.minY + 20)
        }
    }
}

/// Accounts, and each investment from the first price known of it.
private struct WorthChart: View {
    @EnvironmentObject var store: Store
    /// Months shown, with 0 for all of them.
    @State private var span = 12
    @State private var pointer: CGPoint?

    var body: some View {
        let points = store.derived.netWorthHistory(months: span == 0 ? nil : span)
        Picker("Period", selection: $span) {
            Text("3 months").tag(3)
            Text("12 months").tag(12)
            Text("All").tag(0)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        if points.count < 2 {
            EmptyState(title: "No history yet", text: "The line starts once there are transactions from an earlier month.")
        } else {
            Chart(points, id: \.date) { p in
                LineMark(x: .value("Date", p.date), y: .value("Euros", Double(p.cents) / 100))
                    .foregroundStyle(Theme.leaf)
            }
            // The system's grey for axis labels is too faint on a card.
            .chartXAxis { AxisMarks { _ in AxisGridLine(); AxisTick(); AxisValueLabel().foregroundStyle(Theme.soft) } }
            .chartYAxis {
                if !store.amountsHidden { AxisMarks { _ in AxisGridLine(); AxisValueLabel().foregroundStyle(Theme.soft) } }
            }
            .accessibilityHidden(store.amountsHidden)
            .modifier(DrawsIn(from: .leading, id: "worth"))
            .onContinuousHover { phase in
                if case .active(let p) = phase { pointer = p } else { pointer = nil }
            }
            .chartOverlay { chart in
                GeometryReader { geo in
                    if !store.amountsHidden, let pointer, let frame = chart.plotFrame {
                        let plot = geo[frame]
                        if plot.contains(pointer), let date = chart.value(atX: pointer.x - plot.minX, as: Date.self),
                           let p = points.nearest(to: date), let x = chart.position(forX: p.date),
                           let y = chart.position(forY: Double(p.cents) / 100) {
                            Crosshair(x: plot.minX + x, plot: plot, width: geo.size.width,
                                      readout: Readout(title: p.date.formatted(.dateTime.day().month().year()), value: store.money(p.cents)))
                            Circle().fill(Theme.leaf).frame(width: 7, height: 7).position(x: plot.minX + x, y: plot.minY + y)
                        }
                    }
                }
                .allowsHitTesting(false)
            }
            .frame(minHeight: 150)
            if !store.data.holdings.isEmpty {
                Text("Investments count from their first known price. One without a price is not in the line.").quiet()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A click on a month opens its transactions.
private struct SixMonths: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var shell: Shell
    let month: Date
    @State private var pointer: CGPoint?

    private var months: [Date] {
        (0..<6).reversed().compactMap { Calendar.current.date(byAdding: .month, value: -$0, to: month) }
    }
    private func label(_ m: Date) -> String { m.formatted(.dateTime.month(.abbreviated)) }
    private func open(_ m: Date) { shell.showTransactions(month: m, category: .any, onlyPending: false) }

    var body: some View {
        Chart(months, id: \.self) { m in
            BarMark(x: .value("Month", label(m)), y: .value("Euros", Double(store.derived.month(m).income) / 100))
                .foregroundStyle(by: .value("Flow", "In")).position(by: .value("Flow", "In"))
            BarMark(x: .value("Month", label(m)), y: .value("Euros", Double(store.derived.month(m).spent) / 100))
                .foregroundStyle(by: .value("Flow", "Out")).position(by: .value("Flow", "Out"))
        }
        .chartForegroundStyleScale(["In": Theme.green, "Out": Theme.bark])
        .chartXAxis { AxisMarks { _ in AxisGridLine(); AxisTick(); AxisValueLabel().foregroundStyle(Theme.soft) } }
        .chartYAxis {
            if !store.amountsHidden { AxisMarks { _ in AxisGridLine(); AxisValueLabel().foregroundStyle(Theme.soft) } }
        }
        .chartLegend {
            HStack(spacing: 12) {
                ForEach([("In", Theme.green), ("Out", Theme.bark)], id: \.0) { name, color in
                    HStack(spacing: 4) {
                        Circle().fill(color).frame(width: 8, height: 8)
                        Text(name).font(.caption).quiet()
                    }
                }
            }
        }
        .chartGesture { chart in
            SpatialTapGesture().onEnded { tap in
                if let name = chart.value(atX: tap.location.x, as: String.self), let m = months.first(where: { label($0) == name }) {
                    open(m)
                }
            }
        }
        .help("Click a month to see its transactions")
        .modifier(DrawsIn(from: .bottom, id: "months"))
        .onContinuousHover { phase in
            if case .active(let p) = phase { pointer = p } else { pointer = nil }
        }
        .chartOverlay { chart in
            GeometryReader { geo in
                if !store.amountsHidden, let pointer, let frame = chart.plotFrame {
                    let plot = geo[frame]
                    if plot.contains(pointer), let name = chart.value(atX: pointer.x - plot.minX, as: String.self),
                       let m = months.first(where: { label($0) == name }), let x = chart.position(forX: name) {
                        let totals = store.derived.month(m)
                        Crosshair(x: plot.minX + x, plot: plot, width: geo.size.width,
                                  readout: Readout(title: monthName(m),
                                                   value: "In \(store.money(totals.income)) · Out \(store.money(totals.spent))"))
                    }
                }
            }
            .allowsHitTesting(false)
        }
        .frame(minHeight: 210)
        // VoiceOver gets one button for each month instead of the bars.
        .accessibilityRepresentation {
            VStack {
                ForEach(months, id: \.self) { m in
                    let totals = store.derived.month(m)
                    Button("\(monthName(m)): in \(store.money(totals.income)), out \(store.money(totals.spent))") { open(m) }
                        .accessibilityHint("Shows these transactions")
                }
            }
        }
    }
}

struct TopCategories: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var shell: Shell
    let month: Date

    var body: some View {
        let list = OverviewNeeds.whereItWent(store.derived.month(month).byCategory, results: store.data.oneResults(month),
                                             name: { store.category($0)?.name ?? "" })
        let top = Double(list.bars.first?.cents ?? 1)
        if list.bars.isEmpty { Text("No spending this month.").quiet() }
        ForEach(list.bars, id: \.id) { row in
            let name = store.category(row.id)?.name ?? "No category"
            button(row.id.map { .one($0) } ?? .missing, spoken: "\(name), \(store.money(row.cents))") {
                VStack(spacing: 4) {
                    HStack {
                        Text(name)
                        Spacer()
                        Amount(row.cents).monospacedDigit()
                    }
                    ProgressLine(fraction: Double(row.cents) / top)
                }
            }
        }
        ForEach(list.results, id: \.id) { row in
            let name = store.category(row.id)?.name ?? "No category"
            button(.one(row.id), spoken: "\(name), \(store.money(row.cents, sign: true))") {
                HStack {
                    Text(name)
                    Spacer()
                    Amount(row.cents, sign: true).monospacedDigit()
                }
                .quiet()
            }
        }
    }

    private func button(_ category: Derived.CategoryPick, spoken: String, @ViewBuilder row: () -> some View) -> some View {
        Button { shell.showTransactions(month: month, category: category, onlyPending: false) } label: {
            row().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityHint("Shows these transactions")
    }
}
