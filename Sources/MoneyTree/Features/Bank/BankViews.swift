import AppKit
import BankShared
import MoneyCore
import MoneyUI
import SwiftUI

// The bank link on the Accounts screen: its state, what needs an answer, and what is left after it ends.

private func day(_ d: Date) -> String { d.formatted(.dateTime.day().month().year()) }
private func moment(_ d: Date) -> String { d.formatted(.dateTime.day().month().hour().minute()) }

/// A difference to look into.
struct BankDifference: Identifiable {
    let id = UUID()
    let account: UUID
    let statement: Statement
}

/// The bank's part of the Accounts screen, and the sheets it opens.
struct BankAccountsHost: View {
    @EnvironmentObject var store: Store
    let page: (AccountsAdditions) -> AnyView
    @State private var connecting: BankSheet.Step?
    @State private var bankCheck: BankDifference?

    var body: some View {
        page(AccountsAdditions(actions: actions, cards: cards))
            .sheet(item: $connecting) { BankSheet(step: $0).showsMoney(store) }
            .sheet(item: $bankCheck) { Features.checkSheet(statement: $0.statement, account: $0.account, fromBank: true) }
    }

    private var actions: AnyView? {
        guard store.data.bank == nil else { return nil }
        return AnyView(Button("Connect Montepio") { connecting = .intro }.disabled(store.isDemo)
            .help(store.isDemo ? "Not available in the demo" : "Fetch movements from Montepio"))
    }

    private var cards: AnyView? {
        // Before an account is linked there is no bank card to say that the stored key was not given back.
        let lost = store.data.bank == nil ? store.bankProblem.flatMap { $0.code == .keychain ? $0 : nil } : nil
        guard store.disconnected != nil || store.data.bank != nil || lost != nil else { return nil }
        return AnyView(Group {
            if let ended = store.disconnected { DisconnectedCard(endedAtBank: ended) }
            if let lost {
                Card(title: "Montepio link") {
                    HStack(alignment: .firstTextBaseline) {
                        Text(lost.message).foregroundStyle(Theme.clay).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Connect again") { connecting = .intro }.disabled(store.bankBusy)
                    }
                }
            }
            if store.data.bank != nil {
                BankCard(connect: { connecting = $0 }, check: { bankCheck = $0 })
                BankQuestionsCard()
                GonePendingCard()
            }
        })
    }
}

struct BankCard: View {
    @EnvironmentObject var store: Store
    let connect: (BankSheet.Step) -> Void
    let check: (BankDifference) -> Void
    @State private var confirm = false

    var body: some View {
        if let state = store.data.bank {
            Card(title: "Montepio link") {
                consent(state)
                HStack(spacing: 12) {
                    Text(state.lastUpdate.map { "Last update \(moment($0))" } ?? "Not updated yet").quiet()
                    if store.bankBusy { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Disconnect") { confirm = true }.disabled(store.bankBusy)
                    Button("Update now") { Task { await store.updateBank() } }.disabled(store.bankBusy)
                }
                if let problem = store.bankProblem {
                    HStack(alignment: .firstTextBaseline) {
                        note(problem.message + (problem.until.map { " Try after \(moment($0))." } ?? ""), Theme.clay)
                        Spacer()
                        if problem.code == .notConnected { Button("Renew") { connect(.approve) } }
                        if [.notSetUp, .badKey, .keychain].contains(problem.code) { Button("Set up again") { connect(.key) } }
                    }
                }
                if let wait = store.bankStatus?.waitUntil {
                    note("The bank asked to wait until \(moment(wait)).", Theme.clay)
                }
                if store.bankGap || BankRules.mayHaveGap(last: state.lastUpdate) {
                    note("More than 30 days passed between updates, so some movements may be missing. Importing a statement fills the gap.", Theme.clay)
                }
                ForEach(state.links, id: \.key) { link in
                    Divider()
                    account(link)
                }
                if !unknown.isEmpty {
                    Divider()
                    HStack {
                        note("Montepio lists an account that is not set up here.", Theme.clay)
                        Spacer()
                        Button("Choose") { connect(.accounts) }
                    }
                }
            }
            .confirmationDialog("Disconnect Montepio?", isPresented: $confirm) {
                Button("Disconnect", role: .destructive) {
                    store.askAgain("disconnect Montepio") { Task { await store.disconnectBank() } }
                }
            } message: {
                Text("The consent is ended and the key removed from this Mac. Your transactions stay.")
            }
        }
    }

    private var unknown: [String] { store.data.unknownBankKeys((store.bankStatus?.accounts ?? []).map(\.key)) }

    @ViewBuilder private func consent(_ state: BankState) -> some View {
        if let ends = state.consentEnds {
            let now = BankRules.consent(ends: ends)
            HStack {
                if now == .fine {
                    Text("Consent ends on \(day(ends))").quiet()
                } else {
                    Label(now == .ended ? "Consent ended on \(day(ends)). Nothing is fetched until you renew it."
                                        : "Consent ends on \(day(ends))", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.clay)
                    Spacer()
                    Button("Renew") { connect(.approve) }.disabled(store.bankBusy)
                }
            }
        }
    }

    @ViewBuilder private func account(_ link: BankLink) -> some View {
        let info = store.bankStatus?.accounts.first { $0.key == link.key }
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(link.name + (info.map { " ···\($0.ibanTail)" } ?? "")).font(.body.weight(.medium))
                if let id = store.data.bankTarget(link), let here = store.account(id), here.name != link.name {
                    Text("into \(here.name)").quiet()
                }
                Spacer()
                if let info { Text("\(info.updatesToday) of 4 updates today").quiet() }
            }
            if let id = store.data.bankTarget(link), let here = store.account(id) {
                if let bank = link.bankCents { compare(link, here, bank) }
                else { note("The bank gave no balance to compare.", Theme.soft) }
            } else {
                note("Not imported.", Theme.soft)
            }
            if let text = store.bankNotes[link.key] { note(text, Theme.clay) }
        }
    }

    @ViewBuilder private func compare(_ link: BankLink, _ here: Account, _ bank: Int) -> some View {
        let app = store.derived.balance(here.id).booked
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text("At the bank \(store.money(bank))").monospacedDigit()
            Text("In the app \(store.money(app))").monospacedDigit()
            Spacer()
            if app == bank {
                Label("Matches", systemImage: "checkmark").foregroundStyle(Theme.leaf)
            } else {
                Text("The app is \(store.money(abs(app - bank))) \(app > bank ? "higher" : "lower")").foregroundStyle(Theme.clay)
                if let statement = store.bankRows[link.key].flatMap({ VaultData.bankStatement(rows: $0, bankCents: bank) }) {
                    Button("Check") { check(BankDifference(account: here.id, statement: statement)) }
                        .accessibilityLabel("Check \(here.name) against the bank")
                }
            }
        }
        if app != bank && store.bankRows[link.key] == nil { note("Update now to see where they differ.", Theme.soft) }
    }

    private func note(_ text: String, _ color: Color) -> some View {
        Text(text).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }
}

