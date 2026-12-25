import Foundation

// The tables of an HTML page, as some bank ".xls" files really are. Only the text is read: nothing
// is rendered or loaded, and broken markup gives what can be told from it.

enum HTMLTable {
    typealias Rows = [(line: Int, cells: [String])]

    static func isPage(_ text: String) -> Bool {
        text.drop(while: \.isWhitespace).first == "<" && text.range(of: "<table", options: .caseInsensitive) != nil
    }

    private struct Table {
        var rows: Rows = []
        var row: (line: Int, cells: [String])?
        var cell: (bytes: [UInt8], span: Int)?

        mutating func closeCell() {
            guard let c = cell else { return }
            row?.cells.append(HTMLTable.text(c.bytes))
            row?.cells.append(contentsOf: repeatElement("", count: c.span - 1))
            cell = nil
        }
        mutating func closeRow() {
            closeCell()
            if let r = row, !r.cells.isEmpty { rows.append(r) }
            row = nil
        }
    }

    /// Every table of the page, each row with the line of the file it starts on. A table inside
    /// a cell is a table of its own, and its text is not part of that cell.
    static func tables(_ page: String) -> [Rows] {
        let s = Array(page.utf8), end = s.count
        var done: [Rows] = [], open: [Table] = []
        var i = 0, line = 1, counted = 0

        /// Where `word` next starts, ignoring case, or the end.
        func find(_ word: String, from: Int) -> Int {
            let w = Array(word.utf8)
            var j = from
            while j + w.count <= end {
                if (0..<w.count).allSatisfy({ lower(s[j + $0]) == w[$0] }) { return j }
                j += 1
            }
            return end
        }
        func past(_ byte: UInt8, from: Int) -> Int {
            var j = from
            while j < end, s[j] != byte { j += 1 }
            return min(j + 1, end)
        }
        func add(_ bytes: ArraySlice<UInt8>) {
            guard let t = open.indices.last else { return }
            open[t].cell?.bytes.append(contentsOf: bytes)
        }

        while i < end {
            if s[i] != UInt8(ascii: "<") {
                var j = i
                while j < end, s[j] != UInt8(ascii: "<") { j += 1 }
                add(s[i..<j])
                i = j
                continue
            }
            let next: UInt8 = i + 1 < end ? s[i + 1] : 0
            if s[i...].starts(with: "<!--".utf8) {
                i = min(find("-->", from: i + 4) + 3, end)
                continue
            }
            if next == UInt8(ascii: "!") || next == UInt8(ascii: "?") { i = past(UInt8(ascii: ">"), from: i); continue }
            let closing = next == UInt8(ascii: "/")
            var j = i + (closing ? 2 : 1)
            guard j < end, isLetter(s[j]) else { add(s[i...i]); i += 1; continue }
            var name: [UInt8] = []
            while j < end, isLetter(s[j]) || (0x30...0x39).contains(s[j]) || s[j] == UInt8(ascii: ":") {
                name.append(lower(s[j])); j += 1
            }
            let tag = String(decoding: name, as: UTF8.self)
            let (after, span) = attributes(s, from: j)
            while counted < i {
                if s[counted] == 10 || (s[counted] == 13 && (counted + 1 == end || s[counted + 1] != 10)) { line += 1 }
                counted += 1
            }
            i = after

            if !closing, tag == "script" || tag == "style" {
                i = find("</" + tag, from: i)
                continue
            }
            if tag == "table" {
                if !closing { open.append(Table()) }
                else if var t = open.popLast() { t.closeRow(); done.append(t.rows) }
                continue
            }
            guard let t = open.indices.last else { continue }
            switch tag {
            case "tr":
                open[t].closeRow()
                if !closing { open[t].row = (line, []) }
            case "td", "th":
                open[t].closeCell()
                if !closing {
                    if open[t].row == nil { open[t].row = (line, []) }
                    open[t].cell = ([], span)
                }
            case "thead", "tbody", "tfoot": open[t].closeRow()
            case "br", "p", "div", "li": open[t].cell?.bytes.append(32)
            default: break
            }
        }
        while var t = open.popLast() { t.closeRow(); done.append(t.rows) }
        return done
    }

