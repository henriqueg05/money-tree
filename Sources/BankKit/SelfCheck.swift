import BankShared
import Foundation
import Security

// The helper's own checks: invented data, a throwaway key, a fake transport and no network.
// The one Keychain name used here is made up for the run, never the real one.

private let iban = "PT50999900001111222233344"
private let accountNumber = "999900001111222233344"

private final class FakeBank: BankTransport, @unchecked Sendable {
    typealias Answer = (status: Int, json: Any)
    private let lock = NSLock()
    private var seen: [URLRequest] = []
    var handler: (URLRequest) -> Answer = { _ in (500, [String: Any]()) }
    /// Keeps every request waiting until it is cancelled.
    var holds = false

    var requests: [URLRequest] { lock.withLock { seen } }
    func forget() { lock.withLock { seen = [] } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { seen.append(request) }
        await Task.yield()
        if holds { try await Task.sleep(nanoseconds: 10_000_000_000) }
        let answer = handler(request)
        let data = try JSONSerialization.data(withJSONObject: answer.json)
        return (data, HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: nil)!)
    }
}

private final class Clock: @unchecked Sendable {
    var date = Date(timeIntervalSince1970: 1_798_110_000) // 24 December 2026
    func advance(hours: Int) { date = date.addingTimeInterval(TimeInterval(hours * 3600)) }
    func advance(seconds: Int) { date = date.addingTimeInterval(TimeInterval(seconds)) }
}

/// Stands in for the old Keychain item. There is no way to write it, as there is none in the helper.
private final class FakeItem: OldItem, @unchecked Sendable {
    var data: Data?
    var refuses = false
    var deletes = 0
    init(_ data: Data?) { self.data = data }
    func read() throws -> Data? {
        if refuses { throw BankFailure(code: .keychain, message: "no") }
        return data
    }
    func delete() throws {
        if refuses { throw BankFailure(code: .keychain, message: "no") }
        deletes += 1
        data = nil
    }
}

private struct Checker {
    var lines: [BankCheckLine] = []
    mutating func check(_ name: String, _ ok: Bool) { lines.append(BankCheckLine(name: name, ok: ok)) }
}

private func query(_ request: URLRequest) -> [String: String] {
    let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
}

private func body(_ request: URLRequest) -> [String: Any] {
    request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
}

private func unbase64URL(_ text: Substring) -> Data {
    var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while s.count % 4 != 0 { s += "=" }
    return Data(base64Encoded: s) ?? Data()
}

private func pem(_ label: String, _ der: Data) -> Data {
    let text = der.base64EncodedString(options: .lineLength64Characters)
    return Data("-----BEGIN \(label)-----\r\n\(text)\r\n-----END \(label)-----\r\n".utf8)
}

private func der(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
    let n = content.count
    let length: [UInt8] = n < 128 ? [UInt8(n)] : n < 256 ? [0x81, UInt8(n)] : [0x82, UInt8(n >> 8), UInt8(n & 0xFF)]
    return [tag] + length + content
}

private func pkcs8(_ pkcs1: Data) -> Data {
    let algorithm = der(0x30, [0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01, 0x05, 0x00])
    return Data(der(0x30, der(0x02, [0]) + algorithm + der(0x04, [UInt8](pkcs1))))
}

private func transaction(_ changes: [String: Any?] = [:]) -> [String: Any] {
    var t: [String: Any] = [
        "status": "BOOK", "credit_debit_indicator": "DBIT", "booking_date": "2026-12-20",
        "transaction_amount": ["currency": "EUR", "amount": "12.34"],
        "remittance_information": ["COMPRA", "LOJA INVENTADA"],
    ]
    for (key, value) in changes { t[key] = value }
    return t
}

private func mapped(_ changes: [String: Any?]) -> BankRow? {
    if case .row(let row) = BankMapping.row(transaction(changes)) { return row }
    return nil
}

/// The checks behind `--selftest` and the XPC `selfCheck`.
public func bankSelfCheck() async -> [BankCheckLine] {
    var c = Checker()

    let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary
    guard let privateKey = SecKeyCreateRandomKey(attributes, nil), let publicKey = SecKeyCopyPublicKey(privateKey),
          let pkcs1 = SecKeyCopyExternalRepresentation(privateKey, nil) as Data?
    else {
        c.check("a throwaway key can be made", false)
        return c.lines
    }

    checkAddresses(&c)
    await checkRealTransport(&c)
    checkMapping(&c)
    checkPasted(&c)
    checkKeys(&c, pkcs1: pkcs1, publicKey: publicKey)
    await checkLink(&c, pem: pem("PRIVATE KEY", pkcs8(pkcs1)))
    await checkShapes(&c, pkcs1: pkcs1)
    await checkCancel(&c, pkcs1: pkcs1)
    await checkOldItem(&c, pkcs1: pkcs1)
    return c.lines
}

