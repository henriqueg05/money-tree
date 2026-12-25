import BankShared
import Foundation

// The owner's key for the price service, in a section of its own, and which ISINs were already
// looked up. The key is never written into an encrypted copy, and undo does not touch it.

public struct PriceKey: Codable, Equatable, Sendable, HiddenWhenPrinted {
    public static let section = "priceKey"
    public var key: String
    public init(key: String) { self.key = key }
}

private let lookupsSection = "priceLookups"

/// By holding id: its ISIN was searched for once.
private struct PriceLookups: Codable {
    var tried: [String] = []
}

public extension VaultData {
    /// Nil when there is none, or when it cannot be read.
    var priceKey: String? {
        (try? sections.value(PriceKey.self, for: PriceKey.section))?.key
    }

    /// Nil removes it. Prices and records stay.
    mutating func setPriceKey(_ key: String?) throws {
        sections.remove(PriceKey.section)
        if let key { try sections.set(PriceKey(key: key), for: PriceKey.section) }
    }

    func isinWasTried(_ holding: UUID) -> Bool {
        let lookups = try? sections.value(PriceLookups.self, for: lookupsSection)
        return lookups?.tried.contains(holding.uuidString) ?? false
    }

    /// False when what is stored cannot be read; nothing is changed then.
    @discardableResult
    mutating func setISINTried(_ holding: UUID, _ tried: Bool) -> Bool {
        do {
            var lookups = try sections.value(PriceLookups.self, for: lookupsSection) ?? PriceLookups()
            lookups.tried.removeAll { $0 == holding.uuidString }
            if tried { lookups.tried.append(holding.uuidString) }
            try sections.set(lookups, for: lookupsSection)
            return true
        } catch { return false }
    }
}
