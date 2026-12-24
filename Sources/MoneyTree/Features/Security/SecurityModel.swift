import Foundation
import MoneyCore
import SwiftUI
import UniformTypeIdentifiers

struct CSVFile: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = "" }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data("\u{FEFF}\(text)".utf8)) // the mark makes Excel read accents
    }
}

extension Store {
    func exportCSV() -> String {
        func q(_ s: String) -> String {
            // A leading = + - @ would run as a formula in Excel.
            let safe = s.first.map { "=+-@".contains($0) } == true ? "'" + s : s
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        var out = "Date;Account;Description;Category;Amount;Transfer;Note\n"
        for t in data.transactions.sorted(by: { $0.date < $1.date }) {
            let amount = String(format: "%@%d,%02d", t.cents < 0 ? "-" : "", abs(t.cents) / 100, abs(t.cents) % 100)
            out += [f.string(from: t.date), q(account(t.accountID)?.name ?? ""), q(t.text), q(category(t.categoryID)?.name ?? ""),
                    amount, t.isTransfer ? "yes" : "no", q(t.note)].joined(separator: ";") + "\n"
        }
        return out
    }
}