private func checkCancel(_ c: inout Checker, pkcs1: Data) async {
    var record = BankRecord(appID: "app-1", key: pkcs1)
    record.sessionID = "session-1"
    record.accounts = [StoredAccount(uid: "uid-1", hash: "a", name: "Conta", ibanTail: "123"),
                       StoredAccount(uid: "uid-2", hash: "b", name: "Conta", ibanTail: "456")]
    let bank = FakeBank()
    bank.holds = true
    let service = BankService(old: FakeItem(nil), transport: bank)
    let sent = record
    let running = Task { await service.fetch(longest: false, attempt: Date(), record: sent) }
    for _ in 0..<500 where bank.requests.isEmpty { try? await Task.sleep(nanoseconds: 10_000_000) }
    running.cancel()
    let reply = await running.value
    c.check("a cancelled update asks for nothing more", bank.requests.count == 1 && reply.value == nil && reply.failure != nil)

    bank.holds = false
    bank.forget()
    var dotted = true
    for id in [".", ".."] {
        record.sessionID = id
        let answer = await service.disconnect(record: record)
        dotted = dotted && answer.value?.endedAtBank == false
    }
    c.check("a session id of dots asks for nothing", dotted && bank.requests.isEmpty)
}

private func checkOldItem(_ c: inout Checker, pkcs1: Data) async {
    let record = BankRecord(appID: "app-1", key: pkcs1)
    let item = FakeItem(try? JSONEncoder().encode(record))
    let service = BankService(old: item, transport: FakeBank())
    let found = await service.oldItem()
    c.check("the old item is read and left in place",
            found.value == true && found.record == record && item.data != nil && item.deletes == 0)
    let removed = await service.removeOldItem()
    let after = await service.oldItem()
    c.check("the old item is deleted only when asked", removed.value == true && item.deletes == 1
            && after.value == false && after.record == nil)

    let damaged = FakeItem(Data("nonsense".utf8))
    let unread = await BankService(old: damaged, transport: FakeBank()).oldItem()
    item.refuses = true
    let refused = await service.oldItem()
    let kept = await service.removeOldItem()
    c.check("an old item that cannot be read or deleted is an error and stays",
            unread.failure?.code == .keychain && damaged.data != nil && damaged.deletes == 0
            && refused.failure?.code == .keychain && kept.failure?.code == .keychain && kept.value == nil)

    // A name of this run's own, which holds nothing.
    let none = KeychainItem(service: BankNames.service + ".selftest." + UUID().uuidString)
    let empty: Bool
    do { let data = try none.read(); try none.delete(); empty = data == nil } catch { empty = false }
    c.check("a missing Keychain item reads as none", empty)
}

private func checkAddresses(_ c: inout Checker) {
    func allowed(_ s: String) -> Bool { BankGuard.allows(URL(string: s)) }
    c.check("the bank's address is allowed",
            allowed("https://api.enablebanking.com/aspsps?country=PT") && allowed("https://api.enablebanking.com:443/x"))
    c.check("http is refused", !allowed("http://api.enablebanking.com/aspsps"))
    let others = [
        "https://example.com/", "https://enablebanking.com/", "https://api.enablebanking.com.example.com/",
        "https://example.com/api.enablebanking.com", "https://xapi.enablebanking.com/",
        "https://api.enablebanking.com./", "https://api%2Eenablebanking.com/", "https://\u{0430}pi.enablebanking.com/",
    ]
    c.check("other and look-alike hosts are refused", others.allSatisfy { !allowed($0) })
    let dressed = [
        "https://user@api.enablebanking.com/", "https://user:word@api.enablebanking.com/",
        "https://api.enablebanking.com@example.com/", "https://api.enablebanking.com:8443/",
    ]
    c.check("user names, passwords and other ports are refused", dressed.allSatisfy { !allowed($0) })
}

private func checkRealTransport(_ c: inout Checker) async {
    let real = SessionTransport()
    func refuses(_ address: String) async -> Bool {
        do { _ = try await real.send(URLRequest(url: URL(string: address)!)); return false }
        catch { return error is RefusedAddress }
    }
    let example = await refuses("https://example.com/")
    c.check("the helper refuses example.com", example)
    let plain = await refuses("http://api.enablebanking.com/")
    c.check("the real transport refuses http", plain)

    let config = real.session.configuration
    c.check("the session keeps no cache, cookies or passwords",
            config.urlCache == nil && config.httpCookieStorage == nil && !config.httpShouldSetCookies
            && config.urlCredentialStorage == nil)

    // A task that is never started, only to hand to the delegate.
    let here = URL(string: "https://api.enablebanking.com/")!
    let task = real.session.dataTask(with: here)
    let response = HTTPURLResponse(url: here, statusCode: 302, httpVersion: nil, headerFields: nil)!
    var answers: [URLRequest?] = []
    for target in ["https://api.enablebanking.com/other", "https://example.com/"] {
        real.delegate.urlSession(real.session, task: task, willPerformHTTPRedirection: response,
                                 newRequest: URLRequest(url: URL(string: target)!)) { answers.append($0) }
    }
    task.cancel()
    c.check("every redirect is refused",
            answers.count == 2 && answers.allSatisfy { $0 == nil } && real.session.delegate === real.delegate)
}

