import MoneyUI
import SwiftUI

/// The bank's section of Settings: the same button and cards as on Accounts.
struct BankSettings: View {
    var body: some View {
        BankAccountsHost { additions in
            AnyView(Page(title: "Bank connection") {
                if let actions = additions.actions { actions }
            } content: {
                if let cards = additions.cards {
                    cards
                } else {
                    Card { EmptyState(title: "Not connected", text: "Connect Montepio to fetch your movements.") }
                }
            })
        }
    }
}