/// Bank rows that may be ones already here.
struct BankQuestionsCard: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let questions = store.data.bank?.questions ?? []
        if !questions.isEmpty {
            Card(title: "Same payment? (\(questions.count))") {
                ForEach(questions) { q in
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            if let t = store.transaction(q.existing) {
                                line("Here", t)
                            } else {
                                Text("The row here was deleted.").quiet()
                            }
                            line("Bank", q.row)
                        }
                        Button("Same") { store.change { $0.answerBankQuestion(q.id, same: true) } }
                            .accessibilityLabel("Same payment, \(q.row.text)")
                        Button("Different") { store.change { $0.answerBankQuestion(q.id, same: false) } }
                            .accessibilityLabel("Different payment, \(q.row.text)")
                    }
                    if q.id != questions.last?.id { Divider() }
                }
            }
        }
    }

    private func line(_ label: String, _ t: Transaction) -> some View {
        HStack(spacing: 10) {
            Text(label).quiet().frame(width: 40, alignment: .leading)
            Text(day(t.date)).quiet().frame(width: 95, alignment: .leading)
            Text(t.text).lineLimit(1)
            Spacer()
            Amount(t.cents, sign: true).monospacedDigit()
        }
    }
}

/// Pending rows the bank no longer lists.
struct GonePendingCard: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let rows = store.gonePending.compactMap { id in store.transaction(id) }.filter(\.isPending)
        if !rows.isEmpty {
            Card(title: "Pending, but gone from the bank (\(rows.count))") {
                ForEach(rows) { t in
                    HStack(spacing: 10) {
                        Text(day(t.date)).quiet().frame(width: 95, alignment: .leading)
                        Text(t.text).lineLimit(1)
                        Spacer()
                        Amount(t.cents, sign: true).monospacedDigit()
                        Button("Remove") { store.removeGone(t.id) }.accessibilityLabel("Remove \(t.text)")
                        Button("Keep") { store.keepGone(t.id) }.accessibilityLabel("Keep \(t.text)")
                    }
                }
            }
        }
    }
}

struct DisconnectedCard: View {
    @EnvironmentObject var store: Store
    let endedAtBank: Bool
    var body: some View {
        Card(title: "Montepio is disconnected") {
            Text("The key is removed from this Mac. Your transactions are all still here.")
            Text("Left for you to do:").quiet()
            if !endedAtBank {
                step("The consent could not be ended from here. End it at Enable Banking.") {
                    Button("Open consents") { open("https://enablebanking.com/data-sharing-consents/") }
                }
            }
            step("Delete the Money Tree application in their control panel.") {
                Button("Open control panel") { open("https://enablebanking.com/sign-in/") }
            }
            step("Ask support@enablebanking.com to erase your developer account. It is otherwise kept.") {
                Button("Copy address") { copy("support@enablebanking.com") }
            }
            Button("Done") { store.dismissDisconnected() }
        }
    }

    private func step(_ text: String, @ViewBuilder action: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "circle").quiet().accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            action()
        }
    }

    private func open(_ address: String) { if let url = URL(string: address) { NSWorkspace.shared.open(url) } }
}

@MainActor func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

/// A slim line above every screen when the link needs something.
struct BankBanner: View {
    @EnvironmentObject var store: Store
    /// The name of the feature on screen.
    let shown: String
    let go: () -> Void
    var body: some View {
        if let state = store.data.bank, let text = text(state) {
            Notice {
                Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.clay)
                Spacer()
                if shown != "Accounts" { Button("Open Accounts", action: go) }
            }
        }
    }

    private func text(_ state: BankState) -> String? {
        var parts: [String] = []
        switch BankRules.consent(ends: state.consentEnds) {
        case .fine: break
        case .endsSoon: parts.append("The Montepio consent ends on \(day(state.consentEnds!)).")
        case .ended: parts.append("The Montepio consent has ended.")
        }
        let n = state.questions.count
        if n > 0 { parts.append("\(n) payment\(n == 1 ? " needs" : "s need") your answer.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