private func checkMapping(_ c: inout Checker) {
    func parse(_ text: String) -> Int? { BankMapping.cents(text, signed: false) }
    let good: [(String, Int)] = [("12.34", 1234), ("0.40", 40), ("0.4", 40), ("7", 700),
                                 ("1234567.89", 123_456_789), ("5.000", 500)]
    c.check("amounts are read as whole cents", good.allSatisfy { parse($0.0) == $0.1 })
    let unread = ["", "-1.00", "+1.00", "1,50", "1.234", ".5", "5.", "1 000", "1e3", "abc", "99999999999999999999"]
    c.check("amounts that cannot be read are refused", unread.allSatisfy { parse($0) == nil })
    c.check("money out is negative and money in positive",
            mapped([:])?.cents == -1234 && mapped(["credit_debit_indicator": "CRDT"])?.cents == 1234)

    let full = mapped(["entry_reference": "REF-1", "merchant_category_code": "5411",
                       "balance_after_transaction": ["currency": "EUR", "amount": "-3.05"]])
    c.check("every field of a row is mapped", full == BankRow(
        ref: BankMapping.reference("REF-1"), date: "2026-12-20", text: "COMPRA LOJA INVENTADA", cents: -1234, pending: false,
        mcc: "5411", balanceAfterCents: -305))
    c.check("an empty reference is no reference", ["", " "].allSatisfy { BankMapping.reference($0) == nil })

    c.check("booked, pending and held rows", mapped([:])?.pending == false
            && mapped(["status": "PDNG"])?.pending == true && mapped(["status": "HOLD"])?.pending == true)
    c.check("scheduled, cancelled, rejected and other rows are dropped",
            ["SCHD", "CNCL", "RJCT", "OTHR"].allSatisfy { BankMapping.row(transaction(["status": $0])) == .dropped })
    let bad: [[String: Any?]] = [
        ["transaction_amount": ["currency": "USD", "amount": "1.00"]], ["transaction_amount": nil],
        ["transaction_amount": ["currency": "EUR", "amount": 1]], ["credit_debit_indicator": nil],
        ["status": nil], ["booking_date": nil], ["booking_date": "20/12/2026"],
    ]
    c.check("foreign rows are refused and unreadable rows are skipped",
            BankMapping.row(transaction(bad[0])) == .foreign
            && bad.dropFirst().allSatisfy { BankMapping.row(transaction($0)) == .skipped } && BankMapping.row("text") == .skipped)

    c.check("the date is booking, else value, else transaction date",
            mapped(["value_date": "2026-12-18"])?.date == "2026-12-20"
            && mapped(["booking_date": nil, "value_date": "2026-12-18", "transaction_date": "2026-12-17"])?.date == "2026-12-18"
            && mapped(["booking_date": nil, "transaction_date": "2026-12-17"])?.date == "2026-12-17")

    let names: [String: Any?] = ["remittance_information": nil, "creditor": ["name": "Credor"], "debtor": ["name": "Devedor"]]
    var incoming = names
    incoming["credit_debit_indicator"] = "CRDT"
    c.check("the text falls back to the other side's name, then a plain label",
            mapped(names)?.text == "Credor" && mapped(incoming)?.text == "Devedor"
            && mapped(["remittance_information": [String]()])?.text == "Bank transaction")

    let numbers = [
        iban, "PT50 9999 0000 1111 2222 3334 4", "pt50999900001111222233344", "TRF\(iban)X",
        "9999.0000.11112222333.44", accountNumber, "4111 1111 1111 1111", "4111-1111-1111-1111", "123456789",
        "PT 50 9999 0000 1111 2222 3334 4", "pt50 9999 0000 11112222333 44", "PT50.999.900.001.111.222.233.344",
        "PT50/9999/0000/11112222333/44", "9999/0000/11112222333/44", "4111.1111.1111.1111",
        "NL91 ABNA 0417 1643 00", "gb29 nwbk 6016 1331 9268 19", "GB29NWBK60161331926819",
    ]
    c.check("account and card numbers are masked", numbers.allSatisfy { number in
        let text = BankMapping.clean("PARA \(number) FIM")
        return text.hasPrefix("PARA ") && text.contains("***") && text.hasSuffix("FIM")
            && text.filter(\.isNumber).count <= 5
    })
    let ordinary = "LOJA 12 DIA 24-12-2026 REF 12345678"
    c.check("ordinary text, dates and short numbers are kept", BankMapping.clean(ordinary) == ordinary)
    let hidden = BankMapping.reference("\(iban)-0001")
    c.check("a reference is always hashed and stays stable",
            ["REF-1", "GB29NWBK60161331926819", "4111 1111 1111 1111"].allSatisfy {
                BankMapping.reference($0)?.hasPrefix("sha256:") == true
            } && hidden?.hasPrefix("sha256:") == true && hidden == BankMapping.reference("\(iban)-0001")
            && hidden != BankMapping.reference("\(iban)-0002"))

    func balance(_ type: String, _ amount: String) -> [String: Any] {
        ["balance_type": type, "balance_amount": ["currency": "EUR", "amount": amount]]
    }
    let first = BankMapping.balances([balance("ITBD", "2.00"), balance("CLBD", "1.00"),
                                      balance("XPCD", "4.00"), balance("CLAV", "3.00")])
    let second = BankMapping.balances([balance("ITBD", "-2.00"), balance("XPCD", "4.00")])
    let third = BankMapping.balances([balance("ITAV", "5.00"), balance("OTHR", "9.00")])
    c.check("booked and available balances",
            first.booked == 100 && first.available == 300 && second.booked == -200 && second.available == 400
            && third.booked == nil && third.available == 500)

    let plain = BankMapping.account(["uid": "u1", "account_id": ["iban": iban]])
    let product = BankMapping.account(["uid": "u1", "name": "", "product": "Conta \(iban)", "identification_hash": "h"])
    c.check("an account keeps only the last 3 characters of its IBAN",
            plain?.ibanTail == "344" && plain?.name == "Account" && plain?.hash == "u1"
            && product?.name == "Conta ***344" && product?.hash == "h")
}

