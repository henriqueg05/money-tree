import Foundation

// The bytes of a statement as text. The encoding is told from the content, and text that was
// decoded twice before it reached the file (CAFÃ‰ for CAFÉ) is put right.

enum StatementText {
    static func decode(_ raw: Data) -> String? {
        guard let s = read(raw) else { return nil }
        return repaired(s.replacingOccurrences(of: "\u{FEFF}", with: ""))
    }

    private static func read(_ raw: Data) -> String? {
        if raw.starts(with: [0xFF, 0xFE]) { return String(data: raw.dropFirst(2), encoding: .utf16LittleEndian) }
        if raw.starts(with: [0xFE, 0xFF]) { return String(data: raw.dropFirst(2), encoding: .utf16BigEndian) }
        // Without a mark, UTF-16 shows as zero bytes, nearly all on the same side of each pair.
        var zeros = [0, 0]
        let sample = raw.prefix(4096)
        for (i, byte) in sample.enumerated() where byte == 0 { zeros[i % 2] += 1 }
        if zeros.max()! > sample.count / 5, zeros.min()! * 10 < zeros.max()! {
            return String(data: raw, encoding: zeros[1] > zeros[0] ? .utf16LittleEndian : .utf16BigEndian)
        }
        if let s = String(data: raw, encoding: .utf8) { return s }
        let windows = String(data: raw, encoding: .windowsCP1252), mac = String(data: raw, encoding: .macOSRoman)
        guard let mac else { return windows }
        // Windows-1252 leaves a few bytes unused, and Mac Roman has letters on some of them.
        guard let windows else { return score(mac).total > 0 ? mac : nil }
        let w = score(windows)
        // Windows-1252 unless something in it looks wrong and Mac Roman reads better.
        return w.odd && score(mac).total > w.total ? mac : windows
    }

    private static let letters = Set("ÀÁÂÃÄÇÈÉÊËÌÍÎÏÑÒÓÔÕÖÙÚÛÜàáâãäçèéêëìíîïñòóôõöùúûüŠšŽžŒœŸ")
    private static let symbols = Set("€ºª°«»–—‘’“”•…·§£½¼¾²³\u{A0}")

    /// How much the characters outside ASCII look like Western text, and whether any of them looks wrong.
    private static func score(_ s: String) -> (total: Int, odd: Bool) {
        let c = Array(s)
        var total = 0, odd = false
        for i in c.indices where !c[i].isASCII {
            let x = c[i], before: Character = i > 0 ? c[i - 1] : " ", after: Character = i + 1 < c.count ? c[i + 1] : " "
            if letters.contains(x) {
                guard before.isLetter || after.isLetter else { continue }
                let fits = x.isUppercase ? before.isUppercase || !before.isLetter : before.isLowercase || after.isLowercase
                if fits { total += 2 } else { total -= 1; odd = true }
            } else if symbols.contains(x) {
                total += before.isLetter && after.isLetter && x != "’" ? 0 : 1
            } else {
                total -= 2; odd = true
            }
        }
        return (total, odd)
    }

    // MARK: Decoded twice

    /// The byte that Windows-1252 reads as this character. The five bytes it leaves unused stand for themselves.
    private static let windowsByte: [Unicode.Scalar: UInt8] = {
        var out: [Unicode.Scalar: UInt8] = [:]
        for b in UInt8(0x80)...0xBF {
            out[Unicode.Scalar(b)] = b
            if let c = String(data: Data([b]), encoding: .windowsCP1252)?.unicodeScalars.first { out[c] = b }
        }
        return out
    }()

    private static let restorable = Set((letters.union(symbols)).flatMap(\.unicodeScalars))

    /// Undoes UTF-8 read as Windows-1252, one field at a time. A field is only changed when every
    /// character outside ASCII in it is part of such a pair, so real text such as "SÃO" or "«MAÇÃ»" stays.
    static func repaired(_ s: String) -> String {
        guard s.unicodeScalars.contains(where: { $0 == "Ã" || $0 == "Â" || $0 == "â" }) else { return s }
        var out = String.UnicodeScalarView(), field: [Unicode.Scalar] = []
        func close() { out.append(contentsOf: restored(field) ?? field); field = [] }
        for c in s.unicodeScalars {
            if ";,\t\"\n\r".unicodeScalars.contains(c) { close(); out.append(c) } else { field.append(c) }
        }
        close()
        return String(out)
    }

    private static func restored(_ field: [Unicode.Scalar]) -> [Unicode.Scalar]? {
        var out: [Unicode.Scalar] = [], i = 0
        while i < field.count {
            let lead = field[i]
            if lead.isASCII { out.append(lead); i += 1; continue }
            let length = lead == "â" ? 3 : lead == "Ã" || lead == "Â" ? 2 : 0
            guard length > 0, i + length <= field.count else { return nil }
            let rest = field[(i + 1)..<(i + length)].compactMap { windowsByte[$0] }
            guard rest.count == length - 1,
                  let text = String(bytes: [UInt8(lead.value)] + rest, encoding: .utf8),
                  let c = text.unicodeScalars.first, restorable.contains(c) else { return nil }
            out.append(c); i += length
        }
        return out
    }

    /// Other ways a stored description may have been meant, for rows saved before the file was read properly.
    static func rereadings(_ text: String) -> [String] {
        guard !text.utf8.allSatisfy({ $0 < 0x80 }) else { return [] }
        var out: [String] = []
        let once = repaired(text)
        if once != text { out.append(once) }
        let now = score(text)
        if now.odd, let bytes = text.data(using: .windowsCP1252), let mac = String(data: bytes, encoding: .macOSRoman),
           score(mac).total > now.total { out.append(mac) }
        return out
    }

    static func looksBroken(_ text: String) -> Bool {
        let c = Array(text.unicodeScalars)
        for (i, x) in c.enumerated() where !x.isASCII {
            if x == "\u{FFFD}" || (0x80...0x9F).contains(x.value) { return true }
            guard i + 1 < c.count else { continue }
            let next = c[i + 1]
            if x == "Ã" || x == "Â", windowsByte[next] != nil, next != "\u{A0}", next != "«", next != "»" { return true }
            if x == "â", next == "€" || next == "‚" { return true }
            if x == "√", !next.isASCII { return true }
        }
        return false
    }
}

public extension String {
    /// Holds replacement characters or pairs that show the text was read in the wrong encoding.
    var looksBroken: Bool { StatementText.looksBroken(self) }
}
