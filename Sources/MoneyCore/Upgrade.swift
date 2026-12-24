import Foundation

public extension VaultData {
    /// Brings a 0.1 file up to date, once. Amounts, dates, accounts and categories already set stay as they are.
    @discardableResult
    mutating func upgrade() -> Bool {
        guard version == 1 else { return false }
        version = 2
        let seed = VaultData.starter()

        for s in seed.categories {
            if let i = categories.firstIndex(where: { $0.name.folded == s.name.folded }) {
                if categories[i].role == nil { categories[i].role = s.role }
            } else {
                categories.append(s)
            }
        }

        // Rules and "Not regular" choices made under the old merchant keys follow them to the new ones.
        // This comes before the starter rules, so that one of those never takes a merchant the owner has set.
        var moved: [(old: String, new: String)] = []
        var seen: Set<String> = []
        for t in transactions {
            let old = v1MerchantKey(t.text), new = t.text.hidingLongNumbers.merchantKey
            if old != new, seen.insert(old + "\n" + new).inserted { moved.append((old, new)) }
        }
        var taken = Set(rules.map(\.contains))
        for r in rules.reversed() {
            for m in moved where m.old == r.contains && m.old.hidingLongNumbers != m.new {
                if taken.insert(m.new).inserted { rules.append(Rule(contains: m.new, categoryID: r.categoryID)) }
            }
        }
        let ignored = Set(ignoredSubscriptions)
        for m in moved where ignored.contains(m.old) && m.old.hidingLongNumbers != m.new && !ignoredSubscriptions.contains(m.new) {
            ignoredSubscriptions.append(m.new)
        }

        let known = Set(rules.map(\.contains.merchantKey))
        for s in seed.categories {
            guard let id = categories.first(where: { $0.name.folded == s.name.folded })?.id else { continue }
            rules += seed.rules.filter { $0.categoryID == s.id && !known.contains($0.contains.merchantKey) }
                .map { Rule(contains: $0.contains, categoryID: id) }
        }

        for i in rules.indices { rules[i].contains = rules[i].contains.hidingLongNumbers }
        ignoredSubscriptions = ignoredSubscriptions.map(\.hidingLongNumbers)
        for i in transactions.indices {
            transactions[i].text = transactions[i].text.hidingLongNumbers
            transactions[i].note = transactions[i].note.hidingLongNumbers
        }

        let matcher = Matcher(self)
        for i in transactions.indices where transactions[i].categoryID == nil && !transactions[i].isTransfer {
            transactions[i].categoryID = matcher.category(for: transactions[i].text)
        }
        return true
    }
}

/// The merchant key as 0.1 worked it out. Never change it: it is how old rules are found.
private func v1MerchantKey(_ text: String) -> String {
    let noise: Set<String> = ["COMPRA", "COMPRAS", "PAG", "PAGAMENTO", "DD", "DEBITO", "DIRETO", "CARTAO", "MB", "WAY", "TRF", "DE", "DO", "DA", "CONTACTLESS"]
    let words = text.folded.split { !($0.isLetter || $0 == ".") }.map(String.init).filter { $0.count > 1 && !noise.contains($0) }
    return words.isEmpty ? text.folded : words.prefix(3).joined(separator: " ")
}

// MARK: Long numbers

public extension String {
    /// Account, card and reference numbers cut to their last three characters. Dates stay.
    var hidingLongNumbers: String {
        LongNumbers.kept.rewrite(self, { LongNumbers.isKept($0) ? $0 : nil }, between: { part in
            let noIBAN = LongNumbers.iban.rewrite(part) { LongNumbers.hide($0.filter { $0.isLetter || $0.isNumber }, atLeast: 15) }
            return LongNumbers.hidden.rewrite(noIBAN, { $0 }, between: { rest in
                LongNumbers.digits.rewrite(rest) { LongNumbers.hide($0.filter(\.isNumber), atLeast: 7) }
            })
        })
    }
}

private enum LongNumbers {
    static let mask = "•••[A-Za-z0-9]{3}"
    static let hidden = regex(mask)
    /// What is left alone, and also never joined to the digits beside it: a date, or a number already hidden.
    static let kept = regex(mask + #"|(?<![0-9])(?:[0-9]{1,2}([-.])[0-9]{1,2}\1(?:[0-9]{4}|[0-9]{2})|[0-9]{4}([-.])[0-9]{1,2}\2[0-9]{1,2})(?![0-9])"#)
    /// In one piece, or in groups with an optional bank code first.
    static let iban = regex(#"(?<![A-Za-z0-9])[A-Za-z]{2}[0-9]{2}(?:[A-Za-z0-9]{11,30}(?![A-Za-z0-9])|(?:[ .-][A-Za-z]{4})?(?:[ .-][0-9]+)+)"#)
    static let digits = regex("[0-9]+(?:[ .-][0-9]+)*")

    static func regex(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }

    static func isKept(_ s: String) -> Bool {
        if s.hasPrefix("•") { return true }
        let p = s.split { "-.".contains($0) }
        let yearFirst = p[0].count == 4
        guard let d = Int(p[yearFirst ? 2 : 0]), let m = Int(p[1]), let y = Int(p[yearFirst ? 0 : 2]) else { return false }
        return (1...31).contains(d) && (1...12).contains(m) && (y < 100 || (1900...2100).contains(y))
    }

    static func hide(_ number: String, atLeast: Int) -> String? {
        number.count >= atLeast ? "•••" + number.suffix(3) : nil
    }
}

private extension NSRegularExpression {
    /// Replaces each match, unless `match` returns nil, and passes the text between them through `between`.
    func rewrite(_ s: String, _ match: (String) -> String?, between: (String) -> String = { $0 }) -> String {
        var out = "", from = s.startIndex
        for m in matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let r = Range(m.range, in: s), let new = match(String(s[r])) else { continue }
            out += between(String(s[from..<r.lowerBound])) + new
            from = r.upperBound
        }
        return out + between(String(s[from...]))
    }
}