private func checkPasted(_ c: inout Checker) {
    func code(_ address: String) -> String? { (try? BankService.parse(address))?.code }
    c.check("the pasted address is read, with spaces around it or no scheme",
            code("  https://localhost/moneytree?code=abc&state=s\n") == "abc"
            && code("localhost/moneytree?state=s&code=a%2Bb") == "a+b")
    let wrong = [
        "https://api.enablebanking.com/auth?code=abc&state=s", "https://net24.example/login?code=abc",
        "http://localhost/moneytree?code=abc", "https://localhost.example.com/moneytree?code=abc",
        "https://localhost/other?code=abc", "https://localhost:8443/moneytree?code=abc",
        "https://localhost/moneytree?state=s", "https://localhost/moneytree", "code=abc", "",
    ]
    c.check("a login page or an address without a code is explained", wrong.allSatisfy { address in
        do { _ = try BankService.parse(address); return false }
        catch let f as BankFailure { return f.code == .noCode && f.message.contains("https://localhost/moneytree") }
        catch { return false }
    })
}

private func checkKeys(_ c: inout Checker, pkcs1: Data, publicKey: SecKey) {
    c.check("a PKCS#8 key is read", (try? BankKey.pkcs1(pem: pem("PRIVATE KEY", pkcs8(pkcs1)))) == pkcs1)
    c.check("a PKCS#1 key is read", (try? BankKey.pkcs1(pem: pem("RSA PRIVATE KEY", pkcs1))) == pkcs1)
    let notKeys = [Data("hello".utf8), pem("PRIVATE KEY", Data([0x30, 0x82, 0xFF])), pem("ENCRYPTED PRIVATE KEY", pkcs1)]
    c.check("other files are not keys", notKeys.allSatisfy { (try? BankKey.pkcs1(pem: $0)) == nil })

    let now = Date(timeIntervalSince1970: 1_798_110_000)
    let token = (try? BankKey.token(applicationID: "app-1", key: pkcs1, now: now)) ?? ""
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else { c.check("the token has three parts", false); return }
    let header = (try? JSONSerialization.jsonObject(with: unbase64URL(parts[0]))) as? [String: Any] ?? [:]
    let claims = (try? JSONSerialization.jsonObject(with: unbase64URL(parts[1]))) as? [String: Any] ?? [:]
    c.check("the token header", header.count == 3 && header["typ"] as? String == "JWT"
            && header["alg"] as? String == "RS256" && header["kid"] as? String == "app-1")
    c.check("the token body lasts 5 minutes", claims.count == 4 && claims["iss"] as? String == "enablebanking.com"
            && claims["aud"] as? String == "api.enablebanking.com"
            && claims["iat"] as? Int == 1_798_110_000 && claims["exp"] as? Int == 1_798_110_300)
    c.check("the token is base64url without padding",
            parts.allSatisfy { !$0.contains("=") && !$0.contains("+") && !$0.contains("/") })
    c.check("the signature verifies with the public key", SecKeyVerifySignature(
        publicKey, .rsaSignatureMessagePKCS1v15SHA256, Data("\(parts[0]).\(parts[1])".utf8) as CFData,
        unbase64URL(parts[2]) as CFData, nil))
}

