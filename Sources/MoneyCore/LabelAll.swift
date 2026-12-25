import Foundation

// Labels for every merchant that has none, gone through at once. Building the list and editing it
// change nothing; only `apply` writes, in one go.

/// One merchant of the list and the label proposed for it.
public struct LabelProposal: Identifiable, Equatable, Sendable {
    /// The merchant key.
    public let id: String
    /// The bank's text of the newest row, for the name.
    public let text: String
    public let rowCount: Int
    public let cents: Int
    public fileprivate(set) var category: UUID?
    public fileprivate(set) var isTicked: Bool
    /// The model's answer, still as it came.
    public fileprivate(set) var isGuess = false
    /// What was proposed, to tell when the owner chose something else.
    fileprivate var suggested: UUID?
    /// The owner set the menu or the tick, so no later answer changes this one.
    fileprivate var byOwner = false
}

public struct LabelList: Equatable, Sendable {
    public private(set) var proposals: [LabelProposal]
    private var index: [String: Int] = [:]

    init(_ proposals: [LabelProposal]) {
        self.proposals = proposals
        reindex()
    }

    private mutating func reindex() {
        index = Dictionary(proposals.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public subscript(id: String) -> LabelProposal? { index[id].map { proposals[$0] } }

    public var tickedCount: Int { proposals.reduce(0) { $1.isTicked ? $0 + 1 : $0 } }
    public var tickedRows: Int { proposals.reduce(0) { $1.isTicked ? $0 + $1.rowCount : $0 } }

    /// The owner's choice in the menu. It is ticked, or, when empty, not.
    public mutating func choose(_ category: UUID?, for id: String) {
        guard let i = index[id] else { return }
        proposals[i].category = category
        proposals[i].isTicked = category != nil
        proposals[i].isGuess = false
        proposals[i].byOwner = true
    }

    public mutating func setTicked(_ on: Bool, for id: String) {
        guard let i = index[id], proposals[i].category != nil else { return }
        proposals[i].isTicked = on
        proposals[i].byOwner = true
    }

    public mutating func tickAllGuesses() {
        for i in proposals.indices where proposals[i].isGuess { proposals[i].isTicked = true; proposals[i].byOwner = true }
    }

    public mutating func untickAll() {
        for i in proposals.indices where proposals[i].isTicked { proposals[i].isTicked = false; proposals[i].byOwner = true }
    }

    /// Whether an answer for this merchant would still be used.
    public func needsAnswer(_ id: String) -> Bool { self[id].map { !$0.byOwner && $0.category == nil } ?? false }

    /// The model's answer: unticked, and never over what the owner set.
    public mutating func answer(_ label: UUID?, for id: String) {
        guard let label, needsAnswer(id), let i = index[id] else { return }
        proposals[i].category = label
        proposals[i].suggested = label
        proposals[i].isGuess = true
    }

    /// Once nothing more is coming: merchants with nothing go to the end, the rest keep their order.
    public mutating func moveEmptyToEnd() {
        proposals = proposals.filter { $0.category != nil } + proposals.filter { $0.category == nil }
        reindex()
    }
}

/// The list, and what is left to ask the model.
public struct LabelPlan: Sendable {
    public var list: LabelList
    public let questions: [(id: String, question: LabelQuestion)]
}

public struct LabelOutcome: Equatable, Sendable {
    public var labelled = 0
    /// Rows without a label afterwards, transfers left out.
    public var left = 0
    public init(labelled: Int = 0, left: Int = 0) { self.labelled = labelled; self.left = left }
}

public extension VaultData {
    /// From this many merchants on, Overview offers to label them all.
    static func offersLabelAll(merchants: Int) -> Bool { merchants > 10 }

    /// Merchants with rows that have no label.
    func waitingMerchantCount() -> Int {
        var texts: Set<String> = []
        for t in transactions where t.categoryID == nil && !t.isTransfer { texts.insert(t.text) }
        return Set(texts.map(\.merchantKey)).count
    }

    /// Every merchant without a label, most rows first. Rules, earlier choices and built-in words come
    /// ticked. With `asking`, the others come with a question for the model.
    func labelPlan(asking: Bool) -> LabelPlan {
        var filter = RowFilter()
        filter.label = .none
        var keys: [String: String] = [:], groups: [String: [Transaction]] = [:]
        for t in filtered(filter) {
            let key = keys[t.text] ?? t.text.merchantKey
            keys[t.text] = key
            groups[key, default: []].append(t)
        }
        let merchants = groups.map { (key: $0.key, rows: $0.value, cents: Self.total(of: $0.value)) }
            .sorted { ($1.rows.count, abs($1.cents), $0.key) < ($0.rows.count, abs($0.cents), $1.key) }
        let labeller = Labeller(self)
        var proposals: [LabelProposal] = [], questions: [(id: String, question: LabelQuestion)] = []
        for m in merchants {
            let found = labeller.suggest(m.rows, key: m.key, asking: asking)
            proposals.append(LabelProposal(id: m.key, text: m.rows[0].text, rowCount: m.rows.count, cents: m.cents,
                                           category: found.label, isTicked: found.label != nil, suggested: found.label))
            if let question = found.question { questions.append((m.key, question)) }
        }
        return LabelPlan(list: LabelList(proposals), questions: questions)
    }

    /// What `assign(_:to:always: true)` does merchant by merchant, for every ticked one, in one pass over
    /// the rows as they are now. A label deleted meanwhile, and a merchant with no row left without one,
    /// are passed over.
    mutating func apply(_ list: LabelList) -> LabelOutcome {
        let existing = Set(categories.map(\.id))
        var wanted: [String: UUID] = [:]
        for p in list.proposals where p.isTicked {
            if let c = p.category, existing.contains(c) { wanted[p.id] = c }
        }
        var out = LabelOutcome()
        var keys: [String: String] = [:], applied: [String: [Transaction]] = [:]
        for i in transactions.indices {
            let t = transactions[i]
            guard t.categoryID == nil, !t.isTransfer else { continue }
            let key = keys[t.text] ?? t.text.merchantKey
            keys[t.text] = key
            if let c = wanted[key] {
                transactions[i].categoryID = c
                applied[key, default: []].append(t)
                out.labelled += 1
            } else {
                out.left += 1
            }
        }
        let done = list.proposals.filter { applied[$0.id] != nil }
        rules.removeAll { !$0.contains.isEmpty && applied[$0.contains] != nil }
        rules += done.compactMap { p in p.id.isEmpty ? nil : wanted[p.id].map { Rule(contains: p.id, categoryID: $0) } }
        rememberCorrections(done.compactMap { p in
            guard let suggested = p.suggested, let chosen = wanted[p.id], suggested != chosen,
                  let rows = applied[p.id] else { return nil }
            return (rows.sorted { $0.date > $1.date }, chosen)
        })
        return out
    }
}
