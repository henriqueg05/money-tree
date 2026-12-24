import MoneyUI
import SwiftUI

/// Shown after the key is wrapped by the chip. The Keychain copy goes only when the owner
/// shows that he has the recovery key.
struct KeyMoveSheet: View {
    @EnvironmentObject var store: Store
    let recoveryKey: String
    @State private var typed = ""
    @State private var wrong = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Keep your recovery key").font(Theme.sheetTitle)
            Text("Your data's key is now held by this Mac's Touch ID chip, which asks for Touch ID or your Mac password. Before the old copy in the Keychain is removed, save this recovery key in a password manager: it is the only other way in.")
                .quiet().fixedSize(horizontal: false, vertical: true)
            Text(recoveryKey).font(Theme.keyText).textSelection(.disabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.boxRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.boxRadius).stroke(Theme.line))
            HStack(spacing: 12) {
                Button("Copy key") { KeyClipboard.copy(recoveryKey); copied = true }
                if copied { Text("Copied. It leaves the clipboard after a minute.").quiet() }
            }
            TextField("Type its last 8 characters", text: $typed).textFieldStyle(.roundedBorder)
                .font(Theme.keyText).frame(width: 260)
                .onChange(of: typed) { wrong = false }
                .onSubmit(confirm)
            if wrong { Text("Those are not its last 8 characters. Nothing was changed.").foregroundStyle(Theme.clay) }
            HStack {
                Spacer()
                Button("Later") { store.askToMoveKey = false }.keyboardShortcut(.cancelAction)
                Button("Confirm", action: confirm).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(typed.isEmpty)
            }
        }
        .padding(26)
        .frame(width: 560)
        .background(Theme.paper)
    }

    private func confirm() {
        if !typed.isEmpty { wrong = !store.confirmKeyMove(typed) }
    }
}
