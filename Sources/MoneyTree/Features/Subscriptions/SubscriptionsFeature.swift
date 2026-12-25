import AppKit
import MoneyCore
import MoneyUI
import SwiftUI

struct SubscriptionsFeature: Feature {
    let name = "Subscriptions", title = "Subscriptions", icon = "repeat"
    let group = FeatureGroup.plan
    let shortcut: KeyEquivalent? = "5"
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(SubscriptionsScreen()) }
    func subscriptionSheet(for row: MoneyCore.Transaction) -> AnyView? { AnyView(SubscriptionFromRow(row: row)) }
    func overviewNotice(go: @escaping (String) -> Void) -> AnyView? {
        AnyView(Group { LateChargeNotice(); CostQuestionNotice() })
    }
    func hasNeeds(_ store: Store) -> Bool { !store.derived.lateCharges().isEmpty || !store.derived.costQuestions().isEmpty }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) {
        subscriptionsChecks(check)
        costsChecks(check)
        costDraftChecks(check)
        subscriptionAddChecks(check)
    }

    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
        func pictures(_ title: String, _ width: CGFloat, _ height: CGFloat, _ view: () -> AnyView) {
            for dark in [false, true] { shot(view(), title + (dark ? " dark" : ""), NSSize(width: width, height: height), dark) }
        }
        func screen() -> AnyView { AnyView(RootView(screen: name).environmentObject(store)) }

        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        func days(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }
        func months(_ n: Int) -> Date { cal.date(byAdding: .month, value: n, to: today)! }

        // The demo's tuition is paid on day 9, so that its payment raises the amount question.
        let lastTerm = cal.date(byAdding: .day, value: 8, to: cal.date(byAdding: .month, value: -3, to: cal.dateInterval(of: .month, for: .now)!.start)!)!

        store.openDemo()
        store.change { d in
            d.saveCost(RegularCost(name: "Invented gym", cents: 3_000, everyMonths: 1, next: days(-4), importance: .optional,
                                   paidBy: .shared, myPartCents: 1_800, added: months(-1)))
            d.saveCost(RegularCost(name: "Invented phone plan", cents: 1_200, everyMonths: 1, next: days(12), paidBy: .family,
                                   added: months(-2)))
            d.saveCost(RegularCost(name: "Invented tuition", cents: 6_500, everyMonths: 3, next: lastTerm,
                                   categoryID: d.categories.first { $0.name == "Education" }?.id, matchKey: "PROPINA FACULDADE",
                                   added: months(-4)))
            d.saveCost(RegularCost(name: "Invented insurance", cents: 24_000, everyMonths: 12, next: months(5), monthOnly: true,
                                   added: months(-1), alreadyPutByCents: 3_000))
            // Three steady months after a one-off purchase: a suggestion, not a subscription.
            let account = d.accounts[0].id
            for (ago, cents) in [(3, -1_500), (34, -1_500), (64, -1_500), (50, -9_000)] {
                d.transactions.append(Transaction(accountID: account, date: days(-ago), text: "INVENTED CLUB", cents: cents))
            }
            // Labelled: one with no interval to see, one that stopped charging, one he had marked "Not regular".
            let label = d.categories.first { $0.role == .subscriptions }?.id
            for (ago, text, cents) in [(8, "INVENTED CLOUD", -299), (120, "INVENTED PAPER", -500), (12, "INVENTED RADIO", -400)] {
                d.transactions.append(Transaction(accountID: account, date: days(-ago), text: text, cents: cents, categoryID: label))
            }
            d.ignoredSubscriptions.append("INVENTED RADIO")
        }
        pictures("Costs", 1180, 1500, screen)
        pictures("Costs narrow", 980, 1600, screen)
        store.hideAmounts = true
        pictures("Costs hidden", 980, 1600, screen)
        store.hideAmounts = false

        let data = store.data
        if let cost = data.regularCosts.first(where: { $0.paidBy == .shared }) {
            let draft = CostDraft(cost, due: data.costBook().nextDue(cost))
            pictures("Cost form", 460, 760) { onPaper(CostForm(draft: draft), store) }
        }
        pictures("Cost form annual", 460, 700) {
            onPaper(CostForm(draft: CostDraft(name: "Insurance", everyMonths: 12, monthOnly: true)), store)
        }

        pictures("Subscription form", 460, 560) { onPaper(SubscriptionForm(draft: CostDraft()), store) }
        if let row = store.data.transactions.filter({ $0.text == "SPOTIFY" }).max(by: { $0.date < $1.date }) {
            pictures("Subscription form from a payment", 460, 560) { onPaper(SubscriptionFromRow(row: row), store) }
        }

        // Two cancelled, the group opened, and one charged again since.
        store.change { d in
            if let gym = d.regularCosts.first(where: { $0.name == "Invented gym" }) { d.cancelCost(gym.id, on: days(-1)) }
            d.cancelSubscription("INVENTED CLOUD", on: days(-12), paidUntil: days(-10))
        }
        pictures("Costs cancelled", 1180, 1700) { onPaper(SubscriptionsScreen(showsCancelled: true), store) }
        pictures("Costs cancelled narrow", 980, 1800) { onPaper(SubscriptionsScreen(showsCancelled: true), store) }
        pictures("Cancel sheet", 460, 360) { onPaper(CancelSheet(draft: CancelDraft(name: "Invented gym")), store) }
        pictures("Cancelled charge", 980, 1100) { AnyView(RootView(screen: "Overview").environmentObject(store)) }

        store.openDemo()
        store.change { d in d.transactions = [] }
        pictures("Costs empty", 980, 640, screen)
        store.openDemo()

        // A payment that looks like a cost's, asked about on Overview.
        store.change { d in
            d.saveCost(RegularCost(name: "Invented lessons", cents: 4_000, everyMonths: 1, next: days(-2), added: months(-1)))
            d.transactions.append(Transaction(accountID: d.accounts[0].id, date: days(-3), text: "INVENTED TUTOR", cents: -4_000))
        }
        pictures("Costs question", 980, 1100) { AnyView(RootView(screen: "Overview").environmentObject(store)) }
        store.openDemo()
    }
}

