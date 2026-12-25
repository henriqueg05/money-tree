import Foundation

// A payment given back, in part or in full, such as by a vending machine or a fuel pump.

public struct PartialReturn: Equatable, Sendable {
    public let charge: UUID
    public let refund: UUID
    public let returnedCents: Int
    public let costCents: Int
}

public extension VaultData {
    /// Keyed by the id of each of the two rows. Same account and merchant, on the day of the payment or after:
    /// a smaller return within 5 days, the whole amount within 30, or a row that says it is a refund within 90.
    /// Money to and from people follows the 5 day rule only. Each row is linked once: to a payment of the
    /// same amount if there is one, else to the nearest one before it.
    func partialReturns() -> [UUID: PartialReturn] {
        let calendar = Calendar.current
        func group(_ t: Transaction) -> String { "\(t.accountID)|\(t.text.refundlessMerchantKey)" }
        let rows = transactions.filter { !$0.isTransfer && $0.cents != 0 }
        let refunds = rows.filter { $0.cents > 0 }.sorted { $0.date < $1.date }
        guard !refunds.isEmpty else { return [:] }
        let payments = Dictionary(grouping: rows.filter { $0.cents < 0 }, by: group)
        var out: [UUID: PartialReturn] = [:]
        for refund in refunds {
            let day = calendar.startOfDay(for: refund.date)
            let amount = refund.cents
            let person = refund.text.isBetweenPeople, marked = refund.text.saysReturned
            var best: (exact: Bool, gap: Int, charge: Transaction)?
            for charge in payments[group(refund)] ?? [] where out[charge.id] == nil && amount <= -charge.cents {
                let gap = calendar.dateComponents([.day], from: calendar.startOfDay(for: charge.date), to: day).day ?? -1
                let exact = amount == -charge.cents
                guard gap >= 0, (!exact && gap <= 5) || (!person && ((exact && gap <= 30) || (marked && gap <= 90))) else { continue }
                if let b = best, b.exact == exact ? b.gap <= gap : b.exact { continue }
                best = (exact, gap, charge)
            }
            guard let charge = best?.charge else { continue }
            let link = PartialReturn(charge: charge.id, refund: refund.id,
                                     returnedCents: refund.cents, costCents: -charge.cents - refund.cents)
            out[charge.id] = link
            out[refund.id] = link
        }
        return out
    }
}

private extension String {
    var saysReturned: Bool {
        let marks: Set<Substring> = ["DEVOLUCAO", "ESTORNO", "DEV", "REEMBOLSO", "ANULACAO"]
        return folded.split { !$0.isLetter }.contains(where: marks.contains)
    }
    var isBetweenPeople: Bool {
        let words = folded.split { !$0.isLetter }
        return words.contains("TRF") || words.contains("TRANSF") || words.contains("MBWAY")
            || folded.contains("MB WAY")
    }
}
