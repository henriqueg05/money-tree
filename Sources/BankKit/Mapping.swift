import BankShared
import CryptoKit
import Foundation

/// Turns Enable Banking's JSON into what the app sees. Money is read with integers only.
enum BankMapping {
    typealias Object = [String: Any]

    /// "12", "12.3" or "12.34" (more places only if they are zeros). A minus sign only for balances.
    static func cents(_ text: String, signed: Bool) -> Int? {
        var rest = Substring(text)
        var sign = 1
        if signed, rest.first == "-" { sign = -1; rest = rest.dropFirst() }
        let parts = rest.split(separator: ".", omittingEmptySubsequences: false)
        func digits(_ s: Substring) -> Bool { !s.isEmpty && s.allSatisfy { "0"..."9" ~= $0 } }
        guard parts.count <= 2, digits(parts[0]), parts[0].count <= 13, let whole = Int(parts[0]) else { return nil }
        var fraction = 0
        if parts.count == 2 {
            guard digits(parts[1]), parts[1].dropFirst(2).allSatisfy({ $0 == "0" }),
                  let value = Int((String(parts[1]) + "0").prefix(2)) else { return nil }
            fraction = value
        }
        return sign * (whole * 100 + fraction)
    }

    /// An `{currency, amount}` object in euros.
    static func money(_ value: Any?, signed: Bool) -> Int? {
        guard let object = value as? Object, object["currency"] as? String == "EUR",
              let amount = object["amount"] as? String else { return nil }
        return cents(amount, signed: signed)
    }

    static func day(_ value: Any?) -> String? {
        guard let text = value as? String,
              text.range(of: #"^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])($|T)"#,
                         options: .regularExpression) != nil
        else { return nil }
        return String(text.prefix(10))
    }

    private static let accountNumbers: [NSRegularExpression] = [
        // Portuguese IBAN in any grouping, any IBAN in groups of 4 (the first may be letters), then in one piece.
        #"PT ?50(?:[ .\-/]?\d){21}"#,
        #"[A-Z]{2}\d{2}(?:[ .\-]?[A-Z]{4})?(?:[ .\-]?(?=[A-Z]{0,3}\d)[A-Z0-9]{4}){2,7}(?:[ .\-]?\d{1,3})?"#,
        #"[A-Z]{2}\d{2}[A-Z0-9]{11,30}"#,
        // NIB, card numbers in groups, and any long run of digits.
        #"\d{4}[ .\-/]\d{4}[ .\-/]\d{11}[ .\-/]\d{2}"#,
        #"(?<!\d)\d{4}(?:[ .\-/]\d{4}){2,}(?:[ .\-/]\d{1,3}(?!\d))?"#,
        #"\d{9,}"#,
    ].map { try! NSRegularExpression(pattern: $0, options: .caseInsensitive) }

    /// One line, no control characters, and only the last 3 characters of anything like an account or card number.
    static func clean(_ text: String, limit: Int = 500) -> String {
        let visible = String(String.UnicodeScalarView(text.unicodeScalars.compactMap { s -> Unicode.Scalar? in
            if s.properties.isWhitespace { return " " }
            switch s.properties.generalCategory {
            case .control, .format: return nil
            default: return s
            }
        }))
        var result = visible.split(separator: " ").joined(separator: " ")
        for pattern in accountNumbers {
            let found = pattern.matches(in: result, range: NSRange(result.startIndex..., in: result))
            for match in found.reversed() {
                guard let range = Range(match.range, in: result) else { continue }
                let tail = result[range].filter { $0.isLetter || $0.isNumber }.suffix(3)
                result.replaceSubrange(range, with: "***" + tail)
            }
        }
        return String(result.prefix(limit))
    }

    /// The bank's reference, always hashed: it is only ever compared, and it can hold an account number in any form.
    static func reference(_ value: Any?) -> String? {
        let text = (value as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return "sha256:" + SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    enum Outcome: Equatable {
        case row(BankRow)
        /// Scheduled, cancelled, rejected or other: not a payment.
        case dropped
        /// In another currency. Never counted as euros.
        case foreign
        /// Could not be read.
        case skipped
    }

    /// Whether an `{currency, amount}` object names a currency other than the euro.
    static func isForeign(_ value: Any?) -> Bool {
        guard let currency = (value as? Object)?["currency"] as? String, !currency.isEmpty else { return false }
        return currency.uppercased() != "EUR"
    }

    static func row(_ value: Any) -> Outcome {
        guard let t = value as? Object, let status = t["status"] as? String else { return .skipped }
        let pending: Bool
        switch status {
        case "BOOK": pending = false
        case "PDNG", "HOLD": pending = true
        case "SCHD", "CNCL", "RJCT", "OTHR": return .dropped
        default: return .skipped
        }
        if isForeign(t["transaction_amount"]) { return .foreign }
        guard let amount = money(t["transaction_amount"], signed: false),
              let direction = t["credit_debit_indicator"] as? String, direction == "CRDT" || direction == "DBIT",
              let date = day(t["booking_date"]) ?? day(t["value_date"]) ?? day(t["transaction_date"])
        else { return .skipped }

        var text = ((t["remittance_information"] as? [Any]) ?? []).compactMap { $0 as? String }.joined(separator: " ")
        text = clean(text)
        if text.isEmpty {
            let other = t[direction == "DBIT" ? "creditor" : "debtor"] as? Object
            text = clean(other?["name"] as? String ?? "")
        }
        let mcc = (t["merchant_category_code"] as? String).flatMap {
            $0.count == 4 && $0.allSatisfy { "0"..."9" ~= $0 } ? $0 : nil
        }
        return .row(BankRow(ref: reference(t["entry_reference"]), date: date,
                            text: text.isEmpty ? "Bank transaction" : text,
                            cents: direction == "DBIT" ? -amount : amount, pending: pending, mcc: mcc,
                            balanceAfterCents: money(t["balance_after_transaction"], signed: true)))
    }

    static func balances(_ list: [Any]) -> (booked: Int?, available: Int?) {
        func first(_ types: [String]) -> Int? {
            for type in types {
                for case let b as Object in list where b["balance_type"] as? String == type {
                    if let value = money(b["balance_amount"], signed: true) { return value }
                }
            }
            return nil
        }
        return (first(["CLBD", "ITBD"]), first(["CLAV", "ITAV", "XPCD"]))
    }

    /// A balance the app would have used is there only in another currency.
    static func foreignBalance(_ list: [Any]) -> Bool {
        let foreign = list.compactMap { $0 as? Object }.filter { isForeign($0["balance_amount"]) }
        let euros = balances(list)
        guard !foreign.isEmpty, euros.booked == nil else { return false }
        return euros.available == nil || foreign.contains { ["CLBD", "ITBD"].contains($0["balance_type"] as? String ?? "") }
    }

    static func account(_ value: Any) -> StoredAccount? {
        guard let a = value as? Object, let uid = a["uid"] as? String, !uid.isEmpty else { return nil }
        let hash = (a["identification_hash"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? uid
        let id = a["account_id"] as? Object
        let number = (id?["iban"] as? String) ?? ((id?["other"] as? Object)?["identification"] as? String) ?? ""
        let name = [a["name"], a["product"]].compactMap { $0 as? String }.map { clean($0, limit: 80) }
            .first { !$0.isEmpty } ?? "Account"
        return StoredAccount(uid: uid, hash: hash, name: name,
                             ibanTail: String(number.filter { !$0.isWhitespace }.suffix(3)))
    }
}
