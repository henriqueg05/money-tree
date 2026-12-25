import AppKit
import CryptoKit
import MoneyCore
import MoneyUI
import SwiftUI
import UniformTypeIdentifiers

// Saving an encrypted copy and restoring one.

enum CopyFile {
    static let ending = "moneytreecopy"
    static func name(_ date: Date = .now) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return "Money Tree \(f.string(from: date)).\(ending)"
    }
}

/// Asks where to put the copy, writes it and reads it back.
@MainActor func saveEncryptedCopy(_ store: Store) {
    guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
    let panel = NSSavePanel()
    panel.nameFieldStringValue = CopyFile.name()
    panel.message = "Only your recovery key opens this copy."
    Windows.shield(panel, hidden: store.hideFromCapture)
    panel.beginSheetModal(for: window) { answer in
        MainActor.assumeIsolated {
            guard answer == .OK, let url = panel.url, let data = store.makeCopy() else { return }
            do {
                try data.write(to: url, options: .atomic)
                guard try Data(contentsOf: url) == data else { throw VaultError.notWritten }
                store.copySaved()
            } catch { store.problem = "The copy was not saved. \(error.localizedDescription)" }
        }
    }
}

/// The quiet line on Overview.
struct CopyDueLine: View {
    let lastCopy: Date?
    var open: () -> Void = {}
    var body: some View {
        HStack(spacing: 10) {
            Text(lastCopy.map { "Your last encrypted copy is from \($0.formatted(.dateTime.day().month().year()))." }
                 ?? "You have not saved an encrypted copy yet.")
                .quiet()
            Button("Save a copy", action: open).buttonStyle(.link)
        }
    }
}

/// Choose a copy, type its key, see what is inside, and only then replace.
struct RestoreSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var file: Data?
    @State private var fileName = ""
    @State private var typed = ""
    @State private var inside: VaultData?
    @State private var key: SymmetricKey?
    @State private var error: String?
    @State private var picking = false

    /// What is inside can be given, so that snapshots need no file and no key.
    init(fileName: String = "", inside: VaultData? = nil) {
        _fileName = State(initialValue: fileName)
        _inside = State(initialValue: inside)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Restore from a copy").font(Theme.sheetTitle)
            if let inside { summary(inside) } else { choose }
            if let error { quiet(error).foregroundStyle(Theme.clay) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if inside != nil {
                    Button("Replace my data", action: replace).buttonStyle(.borderedProminent)
                } else {
                    Button("Look inside", action: look).buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction).disabled(file == nil || typed.isEmpty)
                }
            }
        }
        .padding(26)
        .frame(width: 560)
        .background(Theme.paper)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { pick($0) }
    }

    @ViewBuilder private var choose: some View {
        quiet("Nothing is changed until you have seen what is inside and said yes.")
        HStack(spacing: 12) {
            Button("Choose file") { picking = true }
            Text(fileName).lineLimit(1).truncationMode(.middle)
        }
        SecureField("Recovery key of that copy", text: $typed).textFieldStyle(.roundedBorder).onSubmit(look)
    }

    @ViewBuilder private func summary(_ d: VaultData) -> some View {
        let dates = d.transactions.map(\.date)
        VStack(alignment: .leading, spacing: 6) {
            if !fileName.isEmpty { Text(fileName).font(.headline) }
            if let first = dates.min(), let last = dates.max() {
                Text("From \(first.formatted(.dateTime.day().month().year())) to \(last.formatted(.dateTime.day().month().year()))")
            }
            Text("\(d.transactions.count) \(d.transactions.count == 1 ? "row" : "rows")")
            Text(d.accounts.isEmpty ? "No accounts" : "Accounts: " + d.accounts.map(\.name).joined(separator: ", "))
                .fixedSize(horizontal: false, vertical: true)
        }
        quiet("This replaces what the app shows now. The file you have now is kept beside it.")
        quiet("The bank connection is not taken from a copy. On a new Mac, connect the bank again.")
    }

    private func quiet(_ text: String) -> some View {
        Text(text).quiet().fixedSize(horizontal: false, vertical: true)
    }

    private func pick(_ picked: Result<URL, Error>) {
        guard case .success(let url) = picked else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        file = try? Data(contentsOf: url)
        fileName = url.lastPathComponent
        error = file == nil ? "That file could not be read." : nil
    }

    private func look() {
        guard let file, !typed.isEmpty else { return }
        do {
            let (data, opened) = try Vault.openCopy(file, recoveryKey: typed)
            inside = data; key = opened; typed = ""; error = nil
        } catch { self.error = "\(error.localizedDescription) Nothing was changed." }
    }

    private func replace() {
        guard let inside, let key else { return }
        store.restoreCopy(inside, key: key) { failure in
            if let failure { error = failure } else { dismiss() }
        }
    }
}