/// Replies shaped like Enable Banking's reference, with things left out, added or unknown.
private func checkShapes(_ c: inout Checker, pkcs1: Data) async {
    func amount(_ text: String, _ currency: String = "EUR") -> [String: Any] { ["currency": currency, "amount": text] }
    let bare: [String: Any] = ["status": "BOOK", "credit_debit_indicator": "DBIT", "booking_date": "2026-12-20",
                               "transaction_amount": amount("1")]
    c.check("a row with only the needed fields is read", BankMapping.row(bare) == .row(BankRow(
        date: "2026-12-20", text: "Bank transaction", cents: -100, pending: false)))
    var extra = bare
    extra["new_field"] = ["nested": [1, 2]]
    extra["transaction_amount"] = ["currency": "EUR", "amount": "1", "new_field": true]
    c.check("unknown extra fields change nothing", BankMapping.row(extra) == BankMapping.row(bare))
    c.check("an unknown transaction status is skipped, not counted",
            BankMapping.row(transaction(["status": "NEWSTATUS"])) == .skipped)
    c.check("amounts 1, 1.2 and 1.20", ["1", "1.2", "1.20"].map { BankMapping.cents($0, signed: false) } == [100, 120, 120])
    c.check("a foreign balance after a row is not taken as euros",
            mapped(["balance_after_transaction": amount("5.00", "USD")]).map { $0.balanceAfterCents == nil } == true)

    func balance(_ type: String, _ currency: String) -> [String: Any] {
        ["balance_type": type, "balance_amount": amount("7.00", currency), "new_field": "x"]
    }
    c.check("a balance only in another currency is noticed",
            BankMapping.foreignBalance([balance("CLBD", "USD")])
            && BankMapping.foreignBalance([balance("CLBD", "USD"), balance("CLAV", "EUR")])
            && !BankMapping.foreignBalance([balance("CLBD", "EUR"), balance("CLAV", "USD")])
            && !BankMapping.foreignBalance([balance("CLBD", "EUR")]) && !BankMapping.foreignBalance([]))

    var record = BankRecord(appID: "app-1", key: pkcs1)
    record.sessionID = "session-1"
    record.accounts = [StoredAccount(uid: "uid-1", hash: "hash-a", name: "Conta", ibanTail: "123")]
    let bank = FakeBank()
    let foreign = transaction(["transaction_amount": amount("9.00", "USD")])
    let euro = bare
    let dollars = balance("CLBD", "USD")
    bank.handler = { request in
        if request.url!.path.hasSuffix("/balances") { return (200, ["balances": [dollars], "new_field": 1]) }
        // No continuation_key at all on the last page.
        return (200, ["transactions": [foreign, euro, foreign], "new_field": 1])
    }
    let now = Date(timeIntervalSince1970: 1_798_110_000)
    let service = BankService(old: FakeItem(nil), transport: bank, now: { now })
    let data = await service.fetch(longest: false, attempt: now, record: record).value?.accounts.first
    c.check("foreign rows and balances are left out and counted apart",
            data?.failure == nil && data?.rows.map(\.cents) == [-100] && data?.foreign == 2 && data?.skipped == 0
            && data?.bookedCents == nil && data?.availableCents == nil && data?.foreignBalance == true)

    bank.handler = { _ in (400, ["error": "SOMETHING_NEW", "message": "free text", "new_field": 1]) }
    let failed = await service.fetch(longest: false, attempt: now, record: record).value
    let failure = failed?.accounts.first?.failure
    c.check("an unknown error code is reported and nothing else changes",
            failure?.code == .badResponse && failure?.message == "Enable Banking answered with an error (HTTP 400, SOMETHING_NEW)."
            && failed?.status.connected == true && failed?.status.waitUntil == nil)
}

/// What the fake bank does next.
private final class Behaviour: @unchecked Sendable {
    var sessions = 0
    var balanceStatus = 200
    var errorName = "ASPSP_ERROR"
    var failSecondPage = false
    var failDelete = false
    var listStatus = 200
    var noAccounts = false
}

