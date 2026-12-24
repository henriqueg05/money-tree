import MoneyCore
import MoneyUI
import SwiftUI

/// One figure, or the bank's and the one after pending rows where they differ.
struct Balances: View {
    @EnvironmentObject var store: Store
    let account: Account
    var font = Font.body
    var body: some View {
        let b = store.derived.balance(account.id)
        let booked = b.booked, all = b.all
        if booked == all {
            Amount(all).font(font).monospacedDigit()
        } else {
            VStack(alignment: .trailing, spacing: 2) {
                line("At the bank", booked)
                line("After pending", all)
            }
        }
    }
    private func line(_ label: String, _ cents: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).quiet()
            Amount(cents).font(font).monospacedDigit()
        }
    }
}