/// One at a time: a charge that came after cancelling.
private struct LateChargeNotice: View {
    @EnvironmentObject var store: Store
    var body: some View {
        if let late = store.derived.lateCharges().first {
            let text = "\(late.name) charged you \(store.money(late.cents)) after you cancelled it."
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(text).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                Button("Active again") {
                    store.change {
                        if let id = late.costID { $0.reactivateCost(id) } else { $0.keepSubscription(late.key) }
                    }
                }
                .accessibilityLabel("Active again: \(text)")
                Button("It was the last one") { store.change { _ = $0.acceptLateCharge(late) } }
                    .accessibilityLabel("It was the last one: \(text)")
            }
            .buttonStyle(.link)
        }
    }
}

/// One question at a time, whatever the number waiting.
private struct CostQuestionNotice: View {
    @EnvironmentObject var store: Store
    var body: some View {
        if let q = store.derived.costQuestions().first {
            let question = "Is this the payment for \(q.costName)?"
            let payment = "\(store.derived.name(q.text)), \(store.money(q.cents)), \(q.date.formatted(.dateTime.day().month()))"
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(question).fixedSize(horizontal: false, vertical: true)
                    Button("Yes") { store.change { _ = $0.answerCostQuestion(q, yes: true) } }
                        .accessibilityLabel("Yes: \(payment) is the payment for \(q.costName)")
                    Button("No") { store.change { _ = $0.answerCostQuestion(q, yes: false) } }
                        .accessibilityLabel("No: \(payment) is not the payment for \(q.costName)")
                }
                .buttonStyle(.link)
                Text(payment).quiet().monospacedDigit()
            }
        }
    }
}
