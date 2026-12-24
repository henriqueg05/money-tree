import AppKit
import MoneyCore
import MoneyUI
import SwiftUI

/// Shows the new recovery key, and changes nothing until the owner has typed its end.
struct ChangeKeySheet: View {
    let step: KeyChangeStep
    var copies: [DamagedCopy] = []
    /// False when what was typed is not the end of the new key.
    var confirm: (String) -> Bool = { _ in false }
    var delete: ([DamagedCopy]) -> Void = { _ in }
    var close: () -> Void = {}
    @State private var typed = ""
    @State private var wrong = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch step {
            case .confirm(let key): ask(key)
            case .changed(let clean): changed(clean)
            case .failed(let why):
                title("The key was not changed")
                text(why)
                text("Your old recovery key still works. The new one that was shown opens nothing, so delete it from your password manager.")
                done
            }
        }
        .padding(26)
        .frame(width: 560)
        .background(Theme.paper)
    }

    @ViewBuilder private func ask(_ key: String) -> some View {
        title("Your new recovery key")
        text("Save this in a password manager before you go on. Without it, your data is lost if this Mac is lost.")
        Text(key).font(Theme.keyText).textSelection(.disabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.boxRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.boxRadius).stroke(Theme.line))
        HStack(spacing: 12) {
            Button("Copy key") { KeyClipboard.copy(key); copied = true }
            if copied { Text("Copied. It leaves the clipboard after a minute.").quiet() }
        }
        text("Encrypted copies you saved earlier still need the old recovery key. Keep it as long as you keep them. If you never saved it, cancel and use Show key first: it cannot be shown afterwards. Anyone who has it can still open those copies.")
        TextField("Type the last 8 characters of the new key", text: $typed).textFieldStyle(.roundedBorder)
            .font(Theme.keyText).frame(width: 340)
            .onChange(of: typed) { wrong = false }
            .onSubmit(submit)
        if wrong { Text("Those are not its last 8 characters. Nothing was changed.").foregroundStyle(Theme.clay) }
        HStack {
            text("Cancel leaves everything as it is.")
            Spacer()
            Button("Cancel", action: close).keyboardShortcut(.cancelAction)
            Button("Change key", action: submit).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(typed.isEmpty)
        }
    }

    @ViewBuilder private func changed(_ clean: Bool) -> some View {
        title("The key was changed")
        text("Your data now opens with the new recovery key. The old one is only for encrypted copies you saved earlier.")
        if !clean {
            Text("Something under the old key could not be removed yet. The app tries again at the next unlock.")
                .foregroundStyle(Theme.clay).fixedSize(horizontal: false, vertical: true)
        }
        if !copies.isEmpty {
            text("The app set these files aside. They were not changed, so they can still be under the old key.")
            DamagedCopies(copies: copies, delete: delete)
        }
        done
    }

    private var done: some View {
        HStack {
            Spacer()
            Button("Done", action: close).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
    }
    private func title(_ s: String) -> some View { Text(s).font(Theme.sheetTitle) }
    private func text(_ s: String) -> some View { Text(s).quiet().fixedSize(horizontal: false, vertical: true) }

    private func submit() {
        if !typed.isEmpty { wrong = !confirm(typed) }
    }
}

/// The files the app set aside. They go only after a second, explicit yes.
struct DamagedCopies: View {
    let copies: [DamagedCopy]
    let delete: ([DamagedCopy]) -> Void
    /// The copies the question is about, so that a yes covers only what was on screen.
    @State private var asked: [DamagedCopy] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(copies) { copy in
                let name = copy.beforeRestore ? "Data from before a restore" : "Damaged copy"
                Text(copy.date.map { "\(name), saved \($0.formatted(date: .long, time: .shortened))" } ?? name)
            }
            Button(copies.count == 1 ? "Delete this copy" : "Delete \(copies.count) copies") { asked = copies }
        }
        .confirmationDialog(asked.count == 1 ? "Delete this copy? This cannot be undone." : "Delete these \(asked.count) copies? This cannot be undone.",
                            isPresented: Binding(get: { !asked.isEmpty }, set: { if !$0 { asked = [] } }), presenting: asked) { copies in
            Button("Delete", role: .destructive) { delete(copies) }
            Button("Keep", role: .cancel) {}
        }
    }
}
