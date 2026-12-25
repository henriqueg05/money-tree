import AppKit
import MoneyCore
import MoneyUI
import SwiftUI

/// In the menu bar: a leaf, or the balance when the owner asked for it.
struct QuickAddLabel: View {
    @ObservedObject var store: Store
    @AppStorage(MenuBarBalance.key) private var showBalance = false

    var body: some View {
        if let balance = MenuBarBalance.text(store, on: showBalance) {
            Text(balance)
        } else {
            Image(systemName: "leaf").accessibilityLabel("Money Tree")
        }
    }
}

/// The panel under the menu bar item, with the switch kept in the settings.
struct QuickAddMenu: View {
    @AppStorage(MenuBarBalance.key) private var showBalance = false
    @StateObject private var model = QuickAddModel()

    var body: some View { QuickAddPanel(model: model, showBalance: $showBalance) }
}

struct QuickAddPanel: View {
    @ObservedObject var model: QuickAddModel
    @Binding var showBalance: Bool
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.cardSpacing) {
            if store.phase == .open { open } else { locked }
        }
        .padding(Theme.cardInset)
        .frame(width: 300, alignment: .leading)
        .background(Theme.paper)
        .foregroundStyle(Theme.ink)
        .tint(Theme.leaf)
        .onChange(of: store.lockCount) { model.forget() }
    }

    @ViewBuilder private var locked: some View {
        Text("Open Money Tree to unlock")
        Button("Open Money Tree") {
            openWindow(id: "main")
            NSApp.activate()
        }
    }

    @ViewBuilder private var open: some View {
        if let balance = MenuBarBalance.text(store, on: showBalance) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Balance after pending").quiet()
                Text(balance).font(Theme.figureCard)
            }
        }
        TextField("Quick add", text: Binding(get: { model.text(store) }, set: { model.type($0, store) }), prompt: Text("4,50 cafe"))
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .focused($typing)
            .onSubmit { model.submit(store) }
            .onAppear { typing = true }
        status.fixedSize(horizontal: false, vertical: true)
        Toggle("Show balance in the menu bar", isOn: $showBalance)
        if showBalance && store.hideFromCapture {
            Text("Kept hidden while the app is hidden from screen capture.").quiet()
        }
    }

    @ViewBuilder private var status: some View {
        if let t = model.added(store) {
            let account = store.account(t.accountID)?.name ?? ""
            Text("Added \(store.money(t.cents, sign: true)) to \(account). Command-Z in the main window undoes it.").quiet()
        } else if QuickEntry.parse(model.text(store), accounts: store.data.accounts, now: .now, calendar: .current) == nil {
            Text(store.data.accounts.isEmpty ? "Add an account in Money Tree first."
                 : "Try \"4,50 cafe\" or \"ontem 12 almoco dinheiro\".").quiet()
        } else {
            Text("Press Return to add.").quiet()
        }
    }
}
