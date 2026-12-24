import CryptoKit
import Foundation
import MoneyCore

/// A vault from before `sections`, written out by hand with invented rows.
private let beforeSections = """
{"version":2,
 "accounts":[{"id":"00000000-0000-0000-0000-0000000000A1","name":"Test bank","kind":"Current","openingCents":5000}],
 "categories":[{"id":"00000000-0000-0000-0000-0000000000C1","name":"Food","symbol":"cart","budgetCents":5000}],
 "transactions":[{"id":"00000000-0000-0000-0000-0000000000B1","accountID":"00000000-0000-0000-0000-0000000000A1","date":800000000,"text":"INVENTED SHOP","cents":-1234,"categoryID":"00000000-0000-0000-0000-0000000000C1","isTransfer":false,"note":"a note"}],
 "rules":[{"id":"00000000-0000-0000-0000-0000000000D1","contains":"INVENTED","categoryID":"00000000-0000-0000-0000-0000000000C1"}],
 "goals":[{"id":"00000000-0000-0000-0000-0000000000E1","name":"Test goal","targetCents":90000,"savedCents":100,"due":820000000}],
 "holdings":[{"id":"00000000-0000-0000-0000-0000000000F1","name":"Test fund","quantity":9.4,"costCents":98000,"valueCents":112640,"updated":800000000}],
 "ignoredSubscriptions":["INVENTED GYM"],
 "bank":{"links":[{"key":"invented-key","name":"Invented","bankCents":-250}],"questions":[]},
 "lastCopy":800000000}
"""

/// The same, as a later version might have left it.
private let withUnknown = String(beforeSections.dropLast()) + """
,
 "futureThing":{"big":9223372036854775807,"yes":true,"one":1,"nothing":null,"list":[[1,"two",{"three":3.5}]],"exact":0.1234567890123456789},
 "sections":{"other":{"cents":9007199254740993,"flag":false,"zero":0,"nothing":null,"list":[1,[2]]},
             "sample":{"cents":9007199254740993,"later":"kept","label":"old","inner":{"a":1,"later":true},
                       "items":[{"id":"x","n":1,"later":"x"},{"id":"y","n":2,"later":"y"}]},
             "broken":{"cents":"not a number"}}}
"""

/// Every field there is, optional ones too, as a later version numbered 3 might leave it.
private let everything = """
{"version":3,
 "accounts":[{"id":"00000000-0000-0000-0000-0000000000A1","name":"Test bank","kind":"Current","openingCents":-9007199254740993}],
 "categories":[{"id":"00000000-0000-0000-0000-0000000000C1","name":"Food","symbol":"cart","budgetCents":5000,"tax":"Health","role":"bills"}],
 "transactions":[{"id":"00000000-0000-0000-0000-0000000000B1","accountID":"00000000-0000-0000-0000-0000000000A1","date":800000000.123456,"text":"INVENTED \\"SHOP\\" / ção","cents":-1234,"categoryID":"00000000-0000-0000-0000-0000000000C1","isTransfer":true,"note":"a note","pending":false,"wasPending":"2026-5-9|-1200|INVENTED SHOP","bankRef":"invented-ref","fromBank":true}],
 "rules":[{"id":"00000000-0000-0000-0000-0000000000D1","contains":"INVENTED","categoryID":"00000000-0000-0000-0000-0000000000C1"}],
 "goals":[{"id":"00000000-0000-0000-0000-0000000000E1","name":"Test goal","targetCents":90000,"savedCents":100,"due":820000000}],
 "holdings":[{"id":"00000000-0000-0000-0000-0000000000F1","name":"Test fund","quantity":0.123456789,"costCents":98000,"valueCents":112640,"updated":800000000}],
 "ignoredSubscriptions":["INVENTED GYM"],
 "bank":{"links":[{"key":"invented-key","name":"Invented","accountID":"00000000-0000-0000-0000-0000000000A1","bankCents":-250}],
         "lastUpdate":800000000.5,"consentEnds":810000000,
         "questions":[{"id":"00000000-0000-0000-0000-000000000011","existing":"00000000-0000-0000-0000-0000000000B1",
                       "row":{"id":"00000000-0000-0000-0000-0000000000B2","accountID":"00000000-0000-0000-0000-0000000000A1","date":800000000,"text":"INVENTED","cents":-1,"isTransfer":false,"note":""}}]},
 "lastCopy":800000000.25,
 "sections":{"later":{"cents":9007199254740993,"list":[null,{"yes":true}]}},
 "futureThing":{"one":1,"nothing":null}}
"""

private struct Exact: Codable, Equatable { var amount: Decimal; var day: Date; var raw: Data; var ratio: Double; var big: UInt64 }

private struct Sample: Codable, Equatable {
    struct Inner: Codable, Equatable { var a: Int }
    struct Item: Codable, Equatable { var id: String; var n: Int }
    var cents: Int
    var label: String?
    var inner: Inner
    var items: [Item]
}

