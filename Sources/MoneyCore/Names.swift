import Foundation

// The name shown for a merchant. The bank's own text is never changed.

public extension String {
    /// "COMPRA PINGO DOCE PORTO" reads as "Pingo Doce Porto". Text with small letters was typed by a person and stays.
    var cleanName: String {
        guard !contains(where: \.isLowercase) else { return self }
        let lead: Set<String> = ["COMPRA", "COMPRAS", "PAG", "PAGAMENTO", "PAGAMENTOS", "DD", "DEBITO", "DIRETO", "CARTAO",
                                 "MB", "WAY", "CONTACTLESS", "TRF", "TRANSF", "TR", "IPS"]
        let joining: Set<String> = ["DE", "DO", "DA", "DOS", "DAS", "E"]
        let capitals: Set<String> = ["EDP", "MEO", "NOS", "STCP", "IKEA", "FNAC", "KFC", "BK", "HBO", "ATM", "CGD", "EMEL", "IRS"]
        var words = split(whereSeparator: \.isWhitespace).map(String.init)
        // Card numbers, hidden numbers and dates say nothing about who was paid.
        words.removeAll { w in
            w.contains("•") || (w.contains(where: \.isNumber) && w.allSatisfy { $0.isNumber || "-/.:*".contains($0) }
                                && (w.count >= 4 || w.hasPrefix("*")))
        }
        var stripped = false
        while let first = words.first, words.count > 1,
              lead.contains(first.folded) || (stripped && ["DE", "DO", "DA", "A", "PARA"].contains(first.folded)) {
            words.removeFirst()
            stripped = true
        }
        guard !words.isEmpty else { return self }
        return words.enumerated().map { i, w in
            if capitals.contains(w) { return w }
            if i > 0, joining.contains(w) { return w.lowercased() }
            return w.prefix(1) + w.dropFirst().lowercased()
        }.joined(separator: " ")
    }
}

private let namesSection = "names"

public extension VaultData {
    /// The owner's own names, by merchant.
    var merchantNames: [String: String] { (try? sections.value([String: String].self, for: namesSection)) ?? [:] }

    func shownName(_ text: String) -> String { merchantNames[text.merchantKey] ?? text.cleanName }

    /// Renames the merchant of `text` for all its rows. An empty name goes back to the clean one.
    /// False, and nothing changes, when the stored names cannot be read.
    @discardableResult
    mutating func renameMerchant(of text: String, to name: String) -> Bool {
        do {
            var names = try sections.value([String: String].self, for: namesSection) ?? [:]
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines).hidingLongNumbers
            names[text.merchantKey] = name.isEmpty ? nil : name
            try sections.set(names, for: namesSection)
            return true
        } catch {
            return false
        }
    }
}
