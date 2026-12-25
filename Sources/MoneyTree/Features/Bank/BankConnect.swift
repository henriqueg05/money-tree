import AppKit
import BankShared
import MoneyCore
import MoneyUI
import SwiftUI
import UniformTypeIdentifiers

// Connecting Montepio, one step on screen at a time.

private func day(_ d: Date) -> String { d.formatted(.dateTime.day().month().year()) }

struct BankSheet: View {
    enum Step: Int, Identifiable {
        case intro = 1, register, key, approve, accounts
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .intro: "Connect Montepio"
            case .register: "Register at Enable Banking"
            case .key: "Give the app its key"
            case .approve: "Approve at Montepio"
            case .accounts: "Look before anything is saved"
            }
        }
    }

    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var step: Step
    /// Opened at the first step, it moves on to where an earlier attempt stopped.
    private let resumes: Bool
    private let height: CGFloat
    @State private var findings: Bool
    @State private var applicationID = ""
    @State private var picking = false
    /// The key file that was just stored, so that it can be offered for deletion.
    @State private var keyFile: URL?
    @State private var fileNote: String?
    @State private var deleted = false
    @State private var opened = false
    @State private var address = ""
    @State private var choices: [String: BankChoice]

    /// All but the first are for snapshots, which start in the middle.
    init(step: Step = .intro, findings: Bool = false, keyFile: URL? = nil, choices: [String: BankChoice] = [:], height: CGFloat = 560) {
        _step = State(initialValue: step)
        _findings = State(initialValue: findings)
        _keyFile = State(initialValue: keyFile)
        _choices = State(initialValue: choices)
        resumes = step == .intro
        self.height = height
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Step \(step.rawValue) of 5").quiet()
                Text(step.title).font(.title2.weight(.semibold))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch step {
                    case .intro: intro
                    case .register: register
                    case .key: key
                    case .approve: approve
                    case .accounts: accounts
                    }
                    if let problem = store.bankProblem {
                        para(problem.message + (problem.until.map { " Try after \($0.formatted(.dateTime.day().month().hour().minute()))." } ?? ""))
                            .foregroundStyle(Theme.clay)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 10)
            }
            HStack(spacing: 10) {
                if let back = Step(rawValue: step.rawValue - 1) { Button("Back") { go(back) } }
                if store.bankBusy {
                    ProgressView().controlSize(.small)
                    Text("Working...").quiet()
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                forward
            }
        }
        .padding(22).frame(width: 640, height: height)
        .background(Theme.paper)
        .task {
            store.clearBankProblem()
            guard let status = await store.refreshBankStatus(), resumes, step == .intro, status.hasKey else { return }
            let unknown = store.data.unknownBankKeys(status.accounts.map(\.key))
            step = status.connected && (store.data.bank == nil || !unknown.isEmpty) ? .accounts : .approve
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "pem") ?? .data]) { readKey($0) }
    }

    private func go(_ next: Step) {
        store.clearBankProblem()
        step = next
    }

    @ViewBuilder private var forward: some View {
        switch step {
        case .intro: Button("Continue") { go(.register) }.buttonStyle(.borderedProminent)
        case .register: Button("I have registered") { go(.key) }.buttonStyle(.borderedProminent)
        case .key:
            if keyFile != nil || store.bankStatus?.hasKey == true {
                Button("Continue") { go(.approve) }.buttonStyle(.borderedProminent)
            }
        case .approve:
            Button("Finish") { finish() }.buttonStyle(.borderedProminent)
                .disabled(store.bankBusy || address.trimmingCharacters(in: .whitespaces).isEmpty)
        case .accounts:
            if store.bankTest != nil {
                Button("Confirm") { store.confirmBank(chosen); dismiss() }.buttonStyle(.borderedProminent)
                    .disabled(!canConfirm)
            }
        }
    }

    // MARK: 1

    @ViewBuilder private var intro: some View {
        para("Money Tree can fetch your Montepio movements through Enable Banking, a Finnish company that can then read your account numbers, balances and movements but cannot make payments. You approve it on Montepio's own page, and you can end it at any time.")
        DisclosureGroup("Findings", isExpanded: $findings) {
            VStack(alignment: .leading, spacing: 8) {
                para("No third party can be proven fully safe. Importing statements is the only way where nothing leaves this Mac.")
                heading("Confirmed in their documents or an official register")
                bullet("Enable Banking Oy, Espoo, Finland, business ID 2988499-7. Supervised by the Finnish Financial Supervisory Authority and listed by the Dutch central bank.")
                bullet("Bank data is kept at most 60 seconds, to convert it. It is processed by Google Cloud and Amazon inside the European Economic Area.")
                bullet("Access tokens and consent IDs are kept up to 180 days, your IP address and browser details 30 days.")
                bullet("Your developer account (email, name) is kept indefinitely. Their website uses Google Analytics.")
                bullet("Their liability to a free user is capped at 100 euros unless the law requires more. Yours for breaking the terms is not capped.")
                bullet("Free personal use is allowed on your own accounts. They can change or end it at any time.")
                heading("Not confirmed")
                bullet("The EU register was offline on 23 December. Check their entry when it returns.")
                bullet("The company claims an ISO 27001 certificate. The certificate was not seen.")
                bullet("A web search found no breach. That is not proof there was none.")
                bullet("That bank data is not stored is their statement, checked by supervisors and not by us.")
                heading("Worst case")
                para("If their systems were breached while your consent is active, someone could read account numbers, balances and movements. Payments are not authorised. The Montepio password should never pass through them.")
                para("If any page other than Montepio's asks for bank login details, stop.").fontWeight(.semibold).foregroundStyle(Theme.clay)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        }
    }

    // MARK: 2

    @ViewBuilder private var register: some View {
        para("This is done once, in your browser.")
        Button("Open Enable Banking") { if let url = URL(string: "https://enablebanking.com/sign-in/") { NSWorkspace.shared.open(url) } }
        bullet("Add an application and choose Production.")
        bullet("Let the browser generate the key. It saves a .pem file, usually in Downloads.")
        bullet("Fill in the form with these:")
        copyRow("Name", "Money Tree")
        copyRow("Return address", BankNames.redirect)
        copyRow("Description", "Private tracker for my own accounts.")
        bullet("Then choose \"Activate by linking accounts\" and link your Montepio accounts.")
    }

    private func copyRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).quiet().frame(width: 110, alignment: .leading)
            Text(verbatim: value).textSelection(.enabled)
            Spacer()
            Button("Copy") { copy(value) }.accessibilityLabel("Copy \(label.lowercased())")
        }
        .padding(.leading, 18)
    }

    // MARK: 3

    @ViewBuilder private var key: some View {
        if let keyFile {
            para("The key is kept in Money Tree's encrypted data.")
            if deleted {
                para("\(keyFile.lastPathComponent) was deleted.")
            } else {
                para("The file \(keyFile.lastPathComponent) is no longer needed. Anyone who has it can act as your application.")
                Button("Delete that file") { deleteKeyFile(keyFile) }
            }
            if let fileNote { para(fileNote).foregroundStyle(Theme.clay) }
        } else {
            para("Paste the application id from the control panel, then choose the .pem file your browser saved. The key is tried with Enable Banking, then kept in Money Tree's encrypted data.")
            if store.bankStatus?.hasKey == true { para("A key is already stored. Choose another only to replace it.").quiet() }
            TextField("Application id", text: $applicationID, prompt: Text("Application id")).textFieldStyle(.roundedBorder).labelsHidden()
            Button("Choose the .pem file") { fileNote = nil; picking = true }
                .disabled(store.bankBusy || applicationID.trimmingCharacters(in: .whitespaces).isEmpty)
            if let fileNote { para(fileNote).foregroundStyle(Theme.clay) }
        }
    }

    private func readKey(_ picked: Result<URL, Error>) {
        guard case .success(let url) = picked else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // A key is a few thousand bytes. Anything large is the wrong file.
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 65_536,
              let pem = try? Data(contentsOf: url) else {
            fileNote = "That file could not be read as a key."
            return
        }
        let id = applicationID
        Task {
            if await store.setUpBank(applicationID: id, pem: pem) { keyFile = url; deleted = false }
        }
    }

    private func deleteKeyFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try FileManager.default.removeItem(at: url)
            deleted = true; fileNote = nil
        } catch {
            fileNote = "The file was not deleted. Delete it yourself in Finder. \(error.localizedDescription)"
        }
    }

    // MARK: 4

    @ViewBuilder private var approve: some View {
        para("Your browser opens Montepio's page, where you log in and approve. Money Tree never sees your login.")
        para("If any page other than Montepio's asks for bank login details, stop.").foregroundStyle(Theme.clay)
        Button(opened ? "Open the page again" : "Open the approval page") {
            Task {
                guard let url = await store.beginBankApproval(), url.scheme?.lowercased() == "https" else { return }
                opened = true
                NSWorkspace.shared.open(url)
            }
        }
        .disabled(store.bankBusy)
        para("At the end the browser shows an error page. That is expected. Copy the whole address from the address bar, which starts with https://localhost/moneytree, and paste it here.")
        TextField("Address", text: $address, prompt: Text("Paste the address here")).textFieldStyle(.roundedBorder).labelsHidden()
    }

    private func finish() {
        let pasted = address
        Task {
            guard let status = await store.finishBankApproval(pasted) else { return }
            address = ""
            // Renewing: the accounts are known by their key, so nothing is asked again.
            if store.data.bank != nil && store.data.unknownBankKeys(status.accounts.map(\.key)).isEmpty {
                await store.updateBank()
                dismiss()
            } else {
                step = .accounts
                await store.testBank()
            }
        }
    }

    // MARK: 5

    private var fresh: [BankAccountData] {
        let all = store.bankTest?.accounts ?? []
        let keys = Set(store.data.unknownBankKeys(all.map(\.account.key)))
        return all.filter { keys.contains($0.account.key) }
    }

    /// Every new account that could be fetched, "Don't import" unless the owner picked otherwise.
    private var chosen: [String: BankChoice] {
        Dictionary(fresh.filter { $0.failure == nil }.map { ($0.account.key, choices[$0.account.key] ?? .skip) },
                   uniquingKeysWith: { a, _ in a })
    }

    private var canConfirm: Bool {
        !store.data.bankChoicesClash(chosen) && (store.data.bank != nil || chosen.values.contains { $0 != .skip })
    }

    @ViewBuilder private var accounts: some View {
        if store.bankTest == nil {
            para("Fetch your accounts to see what arrives. Nothing is saved until you confirm. Do this soon after approving, because older history can close after about an hour.")
            Button("Fetch from Montepio") { Task { await store.testBank() } }.disabled(store.bankBusy)
        } else {
            para("Nothing is saved yet. Compare these with Montepio, then choose where each account goes.")
            if fresh.isEmpty { para("Montepio listed no account that still needs a choice.") }
            ForEach(fresh, id: \.account.key) { found($0) }
            if store.data.bankChoicesClash(chosen) {
                para("Two bank accounts cannot go into the same account.").foregroundStyle(Theme.clay)
            }
        }
    }

    private func found(_ item: BankAccountData) -> some View {
        Card(title: "\(item.account.name) ···\(item.account.ibanTail)") {
            if let failure = item.failure {
                para(failure.message + " It cannot be imported now.").foregroundStyle(Theme.clay)
            } else {
                let booked = item.rows.filter { !$0.pending }.count
                Text("\(booked) booked, \(item.rows.count - booked) pending, \(item.skipped) skipped")
                if let span = span(item.rows) { Text(span).quiet() }
                if let note = item.leftOutNote { para(note).foregroundStyle(Theme.clay) }
                Picker("Goes into", selection: choice(item.account.key)) {
                    Text("Don't import").tag(BankChoice.skip)
                    if item.bookedCents != nil { Text("New account").tag(BankChoice.new) }
                    ForEach(free) { Text($0.name).tag(BankChoice.existing($0.id)) }
                }
                .frame(maxWidth: 360)
                HStack(spacing: 18) {
                    Text("At the bank \(item.bookedCents.map { store.money($0) } ?? "not given")").monospacedDigit()
                    if case .existing(let id) = choices[item.account.key], let here = store.account(id) {
                        Text("In the app now \(store.money(store.derived.balance(here.id).booked))").monospacedDigit()
                    } else if choices[item.account.key] == .new, let cents = item.bookedCents {
                        Text("The new account will show \(store.money(cents))").monospacedDigit()
                    }
                }
            }
        }
    }

    /// Accounts here that no bank account goes into yet.
    private var free: [Account] {
        let used = Set((store.data.bank?.links ?? []).compactMap { store.data.bankTarget($0) })
        return store.data.accounts.filter { !used.contains($0.id) }
    }

    private func choice(_ key: String) -> Binding<BankChoice> {
        Binding(get: { choices[key] ?? .skip }, set: { choices[key] = $0 })
    }

    private func span(_ rows: [BankRow]) -> String? {
        let dates = rows.compactMap { Statement.date($0.date) }
        guard let first = dates.min(), let last = dates.max() else { return nil }
        return "From \(day(first)) to \(day(last))"
    }

    // MARK: Text

    private func para(_ text: String) -> some View { Text(text).fixedSize(horizontal: false, vertical: true) }

    private func heading(_ text: String) -> some View {
        Text(text).font(.headline).padding(.top, 6).accessibilityAddTraits(.isHeader)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").quiet().accessibilityHidden(true)
            para(text)
        }
    }
}