func sectionChecks(in root: URL, _ check: (String, Bool) -> Void) {
    let v = Vault(url: root.appendingPathComponent("t.vault"),
                  service: "pt.henrique.moneytree.sections.selftest.\(UUID().uuidString)")
    defer { v.deleteKey(); try? FileManager.default.removeItem(at: root) }
    let key = SymmetricKey(size: .bits256)

    /// Seals hand-written JSON the way the app seals a vault, then opens it.
    func open(_ json: String) throws -> VaultData {
        let header = Data("MTV1".utf8)
        let box = try AES.GCM.seal(Data(json.utf8), using: key, authenticating: header)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try (header + box.combined!).write(to: v.url)
        return try v.recover(with: Vault.text(for: key)).0
    }
    func value(_ json: String) -> JSONValue? { try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)) }
    func tree(_ d: VaultData) -> [String: JSONValue] {
        guard let data = try? JSONEncoder().encode(d),
              case .object(let o)? = try? JSONDecoder().decode(JSONValue.self, from: data) else { return [:] }
        return o
    }

    do {
        let old = try open(beforeSections)
        check("opens a vault from before sections with nothing lost",
              old.version == 2 && old.accounts.map(\.openingCents) == [5_000] && old.categories.map(\.budgetCents) == [5_000]
              && old.transactions.map(\.cents) == [-1_234] && old.transactions.first?.note == "a note"
              && old.rules.map(\.contains) == ["INVENTED"] && old.goals.map(\.savedCents) == [100]
              && old.holdings.map(\.valueCents) == [112_640] && old.ignoredSubscriptions == ["INVENTED GYM"]
              && old.bank?.links.first?.bankCents == -250 && old.lastCopy == Date(timeIntervalSinceReferenceDate: 800_000_000)
              && old.sections.keys.isEmpty && old.unknown.isEmpty)
        check("saving it adds no key", value(beforeSections) == .object(tree(old)))

        // A field added to VaultData and left out of its coding would be silently lost.
        let stored = Set(Mirror(reflecting: VaultData()).children.compactMap(\.label)).subtracting(["unknown"])
        check("every field of the data is saved", stored == VaultData.knownKeys)

        var d = try open(withUnknown)
        let before = tree(d)
        d.ignoredSubscriptions = ["CHANGED"]
        d.lastCopy = nil
        try v.save(d, key)
        var again = try v.open().0
        let after = tree(again)
        check("an unknown top-level key survives a save",
              before["futureThing"] != nil && after["futureThing"] == before["futureThing"] && again.ignoredSubscriptions == ["CHANGED"])
        check("an unknown key never brings back a known field", again.lastCopy == nil && after["lastCopy"] == nil
              && Set(again.unknown.keys) == ["futureThing"])
        check("an unknown section survives a save", before["sections"] != nil && after["sections"] == before["sections"])
        check("large and exact numbers, booleans and nulls survive", after["futureThing"] == value(
              #"{"big":9223372036854775807,"yes":true,"one":1,"nothing":null,"list":[[1,"two",{"three":3.5}]],"exact":0.1234567890123456789}"#)
              && value("true") != value("1") && value("9223372036854775807") == .int(.max))

        check("an absent section reads as nothing", try again.sections.value(Sample.self, for: "absent") == nil)
        var refused = false
        do { _ = try again.sections.value(Sample.self, for: "broken") } catch { refused = true }
        var notWritten = false
        let replacement = Sample(cents: 1, label: nil, inner: .init(a: 1), items: [])
        do { try again.sections.set(replacement, for: "broken") } catch { notWritten = true }
        check("an unreadable section is not overwritten", refused && notWritten && tree(again)["sections"] == after["sections"])

        guard var sample = try again.sections.value(Sample.self, for: "sample") else { return check("reads a section", false) }
        check("a section keeps a large amount exactly", sample.cents == 9_007_199_254_740_993)
        sample.label = nil
        sample.inner.a = 2
        sample.items = [.init(id: "y", n: 3), .init(id: "z", n: 4)]
        try again.sections.set(sample, for: "sample")
        try v.save(again, key)
        let last = try v.open().0
        let read = try last.sections.value(Sample.self, for: "sample")
        check("unknown fields in a section survive a rewrite", read == sample && last.sections.raw(for: "sample") == value(
              #"{"cents":9007199254740993,"later":"kept","inner":{"a":2,"later":true},"items":[{"id":"y","n":3,"later":"y"},{"id":"z","n":4}]}"#))

        var copy = last
        try copy.sections.set(Int.max, for: "added")
        let opened = try Vault.openCopy(v.copyData(copy, key), recoveryKey: Vault.text(for: key)).0
        check("an encrypted copy keeps sections and unknown keys", try opened.sections.value(Int.self, for: "added") == .max
              && opened.sections.keys == ["added", "broken", "other", "sample"] && opened.unknown == copy.unknown)
        copy.sections.remove("broken")
        check("a section can be removed", !copy.sections.contains("broken") && copy.sections.keys == ["added", "other", "sample"])

        // Numbers, against what the text itself says.
        let numbers = ["0", "-1", "9223372036854775807", "-9223372036854775808", "18446744073709551615", "123456789012345678901234567890",
                       "0.1", "9.4", "800000000.123456", "9007199254740992.5", "12345678901234567.89", "1.00000000000000000001",
                       "-1234567890123456789.01", "18446744073709551614.5", "1e19", "1.5e100"]
        for n in numbers {
            let back = value(n).flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
            check("the number \(n) survives", back.flatMap { Decimal(string: $0) } == Decimal(string: n))
        }
        for n in [Double.greatestFiniteMagnitude, .leastNonzeroMagnitude, 1e-200, 1.2345678901234567e-130, 1e300, 1.8446744073709552e19, .pi] {
            let back = value("\(n)").flatMap { try? JSONEncoder().encode($0) }.flatMap { try? JSONDecoder().decode(Double.self, from: $0) }
            check("the number \(n) survives", back == n)
        }
        let exact = Exact(amount: Decimal(string: "12345678901234567.89")!, day: Date(timeIntervalSinceReferenceDate: 800_000_000.123456),
                          raw: Data([0, 255, 62, 63]), ratio: 0.1 + 0.2, big: .max)
        var held = VaultData()
        try held.sections.set(exact, for: "exact")
        try held.sections.set(exact, for: "exact")
        try v.save(held, key)
        check("a section keeps exact amounts, dates and data", try v.open().0.sections.value(Exact.self, for: "exact") == exact)

        // A dictionary by UUID is written as a list of key, value, key, value, in any order.
        struct Setting: Codable, Equatable { var on: Bool }
        struct LaterSetting: Codable, Equatable { var on: Bool; var limit: Int? }
        let ids = (0..<20).map { _ in UUID() }
        var perID = VaultData()
        try perID.sections.set(Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, LaterSetting(on: true, limit: $0)) }), for: "by id")
        var seenNow = try perID.sections.value([UUID: Setting].self, for: "by id") ?? [:]
        seenNow[ids[0]]?.on = false
        seenNow[ids[1]] = nil
        let added = UUID()
        seenNow[added] = Setting(on: true)
        try perID.sections.set(seenNow, for: "by id")
        var expected = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, LaterSetting(on: $0 != 0, limit: $0)) })
        expected[ids[1]] = nil
        expected[added] = LaterSetting(on: true)
        check("unknown fields stay with their own key", try perID.sections.value([UUID: LaterSetting].self, for: "by id") == expected)

        // Older shapes, and null where a value may be absent.
        for (name, json) in [("0.1", vault01), ("version 2", vault02), ("before the bank link", vault03)] {
            check("a file from \(name) is saved with the same contents", value(json) == .object(tree(try open(json))))
        }
        let nulls = vault02.replacingOccurrences(of: #"{"version":2,"#, with: #"{"version":2,"bank":null,"lastCopy":null,"sections":null,"#)
            .replacingOccurrences(of: #""note":"""#, with: #""note":"","categoryID":null,"pending":null"#)
        let fromNulls = try open(nulls)
        check("null reads as absent", nulls != vault02 && value(vault02) == .object(tree(fromNulls)))

        // A file from a later version, through everything that writes one.
        func whole(_ d: VaultData) -> Bool { value(everything) == .object(tree(d)) }
        var later = try open(everything)
        check("the sample has every field", Set(tree(later).keys).subtracting(["futureThing"]) == VaultData.knownKeys)
        check("a later version's file is saved with the same contents", whole(later))
        check("a later version's file is not upgraded", !later.upgrade() && whole(later))
        try v.save(later, key)
        try v.save(later, key)
        try Data("not a vault".utf8).write(to: v.url)
        check("restoring the backup keeps it all", whole(try v.restoreBackup().0))
        let new = SymmetricKey(size: .bits256)
        check("changing the key keeps it all", try v.changeKey(from: key, to: new) && whole(try v.open().0))
        let inside = try Vault.openCopy(v.copyData(later, new), recoveryKey: Vault.text(for: new)).0
        try v.save(VaultData(), new)
        try v.replace(with: inside, new)
        check("restoring a copy over other data keeps it all", whole(try v.open().0))

        for damaged in [false, true] {
            let folder = root.appendingPathComponent(damaged ? "damaged" : "empty")
            let w = Vault(url: folder.appendingPathComponent("t.vault"), service: v.service + (damaged ? ".damaged" : ".empty"))
            defer { w.deleteKey() }
            if damaged {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data("not a vault".utf8).write(to: w.url)
                _ = try w.restoreOverUnopened(inside, copyKey: new)
            } else {
                _ = try w.restoreOnEmpty(inside, copyKey: new)
            }
            check("restoring a copy where the data is \(damaged ? "damaged" : "missing") keeps it all", whole(try w.open().0))
        }

        var first = try open(vault01.replacingOccurrences(of: #"{"version":1,"#, with: #"{"version":1,"futureThing":[1],"sections":{"later":{"a":1}},"#))
        check("the upgrade from 0.1 keeps sections and unknown keys", first.upgrade() && first.unknown == ["futureThing": .array([.int(1)])]
              && first.sections.raw(for: "later") == .object(["a": .int(1)]))
    } catch { check("sections: \(error.localizedDescription)", false) }
}
