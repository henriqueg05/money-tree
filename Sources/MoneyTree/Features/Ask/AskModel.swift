import Foundation
import MoneyCore

/// What the panel holds while it is open. Nothing is saved, and closing forgets it all.
@MainActor final class AskModel: ObservableObject {
    enum Action: Equatable { case add, importStatement, check, update, lock, amounts }
    enum Pick: Equatable {
        case screen(String)
        case action(Action)
        case query(AskQuery)
    }
    struct Item: Identifiable, Equatable {
        let title: String
        let kind: String
        let icon: String
        let pick: Pick
        var id: String { kind + " " + title + " " + "\(pick)" }
    }
    enum Shown: Equatable {
        case find
        case thinking
        case answer(AskQuery)
        /// Not sure: what was probably meant.
        case filters([AskQuery])
    }

    @Published private(set) var isOpen = false
    @Published private(set) var text = ""
    @Published private(set) var shown = Shown.find
    @Published var selection = 0
    private(set) var merchants: [AskMerchant] = []
    /// Changes with every new question, so that a late answer is dropped.
    private(set) var ticket = 0
    var model: any LocalModel

    init(model: any LocalModel = OnDeviceModel()) { self.model = model }

    func open(_ data: VaultData) {
        close()
        merchants = data.askMerchants()
        isOpen = true
    }

    func close() {
        ticket += 1
        isOpen = false
        text = ""
        shown = .find
        selection = 0
        merchants = []
    }

    func type(_ new: String) {
        guard new != text else { return }
        ticket += 1
        text = new
        shown = .find
        selection = 0
    }

    /// Screens, actions, labels and merchants that match what is typed. No model is asked.
    func items(_ data: VaultData, screens: [Item], actions: [Item]) -> [Item] {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var all = screens + actions
        if !typed.isEmpty {
            all += data.categories.map { Item(title: $0.name, kind: "Label", icon: $0.symbol, pick: .query(AskQuery(.spent, .label($0.id), .allTime))) }
            all += merchants.map { Item(title: $0.name, kind: "Merchant", icon: "storefront", pick: .query(AskQuery(.spent, .merchant($0.key), .allTime))) }
        }
        let ranked = all.enumerated().compactMap { i, item in askRank(typed, item.title).map { (rank: $0, order: i, item: item) } }
            .sorted { ($0.rank, $0.order) < ($1.rank, $1.order) }.map(\.item)
        return typed.isEmpty ? ranked : Array(ranked.prefix(12))
    }

    /// A merchant that only ever paid money in is shown as received.
    func fitted(_ q: AskQuery, _ data: VaultData) -> AskQuery {
        guard q.measure == .spent, q.target != .all, data.askRows(q).isEmpty else { return q }
        var other = q
        other.measure = .received
        return data.askRows(other).isEmpty ? q : other
    }

    func show(_ q: AskQuery) {
        ticket += 1
        shown = .answer(q)
        selection = 0
    }

    /// Answers what is typed, by rules where they can. Otherwise returns what to ask the model, to be
    /// handed back to `receive` with the ticket.
    func submit(_ data: VaultData, now: Date = .now) -> (question: AskModelQuestion, ticket: Int, closest: [AskQuery])? {
        ticket += 1
        selection = 0
        let reading = data.askReading(text, merchants: merchants, now: now)
        if let q = reading.query {
            shown = .answer(q)
            return nil
        }
        // What is not a question and was not understood stays a search that found nothing.
        guard text.looksLikeQuestion else { return nil }
        let closest = reading.closest(data)
        guard model.isAvailable, let question = reading.modelQuestion(data) else {
            shown = .filters(closest)
            return nil
        }
        shown = .thinking
        return (question, ticket, closest)
    }

    func receive(_ q: AskQuery?, ticket asked: Int, closest: [AskQuery]) {
        guard asked == ticket, isOpen else { return }
        shown = q.map(Shown.answer) ?? .filters(closest)
        selection = 0
    }
}