private func fakeAnswers(_ behaviour: Behaviour) -> (URLRequest) -> FakeBank.Answer {
    let pages: [String: (rows: [[String: Any]], next: String?)] = [
        "": ([transaction(["entry_reference": "\(iban)/1", "remittance_information": ["TRF \(iban)"]])], "k+1 &="),
        "k+1 &=": ([], "k2"),
        "k2": ([transaction(["status": "PDNG"]), transaction(["status": "SCHD"]), transaction(["booking_date": nil])], nil),
    ]
    return { request in
        let path = request.url!.path
        switch (request.httpMethod ?? "", path) {
        case ("GET", "/aspsps"):
            if behaviour.listStatus != 200 { return (behaviour.listStatus, [String: Any]()) }
            let montepio: [String: Any] = ["name": "Montepio Inventado", "maximum_consent_validity": 7_776_000,
                                           "psu_types": ["personal", "business"]]
            return (200, ["aspsps": [["name": "Outro Banco"], montepio]])
        case ("POST", "/auth"):
            return (200, ["url": "https://bank.example/login"])
        case ("POST", "/sessions"):
            behaviour.sessions += 1
            let account: [String: Any] = ["uid": "uid-\(behaviour.sessions)", "identification_hash": "hash-a",
                                          "name": "Conta \(iban)", "account_id": ["iban": iban]]
            return (200, ["session_id": "session-\(behaviour.sessions)", "accounts": behaviour.noAccounts ? [] : [account],
                          "access": ["valid_until": "2027-03-20T10:00:00.000000+00:00"]])
        case ("DELETE", _):
            return (behaviour.failDelete ? 500 : 200, ["message": "OK"])
        case ("GET", _) where path.hasSuffix("/balances"):
            if behaviour.balanceStatus != 200 {
                return (behaviour.balanceStatus, ["error": behaviour.errorName, "message": "x \(iban)"])
            }
            let booked: [String: Any] = ["balance_type": "CLBD", "balance_amount": ["currency": "EUR", "amount": "100.00"]]
            return (200, ["balances": [booked]])
        default:
            let next = query(request)["continuation_key"] ?? ""
            if behaviour.failSecondPage && !next.isEmpty { return (500, [String: Any]()) }
            let page = pages[next] ?? ([], nil)
            var json: [String: Any] = ["transactions": page.rows]
            if let key = page.next { json["continuation_key"] = key } else { json["continuation_key"] = NSNull() }
            return (200, json)
        }
    }
}

