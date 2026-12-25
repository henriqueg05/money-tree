import AppKit
import MoneyUI
import SwiftUI

/// Giving the app a key for the price service, or taking it away.
struct PricesConnectSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var key = ""
    @State private var testing = false
    @State private var result: PriceKeyResult?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Get prices").font(.title2.weight(.semibold))
            para("Money Tree can fetch prices from EODHD. EODHD learns which investments you look up and your address on the internet, never how much you have.")
            Button("Register at EODHD") {
                if let url = URL(string: "https://eodhd.com/register") { NSWorkspace.shared.open(url) }
            }
            para("Then paste your key here. Testing it uses one of today's requests.")
            SecureField("Key", text: $key, prompt: Text("Key")).textFieldStyle(.roundedBorder).labelsHidden()
                .accessibilityLabel("Key")
            switch result {
            case .saved: para("It worked. The key is kept in Money Tree's encrypted data.")
            case .failed(let why): para(why).foregroundStyle(Theme.clay)
            case nil:
                if store.isDemo { para("Not in the demo.").quiet() }
                else if store.hasPriceKey { para("A key is stored. Paste another only to replace it.").quiet() }
            }
            HStack(spacing: 10) {
                if store.hasPriceKey {
                    Button("Stop getting prices") {
                        result = store.stopPrices() ? nil : .failed("The key was not deleted.")
                    }
                    .disabled(testing)
                }
                if testing { ProgressView().controlSize(.small) }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Test and save") { test() }.buttonStyle(.borderedProminent)
                    .disabled(testing || store.isDemo || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22).frame(width: 460)
        .background(Theme.paper)
    }

    private func test() {
        let typed = key
        testing = true
        result = nil
        Task {
            let outcome = await store.connectPrices(typed)
            testing = false
            result = outcome
            if outcome == .saved { key = "" }
        }
    }

    private func para(_ text: String) -> some View { Text(text).fixedSize(horizontal: false, vertical: true) }
}
