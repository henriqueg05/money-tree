import MoneyCore
import MoneyUI
import SwiftUI

/// Every merchant without a label in one list. Nothing is saved before Apply.
struct LabelAllView: View {
    @EnvironmentObject var store: Store
    @Environment(\.barRoom) private var barRoom
    @ObservedObject var run: LabelAllRun
    let start: () -> Void
    let oneByOne: () -> Void
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
            HStack {
                Text("Suggest labels").font(Theme.pageTitle)
                Spacer()
                Button("One at a time", action: oneByOne)
                Button("Done", action: done)
            }
            if let list = run.list {
                if list.proposals.isEmpty {
                    EmptyState(title: "Nothing left", text: "Every row has a label.")
                    Spacer()
                } else {
                    controls(list)
                    rows(list)
                }
            } else if run.preparing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Going through your merchants...").quiet()
                }
                Spacer()
            } else {
                after
                Spacer()
            }
        }
        .padding(Theme.pageInset)
        .padding(.bottom, barRoom)
        .frame(maxWidth: 1080, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity)
    }

    /// The end state after Apply, or what is offered when there is no list.
    @ViewBuilder private var after: some View {
        let waiting = store.derived.waitingMerchants
        if let outcome = run.outcome(store) {
            EmptyState(title: "\(outcome.labelled) row\(outcome.labelled == 1 ? "" : "s") labelled",
                       text: (outcome.left == 0 ? "Every row has a label."
                              : "\(outcome.left) row\(outcome.left == 1 ? " is" : "s are") left without a label.")
                              + " Command-Z takes it back.")
        } else if waiting == 0 {
            EmptyState(title: "Nothing left", text: "Every row has a label.")
        } else {
            EmptyState(title: "No list", text: "Make the list again to go through what is left.")
        }
        if waiting > 0 { Button("Suggest labels for all (\(waiting))", action: start) }
    }

    @ViewBuilder private func controls(_ list: LabelList) -> some View {
        if run.running {
            HStack(spacing: 12) {
                ProgressLine(fraction: Double(run.asked) / Double(max(1, run.toAsk))).frame(maxWidth: 260)
                Text("Asking the model: \(run.asked) of \(run.toAsk)").quiet().monospacedDigit()
                Button("Stop") { run.stop() }
            }
        } else if run.withoutModel {
            Text("The model is off, so only your rules, earlier choices and built-in words were used.").quiet()
        }
        HStack(spacing: 8) {
            Button("Tick all guesses") { run.edit { $0.tickAllGuesses() } }
                .disabled(!list.proposals.contains { $0.isGuess && !$0.isTicked })
            Button("Untick all") { run.edit { $0.untickAll() } }.disabled(list.tickedCount == 0)
            Spacer()
            Text("\(list.tickedCount) of \(list.proposals.count) merchants ticked, \(list.tickedRows) rows").quiet().monospacedDigit()
            Button("Apply") { run.apply(store) }.buttonStyle(.borderedProminent).disabled(list.tickedCount == 0)
        }
    }

    private func rows(_ list: LabelList) -> some View {
        Card {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(list.proposals) { proposal in
                        row(proposal)
                        Divider()
                    }
                }
            }
        }
    }

    private func row(_ p: LabelProposal) -> some View {
        let name = store.derived.name(p.text)
        // A label deleted while the list is open shows as none.
        let category = store.category(p.category)?.id
        return HStack(spacing: 12) {
            Toggle("Label \(name)", isOn: Binding(get: { p.isTicked && category != nil },
                                                  set: { on in run.edit { $0.setTicked(on, for: p.id) } }))
                .toggleStyle(.checkbox).labelsHidden().disabled(category == nil)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1).help(p.text)
                Text("\(p.rowCount) row\(p.rowCount == 1 ? "" : "s")").font(.caption).quiet()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if p.isGuess { Text("Guess").font(.caption).quiet() }
            Picker("Category for \(name)", selection: Binding(get: { category },
                                                             set: { new in run.edit { $0.choose(new, for: p.id) } })) {
                Text("Choose one").tag(UUID?.none)
                ForEach(store.data.categories) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            .labelsHidden().frame(width: 180)
            Amount(p.cents, sign: true).monospacedDigit().lineLimit(1)
                .foregroundStyle(p.cents > 0 ? Theme.green : Theme.ink)
                .frame(width: 110, alignment: .trailing)
        }
        .padding(.vertical, Theme.rowInset + 2)
    }
}