/// A whole connection against the fake bank: set up, approve, update, limits and disconnect.
private func checkLink(_ c: inout Checker, pem key: Data) async {
    let bank = FakeBank()
    let behaviour = Behaviour()
    bank.handler = fakeAnswers(behaviour)
    let clock = Clock()
    let service = BankService(old: FakeItem(nil), transport: bank, timeZone: TimeZone(identifier: "Europe/Lisbon")!,
                              now: { clock.date })
    var replies = Data()
    /// The record as the app keeps it between requests.
    var saved: BankRecord?

    func record() -> BankRecord? { saved }
    func pretendSession(_ id: String) { saved?.sessionID = id }
    /// Through the same JSON reply the app gets, and kept as the app keeps it.
    func keep<T: Codable>(_ reply: BankReply<T>) async -> BankReply<T> {
        let data = bankData(reply)
        replies.append(data)
        let back = (try? JSONDecoder().decode(BankReply<T>.self, from: data)) ?? BankReply()
        if let new = back.record { saved = new }
        if let old = back.retired { _ = await service.disconnect(record: old) }
        return back
    }
    func setUp(_ id: String, _ pem: Data) async -> BankReply<BankStatus> {
        await keep(await service.setUp(applicationID: id, pem: pem, record: saved))
    }
    func begin() async -> BankReply<BankAuthorization> { await keep(await service.beginAuthorization(record: saved)) }
    func finish(_ address: String) async -> BankReply<BankStatus> {
        await keep(await service.finishAuthorization(pastedAddress: address, record: saved))
    }
    func fetch(_ longest: Bool = false) async -> BankReply<BankFetch> {
        // Each update has its own time, and the app counts it before asking.
        clock.advance(seconds: 1)
        let time = clock.date
        saved?.countAttempt(time)
        return await keep(await service.fetch(longest: longest, attempt: time, record: saved))
    }
    func status() async -> BankReply<BankStatus> { await keep(await service.status(record: saved)) }
    func disconnect() async -> BankReply<BankDisconnection> {
        let reply = await keep(await service.disconnect(record: saved))
        saved = nil
        return reply
    }
    func approve(_ code: String) async -> BankReply<BankStatus> {
        _ = await begin()
        return await finish("\(BankNames.redirect)?code=\(code)&state=\(record()?.pendingState ?? "")")
    }
    func transactionQueries() -> [[String: String]] {
        bank.requests.filter { $0.url!.path.hasSuffix("/transactions") }.map(query)
    }

    let empty = await status()
    let early = await fetch()
    c.check("before set up there is no key", empty.value == BankStatus(hasKey: false, connected: false)
            && early.failure?.code == .notSetUp)

    let badID = await setUp("a b/c", key)
    let noID = await setUp("", key)
    let badKey = await setUp("app-1", Data("nonsense".utf8))
    c.check("a bad id or key is refused and nothing is kept",
            [badID, noID, badKey].allSatisfy { $0.failure?.code == .badKey && $0.record == nil } && record() == nil)
    behaviour.listStatus = 403
    let inactive = await setUp("app-1", key)
    c.check("a key Enable Banking refuses is not kept", inactive.failure?.code == .badKey && record() == nil)
    behaviour.listStatus = 200
    let ready = await setUp("app-1", key)
    c.check("set up hands back the key",
            ready.value?.hasKey == true && ready.value?.connected == false && ready.record?.appID == "app-1")

    let begun = await begin()
    let state = record()?.pendingState ?? ""
    let auth = bank.requests.last.map(body) ?? [:]
    let aspsp = auth["aspsp"] as? [String: Any]
    let access = auth["access"] as? [String: Any]
    let until = (access?["valid_until"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
    c.check("the bank's name is looked up", begun.value?.url.absoluteString == "https://bank.example/login"
            && bank.requests.first.map { query($0) == ["country": "PT"] } == true
            && aspsp?["name"] as? String == "Montepio Inventado" && aspsp?["country"] as? String == "PT")
    c.check("the approval request", auth.count == 5 && auth["state"] as? String == state
            && unbase64URL(Substring(state)).count == 32
            && auth["redirect_url"] as? String == BankNames.redirect && auth["psu_type"] as? String == "personal"
            && until == clock.date.addingTimeInterval(7_776_000 - 600))
    c.check("requests carry a signed token and no PSU headers", bank.requests.allSatisfy { request in
        let headers = request.allHTTPHeaderFields ?? [:]
        return headers["Authorization"]?.hasPrefix("Bearer ") == true
            && !headers.keys.contains { $0.lowercased().hasPrefix("psu") }
    })

    let count = bank.requests.count
    let other = await finish("https://localhost/moneytree?code=c&state=no")
    let stateless = await finish("https://localhost/moneytree?code=c")
    c.check("a wrong or missing state is refused", other.failure?.code == .wrongState
            && stateless.failure?.code == .wrongState && bank.requests.count == count)

    let approved = "https://localhost/moneytree?code=the-code&state=\(state)"
    let done = await finish(approved)
    let exchange = bank.requests.last
    c.check("the code becomes a session", exchange?.url?.path == "/sessions"
            && exchange.map(body)?["code"] as? String == "the-code"
            && done.value?.connected == true && done.value?.accounts.first?.ibanTail == "344"
            && done.value?.accounts.first?.key == "hash-a" && done.value?.validUntil != nil)
    let again = await finish(approved)
    c.check("a state works only once", again.failure?.code == .wrongState)

    _ = await begin()
    let refused = await finish("https://localhost/moneytree?error=access_denied&error_description=No+consent+for+\(iban)"
                               + "&state=\(record()?.pendingState ?? "")")
    c.check("an error address gives the bank's reason, cleaned", refused.failure?.code == .bankRefused
            && refused.failure?.message.contains("No consent for ***344") == true && record()?.sessionID == "session-1")

    bank.forget()
    let all = await fetch(true)
    let data = all.value?.accounts.first
    c.check("every page is followed, also through an empty one", transactionQueries() == [
        ["strategy": "longest"], ["strategy": "longest", "continuation_key": "k+1 &="],
        ["strategy": "longest", "continuation_key": "k2"],
    ] && data?.rows.count == 2 && data?.skipped == 1 && data?.bookedCents == 10_000 && data?.account.updatesToday == 1)

    bank.forget()
    _ = await fetch()
    let recent = transactionQueries()
    c.check("later updates ask for the last 30 days", recent.count == 3 && recent.allSatisfy {
        $0["date_from"] == "2026-11-24" && $0["strategy"] == nil
    })

    behaviour.failSecondPage = true
    let partial = await fetch()
    let broken = partial.value?.accounts.first
    c.check("a failed page gives no rows at all", broken?.rows.isEmpty == true
            && broken?.failure?.code == .badResponse && broken?.bookedCents == nil)
    behaviour.failSecondPage = false

    // Three updates are counted, so only one more may be asked.
    let fourth = await fetch()
    c.check("an attempt counted by the app is counted once", fourth.value?.accounts.first?.failure == nil
            && fourth.value?.accounts.first?.account.updatesToday == 4)
    bank.forget()
    let limited = await fetch()
    let oldest = record()?.accounts.first?.recent(clock.date).first
    c.check("over the limit nothing is asked and the end is given", bank.requests.isEmpty
            && limited.value?.accounts.first?.failure?.code == .dailyLimit
            && limited.value?.accounts.first?.failure?.until == oldest?.addingTimeInterval(86_400)
            && limited.value?.status.accounts.first?.updatesToday == 4)

    clock.advance(hours: 25)
    behaviour.balanceStatus = 400
    behaviour.errorName = "ASPSP_RATE_LIMIT_EXCEEDED"
    let rate = await fetch()
    let waitEnds = clock.date.addingTimeInterval(6 * 3600)
    bank.forget()
    let held = await fetch()
    let heldBegin = await begin()
    c.check("a rate limit means no requests for 6 hours", rate.value?.accounts.first?.failure?.code == .rateLimited
            && rate.value?.status.waitUntil == waitEnds && record()?.waitUntil == waitEnds
            && held.failure?.code == .rateLimited && heldBegin.failure?.code == .rateLimited && bank.requests.isEmpty)
    clock.advance(hours: 7)
    behaviour.balanceStatus = 429
    behaviour.errorName = ""
    let tooMany = await fetch()
    c.check("HTTP 429 counts as a rate limit", tooMany.value?.accounts.first?.failure?.code == .rateLimited)
    clock.advance(hours: 7)
    behaviour.balanceStatus = 200
    let after = await fetch()
    c.check("after the wait updates work again",
            after.value?.accounts.first != nil && after.value?.accounts.first?.failure == nil)

    clock.advance(hours: 25)
    _ = await fetch()
    bank.forget()
    let renewed = await approve("again")
    c.check("renewing keeps the account and ends the old session",
            renewed.value?.accounts.first?.key == "hash-a" && renewed.value?.accounts.first?.updatesToday == 1
            && renewed.retired?.sessionID == "session-1"
            && bank.requests.contains { $0.httpMethod == "DELETE" && $0.url!.path == "/sessions/session-1" })

    // Asked straight of the helper, so that nobody ends the replaced session.
    _ = await begin()
    bank.forget()
    let replaced = await service.finishAuthorization(
        pastedAddress: "\(BankNames.redirect)?code=c&state=\(record()?.pendingState ?? "")", record: record())
    c.check("the helper ends no session before the app has saved the new record",
            replaced.retired != nil && replaced.record != nil && !bank.requests.contains { $0.httpMethod == "DELETE" })
    if let new = replaced.record { saved = new }

    for name in ["EXPIRED_SESSION", "CLOSED_SESSION", "REVOKED_SESSION"] {
        pretendSession("session-x")
        behaviour.balanceStatus = 401
        behaviour.errorName = name
        let ended = await fetch()
        let current = await status()
        c.check("\(name) means not connected",
                ended.failure?.code == .notConnected && ended.record != nil && ended.record?.sessionID == nil
                && current.value?.connected == false)
    }
    behaviour.balanceStatus = 200

    let sameID = await setUp("app-1", key)
    let kept = record()?.accounts.count
    pretendSession("session-y")
    let before = record()
    var untouched = before != nil
    for status in [401, 403, 429, 500] {
        behaviour.listStatus = status
        for id in ["app-1", "app-2"] {
            let failed = await setUp(id, key)
            untouched = untouched && failed.failure != nil && failed.record == nil && failed.retired == nil
                && record() == before
        }
    }
    behaviour.listStatus = 200
    c.check("a set up that fails keeps the old key and session", untouched)

    func last() -> String { bank.requests.last.map { "\($0.httpMethod ?? "") \($0.url!.path)" } ?? "" }
    behaviour.noAccounts = true
    let none = await approve("none")
    c.check("an approval without accounts is ended and the old session stays", none.failure?.code == .bankRefused
            && record()?.sessionID == "session-y" && record()?.accounts.count == 1
            && last() == "DELETE /sessions/session-\(behaviour.sessions)")
    behaviour.noAccounts = false

    let newID = await setUp("app-2", key)
    c.check("the old application's consent is ended", last() == "DELETE /sessions/session-y")
    c.check("another application id drops the old session", sameID.value?.hasKey == true && kept == 1
            && newID.value?.connected == false && newID.value?.accounts.isEmpty == true && record()?.sessionID == nil)

    _ = await approve("z")
    let session = record()?.sessionID ?? ""
    behaviour.balanceStatus = 429
    _ = await fetch()
    let waits = record()?.waitUntil != nil
    behaviour.balanceStatus = 200
    bank.forget()
    let gone = await disconnect()
    c.check("disconnect ends the session, also during a wait", waits && gone.value?.endedAtBank == true && !session.isEmpty
            && bank.requests.map { "\($0.httpMethod ?? "") \($0.url!.path)" } == ["DELETE /sessions/\(session)"])

    _ = await setUp("app-1", key)
    _ = await approve("z")
    behaviour.failDelete = true
    let stuck = await disconnect()
    c.check("a bank that cannot be told is reported", stuck.value?.endedAtBank == false)

    let everything = String(decoding: replies, as: UTF8.self)
    c.check("no reply holds an IBAN or account number",
            everything.count > 1000 && !everything.contains(accountNumber) && !everything.contains(iban)
            && everything.contains("344"))
}
