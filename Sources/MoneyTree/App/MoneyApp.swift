import SwiftUI

struct MoneyApp: App {
    @StateObject private var store = Store()
    init() {
        // No window comes back with what was on it.
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
    }
    var body: some Scene {
        Window("Money Tree", id: "main") { RootView().environmentObject(store) }
            .defaultSize(width: 1180, height: 780)
            .commands {
                CommandMenu("Privacy") {
                    Button(store.hideAmounts ? "Show amounts" : "Hide amounts") { store.hideAmounts.toggle() }.keyboardShortcut("h", modifiers: [.command, .shift])
                    Button("Lock now") { store.lock() }.keyboardShortcut("l", modifiers: [.command, .shift])
                }
            }
    }
}