    private static func isLetter(_ b: UInt8) -> Bool { (0x61...0x7A).contains(b | 0x20) }
    private static func lower(_ b: UInt8) -> UInt8 { (0x41...0x5A).contains(b) ? b | 0x20 : b }
    private static func isSpace(_ b: UInt8) -> Bool { b == 32 || (9...13).contains(b) }

    /// Where the tag that is open at `from` ends, and its colspan. A `<` outside quotes also ends
    /// it, so that a tag that was never closed does not swallow the next one.
    private static func attributes(_ s: [UInt8], from: Int) -> (end: Int, span: Int) {
        var i = from, span = 1
        while i < s.count {
            if s[i] == UInt8(ascii: ">") { return (i + 1, span) }
            if s[i] == UInt8(ascii: "<") { return (i, span) }
            if isSpace(s[i]) || s[i] == UInt8(ascii: "/") || s[i] == UInt8(ascii: "=") { i += 1; continue }
            var name: [UInt8] = []
            while i < s.count, !isSpace(s[i]), !"=<>/".utf8.contains(s[i]) { name.append(lower(s[i])); i += 1 }
            while i < s.count, isSpace(s[i]) { i += 1 }
            guard i < s.count, s[i] == UInt8(ascii: "=") else { continue }
            i += 1
            while i < s.count, isSpace(s[i]) { i += 1 }
            guard i < s.count else { break }
            var value = s[i..<i]
            if s[i] == UInt8(ascii: "\"") || s[i] == UInt8(ascii: "'"), let close = s[(i + 1)...].firstIndex(of: s[i]) {
                value = s[(i + 1)..<close]
                i = close + 1
            } else {
                let start = i
                while i < s.count, !isSpace(s[i]), s[i] != UInt8(ascii: ">"), s[i] != UInt8(ascii: "<") { i += 1 }
                value = s[start..<i]
            }
            if name.elementsEqual("colspan".utf8) {
                let digits = String(decoding: value, as: UTF8.self).filter(\.isNumber)
                span = min(max(Int(digits) ?? 1, 1), 100)
            }
        }
        return (s.count, span)
    }

    /// The text of a cell: entities read, and every run of spaces and line breaks made one space.
    private static func text(_ bytes: [UInt8]) -> String {
        let decoded = entities(String(decoding: bytes, as: UTF8.self))
        return StatementText.repaired(decoded.split(whereSeparator: \.isWhitespace).joined(separator: " "))
    }

    private static let named: [String: String] = {
        var out = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "euro": "€", "minus": "-",
                   "ndash": "–", "mdash": "—", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "hellip": "…", "bull": "•"]
        // The Latin-1 names, in the order of their code points from 160 on.
        let latin = """
        nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute micro \
        para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil \
        Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave \
        Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml \
        igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute \
        thorn yuml
        """
        for (i, name) in latin.split(whereSeparator: \.isWhitespace).enumerated() {
            out[String(name)] = String(Character(Unicode.Scalar(UInt8(160 + i))))
        }
        return out
    }()

    /// Anything not known stays as it is written.
    private static func entities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var parts = s.components(separatedBy: "&")
        var out = parts.removeFirst()
        for part in parts {
            if let semi = part.utf8.prefix(12).firstIndex(of: UInt8(ascii: ";")),
               let c = character(String(part[..<semi])) {
                out += c + part[part.utf8.index(after: semi)...]
            } else {
                out += "&" + part
            }
        }
        return out
    }

    private static func character(_ name: String) -> String? {
        guard name.hasPrefix("#") else { return named[name] }
        let digits = name.dropFirst()
        let hex = digits.first == "x" || digits.first == "X"
        guard let n = UInt32(hex ? digits.dropFirst() : digits, radix: hex ? 16 : 10), n > 0 else { return nil }
        // Pages use 128 to 159 for what Windows-1252 has there.
        if (128...159).contains(n) { return String(data: Data([UInt8(n)]), encoding: .windowsCP1252) }
        return Unicode.Scalar(n).map { String(Character($0)) }
    }
}
