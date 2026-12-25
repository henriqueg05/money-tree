import Foundation
import MoneyCore

/// The rows of one merchant that have no label.
struct ReviewMerchant: Identifiable {
    /// The merchant key.
    let id: String
    /// Newest first.
    let rows: [Transaction]
    var totalCents: Int { VaultData.total(of: rows) }
}

extension VaultData {
    /// Merchants with rows that have no label, most rows first, without those skipped.
    func reviewQueue(skipping skipped: Set<String> = []) -> [ReviewMerchant] {
        var filter = RowFilter()
        filter.label = .none
        return Dictionary(grouping: filtered(filter)) { $0.text.merchantKey }
            .filter { !skipped.contains($0.key) }
            .map { ReviewMerchant(id: $0.key, rows: $0.value) }
            .sorted { ($1.rows.count, abs($1.totalCents), $0.id) < ($0.rows.count, abs($0.totalCents), $1.id) }
    }

    /// The labels in the order of their keys: the most used first, then the list's own order.
    func reviewLabels() -> [MoneyCore.Category] {
        var used: [UUID: Int] = [:]
        for t in transactions { if let c = t.categoryID { used[c, default: 0] += 1 } }
        return categories.enumerated()
            .sorted { (used[$1.element.id] ?? 0, $0.offset) < (used[$0.element.id] ?? 0, $1.offset) }
            .map(\.element)
    }
}

extension Store {
    /// Every ticked merchant of the list at once, as one step to undo.
    func applyLabels(_ list: LabelList) -> LabelOutcome {
        var outcome = LabelOutcome()
        change { outcome = $0.apply(list) }
        return outcome
    }

    /// Labels every row of the merchant that has none, and later ones too. A choice other than the
    /// one suggested is remembered.
    func labelMerchant(_ merchant: ReviewMerchant, as category: UUID, suggested: UUID? = nil) {
        change {
            $0.assign(Set(merchant.rows.map(\.id)), to: category, always: true)
            if let suggested, suggested != category { $0.rememberCorrection(for: merchant.rows, label: category) }
        }
    }
}
