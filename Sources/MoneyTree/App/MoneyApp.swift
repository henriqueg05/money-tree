import SwiftUI

struct MoneyApp: App {
    @StateObject private var store = Store()
    @StateObject private var shell = Shell()
    init() {
        // No window comes back with what was on it.
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
    }
    /// A text field is being edited, so Command-Z is about its text.
    private static var typing: Bool { (NSApp.keyWindow?.firstResponder as? NSText)?.isEditable == true }
    private var locked: Bool { store.phase != .open }

    var body: some Scene {
        Window("Money Tree", id: "main") { RootView(shell: shell).environmentObject(store) }
            .defaultSize(width: 1180, height: 780)
            .commands {
                CommandGroup(replacing: .newItem) { fileItems }
                // Always enabled: the menu cannot tell when a text field takes the keyboard.
                CommandGroup(replacing: .undoRedo) {
                    Button("Undo") {
                        if Self.typing { NSApp.sendAction(Selector(("undo:")), to: nil, from: nil) } else { store.undo() }
                    }.keyboardShortcut("z", modifiers: .command)
                    // Only typed text can be redone.
                    Button("Redo") { NSApp.sendAction(Selector(("redo:")), to: nil, from: nil) }
                        .keyboardShortcut("z", modifiers: [.command, .shift])
                }
                CommandGroup(after: .pasteboard) {
                    Button("Search transactions") { if !Windows.hasSheet { shell.find() } }
                        .keyboardShortcut("f", modifiers: .command)
                        .disabled(locked)
                }
                CommandGroup(replacing: .sidebar) { viewItems }
                CommandMenu("Privacy") {
                    Button(store.hideAmounts ? "Show amounts" : "Hide amounts") { store.hideAmounts.toggle() }.keyboardShortcut("h", modifiers: [.command, .shift])
                    Button("Lock now") { store.lock() }.keyboardShortcut("l", modifiers: [.command, .shift])
                }
            }
        MenuBarExtra { Features.menuBarContent(store)?.environmentObject(store) } label: { Features.menuBarLabel(store) }
            .menuBarExtraStyle(.window)
    }

    @ViewBuilder private var fileItems: some View {
        let ready = shell.canPresent(store)
        Button("Add transaction") { shell.present(.addTransaction, store) }
            .keyboardShortcut("n", modifiers: .command).disabled(!ready)
        Button("Import statement") { shell.present(.importStatement(nil), store) }
            .keyboardShortcut("i", modifiers: .command).disabled(!ready)
        Button("Check a statement") { shell.present(.checkStatement, store) }.disabled(!ready)
        let update = Features.bankUpdate(store)
        Button("Update from bank") { update?() }.disabled(update == nil)
    }

    @ViewBuilder private var viewItems: some View {
        ForEach(Features.shown.filter { $0.group != .settings }, id: \.name) { f in
            screenItem(f.title, f.name, f.shortcut)
        }
        Divider()
        ForEach(Features.shown.filter { $0.group == .settings }, id: \.name) { f in
            screenItem(f.title, f.name, f.shortcut)
        }
        ForEach(Features.sections, id: \.name) { s in
            screenItem(s.section.title, s.name, s.section.shortcut)
        }
        Divider()
        Button(shell.sidebarHidden ? "Show sidebar" : "Hide sidebar") { shell.sidebarHidden.toggle() }
            .keyboardShortcut("s", modifiers: [.command, .control])
            .disabled(locked)
    }

    private func screenItem(_ title: String, _ name: String, _ key: KeyEquivalent?) -> some View {
        Button(title) { if !Windows.hasSheet { shell.go(name) } }
            .keyboardShortcut(key.map { KeyboardShortcut($0, modifiers: .command) })
            .disabled(locked)
    }
}
