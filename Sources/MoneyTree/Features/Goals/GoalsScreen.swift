import MoneyCore
import MoneyUI
import SwiftUI

struct GoalsScreen: View {
    @EnvironmentObject var store: Store
    @State private var editing: Goal?
    var body: some View {
        Page(title: "Goals") { Button("Add a goal") { editing = Goal(name: "", targetCents: 0, savedCents: 0, due: Calendar.current.date(byAdding: .year, value: 1, to: .now)!) }.buttonStyle(.borderedProminent) } content: {
            if store.data.goals.isEmpty { Card { EmptyState(title: "No goals yet", text: "Give one a name, an amount and a date. The app works out the monthly figure.") } }
            VStack(spacing: 8) {
                GoalTree(goals: store.data.goals, labels: true,
                         figures: { "\(store.money($0.savedCents)) of \(store.money($0.targetCents))" },
                         open: { editing = $0 })
                    .frame(height: 290)
                Text("Each branch is a goal. Leaves fill in as you save, and a finished goal bears a gold coin.").quiet()
                if store.data.goals.count > GoalTree.limit { Text("The tree shows your first \(GoalTree.limit) goals.").quiet() }
            }.frame(maxWidth: .infinity)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 18)], spacing: 18) {
                ForEach(store.data.goals) { g in
                    Button { editing = g } label: {
                        Card(title: g.name) {
                            HStack(alignment: .firstTextBaseline) {
                                Amount(g.savedCents).font(Theme.figureCard)
                                Text("of \(store.money(g.targetCents))").quiet()
                            }
                            ProgressLine(fraction: g.targetCents > 0 ? Double(g.savedCents) / Double(g.targetCents) : 0)
                            Text(g.savedCents >= g.targetCents ? "Reached" : "\(store.money(g.monthlyCents())) a month until \(monthName(g.due))").quiet()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            Text("Goals mark money you already hold in your accounts, so they do not add to net worth.").quiet()
        }
        .sheet(item: $editing) { GoalForm(goal: $0) }
    }
}

struct GoalForm: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var goal: Goal
    @State private var target: Int?
    @State private var saved: Int?
    init(goal: Goal) {
        _goal = State(initialValue: goal)
        _target = State(initialValue: goal.targetCents == 0 ? nil : goal.targetCents); _saved = State(initialValue: goal.savedCents)
    }
    var body: some View {
        EditSheet(title: "Goal", ok: !goal.name.isEmpty && (target ?? 0) > 0) {
            TextField("Name", text: $goal.name)
            MoneyField(title: "Target (€)", cents: $target)
            MoneyField(title: "Saved so far (€)", cents: $saved)
            DatePicker("By", selection: $goal.due, displayedComponents: .date)
            if store.data.goals.contains(where: { $0.id == goal.id }) {
                Button("Delete this goal", role: .destructive) { store.change { $0.goals.remove(id: goal.id) }; dismiss() }
            }
        } save: {
            goal.targetCents = abs(target ?? 0); goal.savedCents = abs(saved ?? 0)
            store.change { $0.goals.upsert(goal) }
        }
    }
}
