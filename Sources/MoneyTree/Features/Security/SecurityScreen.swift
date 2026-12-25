import MoneyUI
import SwiftUI

struct SecurityScreen: View {
    @EnvironmentObject var store: Store
    @State private var showKey = false
    @State private var exporting = false
    @State private var confirmExport = false
    @State private var restoring = false
    @State private var copied = false
    var body: some View {
        Page(title: "Security and data") { EmptyView() } content: {
            Card(title: "Recovery key") {
                Text("This key opens your data if this Mac is lost, replaced or reset. Keep it in a password manager. Without it, a backup of the file cannot be opened by anyone, including you.")
                    .quiet()
                if store.isDemo { Text("The demo has no key, because nothing is saved.") }
                else if showKey, let k = store.recoveryKey { Text(k).font(Theme.keyText).textSelection(.disabled) }
                if !store.isDemo {
                    HStack(spacing: 12) {
                        Button(showKey ? "Hide key" : "Show key") {
                            if showKey { showKey = false }
                            else { store.askAgain("show your recovery key") { showKey = true } }
                        }
                        if showKey, let k = store.recoveryKey { Button("Copy key") { KeyClipboard.copy(k); copied = true } }
                        Button("Change key") { showKey = false; store.beginKeyChange() }
                    }
                    if showKey && copied { Text("Copied. It leaves the clipboard after a minute.").quiet() }
                }
            }
            if !store.damagedCopies.isEmpty {
                Card(title: "Files set aside") {
                    Text("Files the app could not open, and your data from before a restore.").quiet()
                    DamagedCopies(copies: store.damagedCopies, delete: store.deleteDamagedCopies)
                }
            }
            Card(title: "Encrypted copy") {
                Text("One file with all your data. Only the recovery key opens it, so it can be kept on another disk.")
                    .quiet()
                if !store.isDemo {
                    Text(store.data.lastCopy.map { "Last copy saved on \($0.formatted(.dateTime.day().month().year()))" } ?? "No copy saved yet")
                }
                HStack(spacing: 12) {
                    Button("Save an encrypted copy") { saveEncryptedCopy(store) }
                    Button("Restore from a copy") { restoring = true }
                }
                .disabled(store.isDemo)
            }
            Card(title: "Privacy and lock") {
                Picker("Lock after this long in the background", selection: $store.lockMinutes) {
                    ForEach(PrivacySettings.lockChoices, id: \.self) { Text($0 == 1 ? "1 minute" : "\($0) minutes").tag($0) }
                }
                .frame(maxWidth: 420)
                Toggle("Hide from screen capture", isOn: $store.hideFromCapture)
                Toggle("Cover amounts while in the background", isOn: $store.coverInBackground)
            }
            Card(title: "What protects this data") {
                fact("lock", store.keyInKeychain
                     ? "The file is encrypted with AES-256 and its key is in your Keychain."
                     : "The file is encrypted with AES-256. Its key is held by this Mac's Touch ID chip, which asks for Touch ID or your Mac password.")
                fact("wifi.slash", "macOS blocks this app from the network. It is built without that permission.")
                fact("building.columns", "Only the bank helper can use the network. Its own code lets it reach api.enablebanking.com and nothing else. It cannot open your data.")
                fact("touchid", "It locks when the screen sleeps, when the lid closes and after \(store.lockMinutes == 1 ? "1 minute" : "\(store.lockMinutes) minutes") in the background.")
                fact("eye.slash", "Shift-Command-H hides every amount when someone is beside you.")
            }
            Card(title: "Take your data out") {
                Text("The CSV is plain text that any program can read. Delete it when you are done with it.").quiet()
                Button("Export transactions") { confirmExport = true }
            }
        }
        .onAppear { store.findDamagedCopies() }
        .sheet(isPresented: Binding(get: { store.keyChange != nil }, set: { if !$0 { store.endKeyChange() } })) {
            if let step = store.keyChange {
                ChangeKeySheet(step: step, copies: store.damagedCopies, confirm: store.confirmKeyChange,
                               delete: store.deleteDamagedCopies, close: store.endKeyChange)
                    .foregroundStyle(Theme.ink).tint(Theme.leaf)
            }
        }
        .confirmationDialog("The exported file will not be encrypted.", isPresented: $confirmExport) {
            Button("Export anyway") { store.askAgain("export your transactions") { exporting = true } }
        }
        .sheet(isPresented: $restoring) { RestoreSheet() }
        .fileExporter(isPresented: $exporting, document: CSVFile(text: store.exportCSV()), contentType: .commaSeparatedText, defaultFilename: "transactions") { r in
            if case .failure(let e) = r { store.problem = e.localizedDescription }
        }
    }
    private func fact(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(Theme.leaf).frame(width: 20).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
