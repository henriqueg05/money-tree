import MoneyCore
import MoneyUI
import SwiftUI

/// One merchant at a time, or all of them in one list. Command-Z is the app's own undo.
struct ReviewScreen: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var shell: Shell
    let go: (String) -> Void
    let model: any LocalModel
    @StateObject private var run: LabelAllRun
    /// The list of all merchants is shown instead of one at a time.
    @State private var showsAll: Bool

    /// `run` and `showsAll` are for the pictures and the checks.
    init(go: @escaping (String) -> Void = { _ in }, model: any LocalModel = OnDeviceModel(), run: LabelAllRun? = nil,
         showsAll: Bool = false) {
        self.go = go
        self.model = model
        _run = StateObject(wrappedValue: run ?? LabelAllRun())
        _showsAll = State(initialValue: showsAll)
    }

    /// The model's last answer, and the merchant it was asked about.
    @State private var answer: (merchant: String, label: UUID)?
    /// Merchants passed over, only while the screen is open.
    @State private var skipped: Set<String> = []
    /// Fixed while the screen is open, so that a key never moves to another label.
    @State private var order: [UUID] = []

    private var labels: [MoneyCore.Category] {
        if order.isEmpty { return store.data.reviewLabels() }
        return order.compactMap { store.category($0) } + store.data.categories.filter { !order.contains($0.id) }
    }

    var body: some View {
        // Not a Group: that would hand `onDisappear` to each side, and switching sides would drop the run.
        ZStack(alignment: .top) {
            // The one-at-a-time keys are not there while the list is.
            if showsAll || shell.labelAllRequested {
                LabelAllView(run: run, start: startAll, oneByOne: { showsAll = false; run.drop() }, done: { go("Overview") })
            } else {
                oneByOne
            }
        }
        .onChange(of: shell.labelAllRequested, initial: true) { if shell.takeLabelAll() { startAll() } }
        .onDisappear { run.drop() }
    }

    private func startAll() {
        showsAll = true
        run.start(store, model: model)
    }

    @ViewBuilder private var oneByOne: some View {
        let queue = store.data.reviewQueue(skipping: skipped)
        let suggested = queue.first.flatMap(suggestion)
        let waiting = store.derived.waitingMerchants
        Page(title: "Review") {
            if waiting > 0 { Button("Suggest labels for all (\(waiting))", action: startAll) }
            Button("Done") { go("Overview") }
        } content: {
            if let merchant = queue.first {
                Text("\(queue.count) merchant\(queue.count == 1 ? "" : "s") left").quiet()
                card(merchant, suggested: suggested)
                // Below the card, not on it.
                Text("\(suggested == nil ? "" : "Return accepts, ")1 to 9 label, space skips, Command-Z undoes").quiet()
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .floating(in: Capsule())
                    .frame(maxWidth: .infinity)
            } else {
                EmptyState(title: "Nothing left", text: skipped.isEmpty ? "Every row has a label."
                           : "What you skipped still has no label. It is offered again next time.")
            }
        }
        .onAppear { if order.isEmpty { order = store.data.reviewLabels().map(\.id) } }
        .task(id: queue.first?.id) { await ask(queue.first) }
    }

    /// A rule or an earlier choice, or else the model's answer for this very merchant.
    private func suggestion(for merchant: ReviewMerchant) -> UUID? {
        if let known = store.data.knownLabel(for: merchant.rows) { return known }
        guard !store.data.modelIsOff, let answer, answer.merchant == merchant.id, store.category(answer.label) != nil else { return nil }
        return answer.label
    }

    private func ask(_ merchant: ReviewMerchant?) async {
        guard let merchant, let question = store.data.labelQuestion(for: merchant.rows),
              let label = await question.label(from: model), !Task.isCancelled else { return }
        answer = (merchant.id, label)
    }

    private func card(_ merchant: ReviewMerchant, suggested: UUID?) -> some View {
        let count = merchant.rows.count
        return Card {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.derived.name(merchant.rows[0].text)).font(Theme.sheetTitle)
                    Text("\(count) row\(count == 1 ? "" : "s") without a label").quiet()
                }
                Spacer()
                Amount(merchant.totalCents, sign: true).font(Theme.figureCard)
                    .foregroundStyle(merchant.totalCents > 0 ? Theme.green : Theme.ink)
            }
            if let suggested, let c = store.category(suggested) {
                HStack {
                    Button { store.labelMerchant(merchant, as: c.id) } label: { Label(c.name, systemImage: c.symbol) }
                        .keyboardShortcut(.defaultAction)
                    Text("Suggested").quiet()
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(Array(labels.enumerated()), id: \.element.id) { i, c in
                    Button { store.labelMerchant(merchant, as: c.id, suggested: suggested) } label: {
                        HStack {
                            Label(c.name, systemImage: c.symbol)
                            Spacer()
                            if i < 9 { Text("\(i + 1)").quiet() }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .keyboardShortcut(i < 9 ? KeyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: []) : nil)
                }
            }
            Button("Skip") { skipped.insert(merchant.id) }.keyboardShortcut(.space, modifiers: [])
        }
    }
}
