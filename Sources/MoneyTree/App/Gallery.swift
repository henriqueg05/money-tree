import MoneyCore
import MoneyUI
import SwiftUI

/// Every shared piece with invented values, so that the look is judged in one place. Only drawn by snapshots.
struct Gallery: View {
    @State private var cents: Int? = 1_250
    private let shown = MoneyDisplay(hidden: false, format: { Money.format($0, sign: $1) })

    var body: some View {
        Page(title: "Gallery") { Button("An action") {}.buttonStyle(.borderedProminent) } content: {
            Notice {
                Text("A notice asks to be looked at.")
                Spacer()
                Button("OK") {}
            }
            Card(title: "List rows and amounts") {
                ListRow(title: "A row that can be opened", detail: "Its second line", action: {}) {
                    Amount(123_456).font(Theme.figureRow).monospacedDigit()
                }
                Divider()
                ListRow(title: "A row with a button", detail: "Money in, with its sign") {
                    Amount(4_200, sign: true).monospacedDigit()
                    Button("Do it") {}
                }
                Divider()
                HStack {
                    Text("An amount with nothing to say how to show it").quiet()
                    Spacer()
                    Amount(99_999).monospacedDigit().environment(\.moneyDisplay, nil)
                }
            }
            Card(title: "Figures") {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    Amount(12_345).font(Theme.figureStat)
                    Amount(12_345).font(Theme.figureCard)
                    Amount(12_345).font(Theme.figureTotal)
                    Amount(12_345).font(Theme.figureHero)
                }
                Text("Quiet text explains without competing.").quiet()
                ProgressLine(fraction: 0.4)
                ProgressLine(fraction: 1.2, color: Theme.clay)
            }
            Card { EmptyState(title: "Nothing here yet", text: "An empty list says what would fill it.") }
            Card(title: "Edit sheet and money field") {
                EditSheet(title: "Edit something", ok: true) {
                    TextField("Name", text: .constant("Invented"))
                    MoneyUI.MoneyField(title: "Amount (€)", cents: $cents, covered: false, parse: Money.parse)
                } save: {}
                .frame(height: 230)
            }
        }
        .environment(\.moneyDisplay, shown)
    }
}
