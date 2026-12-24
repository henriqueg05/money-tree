import MoneyCore
import MoneyUI
import SwiftUI

extension View {
    /// Lets every `Amount` below show figures, unless the owner has them hidden.
    @MainActor func showsMoney(_ store: Store) -> some View {
        environment(\.moneyDisplay, MoneyDisplay(hidden: store.amountsHidden, format: { Money.format($0, sign: $1) }))
    }
}

/// The money field of the forms: covered when amounts are covered, and read in the app's way.
struct MoneyField: View {
    @EnvironmentObject var store: Store
    let title: String
    @Binding var cents: Int?
    var body: some View {
        MoneyUI.MoneyField(title: title, cents: $cents, covered: store.covered, parse: Money.parse)
    }
}
