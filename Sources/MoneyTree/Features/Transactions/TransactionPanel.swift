import AppKit
import MoneyCore
import MoneyUI
import SwiftUI

/// What stands to the right of the list while rows are selected.
struct TransactionPanel: View {
    @EnvironmentObject var store: Store
    let picked: Set<UUID>
    let close: () -> Void
    let edit: (Transaction) -> Void
    let rename: (Transaction) -> Void
    let newCategory: (Transaction) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.cardSpacing) {
                HStack {
                    Text(picked.count == 1 ? "Details" : "\(picked.count) selected").font(.headline)
                    Spacer()
                    Button(action: close) { Image(systemName: "xmark") }
                        .buttonStyle(.plain).quiet().help("Close").accessibilityLabel("Close details")
                }
                if picked.count == 1, let id = picked.first {
                    // The identity follows the row, so that a note can never move to another one.
                    RowDetails(id: id, edit: edit, rename: rename, newCategory: newCategory).id(id)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Total").quiet()
                        Amount(picked.reduce(0) { $0 + (store.transaction($1)?.cents ?? 0) }, sign: true).font(Theme.figureCard)
                    }
                    .onSolid()
                }
            }
            .padding(Theme.cardSpacing)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // With the space beside it, as wide as before: a small window has none to spare.
        .frame(width: 256)
        .frame(maxHeight: .infinity)
        .clipShape(shape)
        .floating(in: shape)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous) }
}

private extension View {
    /// Figures are never read through glass.
    func onSolid() -> some View {
        padding(Theme.cardSpacing)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
    }
}

private struct RowDetails: View {
    @EnvironmentObject var store: Store
    let id: UUID
    let edit: (Transaction) -> Void
    let rename: (Transaction) -> Void
    let newCategory: (Transaction) -> Void
    /// The note being typed, and the one it was typed over.
    @State private var note: String
    @State private var saved: String
    @FocusState private var typing: Bool

    init(id: UUID, edit: @escaping (Transaction) -> Void, rename: @escaping (Transaction) -> Void,
         newCategory: @escaping (Transaction) -> Void) {
        self.id = id; self.edit = edit; self.rename = rename; self.newCategory = newCategory
        _note = State(initialValue: "")
        _saved = State(initialValue: "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.cardSpacing) {
            if let t = store.transaction(id) { details(t) }
        }
        .onAppear { load(store.transaction(id)?.note) }
        // Undo, or the edit window, changed it.
        .onChange(of: store.transaction(id)?.note) { _, new in load(new) }
        .onChange(of: typing) { if !typing { saveNote() } }
        .onDisappear { saveNote() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            saveNote()
            store.flush()
        }
    }

    private func load(_ stored: String?) {
        guard let stored else { return }
        note = stored
        saved = stored
    }

    /// Only what was typed is written, so that an undone note does not come back.
    private func saveNote() {
        guard note != saved else { return }
        store.setNote(id, note)
        load(store.transaction(id)?.note)
    }

    @ViewBuilder private func details(_ t: Transaction) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(store.derived.name(t.text)).font(.title3.weight(.semibold)).textSelection(.enabled)
            Amount(t.cents, sign: true).font(Theme.figureCard)
                .foregroundStyle(t.isTransfer ? Theme.soft : t.cents > 0 ? Theme.green : Theme.ink)
            Text(t.date.formatted(.dateTime.day().month(.wide).year())).quiet()
            Text(store.account(t.accountID)?.name ?? "").quiet()
            if t.isPending { PendingMark(row: t) }
        }
        .onSolid()
        if let link = store.derived.returns[t.id] {
            Label(store.returnText(link, row: t.id), systemImage: "link").quiet().onSolid()
        }
        field("Category") {
            if t.isTransfer { Label("Transfer", systemImage: "arrow.left.arrow.right").quiet() }
            else { CategoryMenu(row: t) { newCategory(t) } }
        }
        field("Note") {
            TextField("Note", text: $note, prompt: Text("Add a note"))
                .labelsHidden().textFieldStyle(.roundedBorder).focused($typing)
                .onSubmit { saveNote() }
                .accessibilityLabel("Note")
        }
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Pending at the bank", isOn: Binding(get: { t.isPending }, set: { store.setPending(id, $0) }))
            Toggle("Transfer between accounts", isOn: Binding(get: { t.isTransfer }, set: { store.setTransfer(id, $0) }))
        }
        field("The bank's text") {
            Text(t.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        VStack(alignment: .leading, spacing: 8) {
            Button("Rename merchant...") { saveNote(); rename(store.transaction(id) ?? t) }
                .buttonStyle(.plain).quiet()
            Button("Edit amount, date...") { saveNote(); edit(store.transaction(id) ?? t) }
                .buttonStyle(.plain).quiet()
        }
        others(t)
    }

    private func field(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).quiet()
            content()
        }
    }

    @ViewBuilder private func others(_ t: Transaction) -> some View {
        let all = store.derived.others(like: t)
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Other payments here (\(all.count))").font(.headline)
                ForEach(all.prefix(20)) { other in
                    HStack {
                        Text(other.date.formatted(.dateTime.day().month().year())).quiet()
                        Spacer()
                        Amount(other.cents, sign: true).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
                if all.count > 20 { Text("The newest 20 are shown.").font(.caption).quiet() }
            }
            .onSolid()
        }
    }
}
