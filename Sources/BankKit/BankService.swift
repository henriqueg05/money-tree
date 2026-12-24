import BankShared
import Foundation
import Security

/// Everything the helper does. One piece of work runs at a time, so updates cannot be counted twice or missed.
public actor BankService {
    private let store: BankStore
    private let transport: BankTransport
    private let now: @Sendable () -> Date
    private let timeZone: TimeZone

    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    private static let dailyUpdates = 4
    private static let maximumPages = 500

    public init() {
        self.init(store: KeychainStore(service: BankNames.service), transport: SessionTransport())
    }

    init(store: BankStore, transport: BankTransport, timeZone: TimeZone = .current,
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store; self.transport = transport; self.timeZone = timeZone; self.now = now
    }

    // An actor lets other calls in at every await, so each public method takes this turn first.
    private func take() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func give() {
        if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
    }

    // MARK: - Public work

    public func status() async throws -> BankStatus {
        await take(); defer { give() }
        return status(try load())
    }

    public func setUp(applicationID: String, pem: Data) async throws -> BankStatus {
        await take(); defer { give() }
        let id = applicationID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, id.count <= 100,
              id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
        else { throw BankFailure(code: .badKey, message: "The application id may only have letters, numbers and hyphens.") }
        let key = try BankKey.pkcs1(pem: pem)
        _ = try BankKey.sign(Data("check".utf8), key: key)
        let old = try load()
        var record = old ?? BankRecord(appID: id, key: key)
        if record.appID != id {
            record = BankRecord(appID: id, key: key)
            record.waitUntil = old?.waitUntil
        }
        record.key = key
        // Tried before it is stored: a wrong id or file must not replace a key that works,
        // and the owner is offered to delete the file right after this.
        do {
            _ = try await call("GET", "/aspsps", query: [("country", "PT")], record: &record, saves: false)
        } catch let failure as BankFailure where failure.code == .badKey {
            throw BankFailure(code: .badKey, message: "Enable Banking did not accept this id and key, so nothing was changed. Check the id, the file, and that the application is active.")
        }
        try save(record)
        // Nothing here could end the old application's consent later.
        if var old, old.appID != id, let session = old.sessionID {
            _ = try? await call("DELETE", "/sessions/" + Self.segment(session), record: &old, saves: false)
        }
        return status(record)
    }

    public func beginAuthorization() async throws -> BankAuthorization {
        await take(); defer { give() }
        var record = try required()
        let list = try await call("GET", "/aspsps", query: [("country", "PT")], record: &record)
        let bank = try Self.montepio(list["aspsps"] as? [Any] ?? [])

        // The shorter of the bank's maximum and 180 days, less 10 minutes.
        let allowed = min(bank.validity ?? 90 * 86_400, 180 * 86_400)
        let until = Date(timeIntervalSince1970: TimeInterval(Int(now().timeIntervalSince1970) + max(allowed - 600, 60)))
        let state = try Self.randomState()
        let body: [String: Any] = [
            "access": ["valid_until": ISO8601DateFormatter().string(from: until)],
            "aspsp": ["name": bank.name, "country": "PT"],
            "state": state,
            "redirect_url": BankNames.redirect,
            "psu_type": "personal",
        ]
        let answer = try await call("POST", "/auth", body: body, record: &record)
        guard let text = answer["url"] as? String, let url = URL(string: text),
              url.scheme?.lowercased() == "https", url.host?.isEmpty == false
        else { throw Self.unexpected }
        record.pendingState = state
        record.pendingValidUntil = until
        try save(record)
        return BankAuthorization(url: url)
    }

    public func finishAuthorization(pastedAddress: String) async throws -> BankStatus {
        await take(); defer { give() }
        var record = try required()
        let answer = try Self.parse(pastedAddress)
        guard let expected = record.pendingState, answer.state == expected else {
            throw BankFailure(code: .wrongState,
                              message: "This address is from another attempt. Start the connection again.")
        }
        let approved = answer.error == nil && answer.code != nil
        // During a wait the address is kept, so it can be pasted again later.
        if approved { try checkWait(record) }
        // Single use from here on.
        let requested = record.pendingValidUntil
        record.pendingState = nil
        record.pendingValidUntil = nil
        try save(record)

        guard approved, let code = answer.code else {
            let reason = BankMapping.clean(answer.description ?? answer.error ?? "", limit: 200)
            throw BankFailure(code: .bankRefused,
                              message: reason.isEmpty ? "The bank did not approve." : "The bank did not approve: \(reason)")
        }
        let session = try await call("POST", "/sessions", body: ["code": code], record: &record)
        guard let id = session["session_id"] as? String, Self.safeSegment(id),
              let list = session["accounts"] as? [Any] else { throw Self.unexpected }
        let found = list.compactMap(BankMapping.account)
        guard !found.isEmpty else {
            // Useless, so it is ended, and the session that worked until now stays.
            _ = try? await call("DELETE", "/sessions/" + Self.segment(id), record: &record, saves: false)
            throw BankFailure(code: .bankRefused, message: "The bank approved, but gave no account Money Tree can read.")
        }

        let previous = record.sessionID
        let old = record.accounts
        record.sessionID = id
        record.accounts = found.map { account in
            var account = account
            account.updates = old.first { $0.hash == account.hash }?.updates ?? []
            return account
        }
        let access = session["access"] as? [String: Any]
        record.validUntil = Self.instant(access?["valid_until"]) ?? requested
        try save(record)

        if let previous, previous != id {
            _ = try? await call("DELETE", "/sessions/" + Self.segment(previous), record: &record, saves: false)
        }
        return status(record)
    }

    public func fetch(longest: Bool) async throws -> BankFetch {
        await take(); defer { give() }
        var record = try required()
        guard connected(record) else { throw Self.notConnected }
        try checkWait(record)

        var results: [BankAccountData] = []
        for index in record.accounts.indices {
            let time = now()
            var failure: BankFailure?
            var data: BankAccountData?
            do {
                try checkWait(record)
                let recent = record.accounts[index].recent(time)
                if recent.count >= Self.dailyUpdates {
                    throw BankFailure(code: .dailyLimit, message: "This account was already updated 4 times in 24 hours.",
                                      until: recent[recent.count - Self.dailyUpdates].addingTimeInterval(86_400))
                }
                // Counted and saved before asking, so a failed or interrupted update still counts.
                record.accounts[index].updates = recent + [time]
                try save(record)
                data = try await account(index, longest: longest, record: &record)
            } catch let error as BankFailure {
                if error.code == .notConnected || error.code == .keychain { throw error }
                failure = error
            }
            let info = record.accounts[index].info(now())
            results.append(data ?? BankAccountData(account: info, failure: failure))
        }
        return BankFetch(accounts: results, status: status(record))
    }

    public func disconnect() async throws -> BankDisconnection {
        await take(); defer { give() }
        // A Keychain that cannot be read stops here. A damaged record can still be removed.
        guard let data = try store.read() else { return BankDisconnection(endedAtBank: false) }
        var ended = false
        if var record = try? JSONDecoder().decode(BankRecord.self, from: data), let id = record.sessionID {
            do {
                _ = try await call("DELETE", "/sessions/" + Self.segment(id), record: &record, saves: false)
                ended = true
            } catch {}
        }
        try store.delete()
        return BankDisconnection(endedAtBank: ended)
    }

    // MARK: - One account

    /// All of one account's rows, or an error: never part of the list.
    private func account(_ index: Int, longest: Bool, record: inout BankRecord) async throws -> BankAccountData {
        let uid = record.accounts[index].uid
        guard Self.safeSegment(uid) else { throw Self.unexpected }
        let path = "/accounts/" + Self.segment(uid)

        let answer = try await call("GET", path + "/balances", record: &record)
        guard let balances = answer["balances"] as? [Any] else { throw Self.unexpected }

        let base = longest ? [("strategy", "longest")] : [("date_from", day(daysAgo: 30))]
        var rows: [BankRow] = []
        var skipped = 0
        var seen: Set<String> = []
        var next: String?
        repeat {
            let query = base + (next.map { [("continuation_key", $0)] } ?? [])
            let page = try await call("GET", path + "/transactions", query: query, record: &record)
            guard let list = page["transactions"] as? [Any] else { throw Self.unexpected }
            for item in list {
                switch BankMapping.row(item) {
                case .row(let row): rows.append(row)
                case .skipped: skipped += 1
                case .dropped: break
                }
            }
            next = (page["continuation_key"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            if let next {
                guard seen.insert(next).inserted, seen.count < Self.maximumPages else { throw Self.unexpected }
            }
        } while next != nil

        let money = BankMapping.balances(balances)
        return BankAccountData(account: record.accounts[index].info(now()), bookedCents: money.booked,
                               availableCents: money.available, rows: rows, skipped: skipped)
    }

    private func day(daysAgo: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = calendar.date(byAdding: .day, value: -daysAgo, to: now()) ?? now()
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    // MARK: - Requests

    private static let unexpected = BankFailure(code: .badResponse, message: "Enable Banking sent an answer Money Tree does not understand.")
    private static let notConnected = BankFailure(code: .notConnected, message: "Money Tree is not connected to the bank. Connect again.")
    private static let endedSessions: Set<String> = [
        "EXPIRED_SESSION", "CLOSED_SESSION", "REVOKED_SESSION", "SESSION_DOES_NOT_EXIST",
    ]

    private static func waitFailure(_ until: Date) -> BankFailure {
        BankFailure(code: .rateLimited, message: "The bank asked Money Tree to wait before trying again.", until: until)
    }

    private func checkWait(_ record: BankRecord) throws {
        if let until = record.waitUntil, until > now() { throw Self.waitFailure(until) }
    }

    private static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func segment(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static func safeSegment(_ text: String) -> Bool { !text.isEmpty && text != "." && text != ".." }

    /// The only place a request is made. With `saves` false the record is left alone, whatever the answer.
    private func call(_ method: String, _ path: String, query: [(String, String)] = [], body: [String: Any]? = nil,
                      record: inout BankRecord, saves: Bool = true) async throws -> [String: Any] {
        // Ending a consent asks the bank for no data, so it does not wait.
        if method != "DELETE" { try checkWait(record) }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = BankGuard.host
        parts.percentEncodedPath = path
        if !query.isEmpty {
            parts.percentEncodedQuery = query.map { Self.segment($0.0) + "=" + Self.segment($0.1) }.joined(separator: "&")
        }
        guard let url = parts.url, BankGuard.allows(url) else { throw Self.unexpected }
        var request = URLRequest(url: url)
        request.httpMethod = method
        let token = try BankKey.token(applicationID: record.appID, key: record.key, now: now())
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
        }

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            throw BankFailure(code: .network, message: "Could not reach Enable Banking.")
        }
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let status = response.statusCode
        if (200..<300).contains(status) {
            if method == "DELETE" { return object ?? [:] }
            guard let object else { throw Self.unexpected }
            return object
        }

        let code = object?["error"] as? String ?? ""
        if status == 429 || code == "ASPSP_RATE_LIMIT_EXCEEDED" {
            let until = now().addingTimeInterval(6 * 3600)
            if saves {
                record.waitUntil = until
                try save(record)
            }
            throw Self.waitFailure(until)
        }
        if Self.endedSessions.contains(code) {
            if saves {
                record.sessionID = nil
                try save(record)
            }
            throw Self.notConnected
        }
        if status == 401 || status == 403 {
            throw BankFailure(code: .badKey, message: "Enable Banking did not accept the application key.")
        }
        // Only a constant like WRONG_DATE is passed on, never the bank's free text.
        let named = !code.isEmpty && code.count <= 60 && code.allSatisfy { $0 == "_" || "A"..."Z" ~= $0 }
        let detail = named ? "HTTP \(status), \(code)" : "HTTP \(status)"
        if path == "/sessions" && (400..<500).contains(status) {
            throw BankFailure(code: .bankRefused, message: "The bank did not accept this approval (\(detail)). Start again.")
        }
        throw BankFailure(code: .badResponse, message: "Enable Banking answered with an error (\(detail)).")
    }

    // MARK: - Record

    private func load() throws -> BankRecord? {
        guard let data = try store.read() else { return nil }
        guard let record = try? JSONDecoder().decode(BankRecord.self, from: data) else {
            throw BankFailure(code: .keychain, message: "What is stored for the bank link cannot be read.")
        }
        return record
    }

    private func required() throws -> BankRecord {
        guard let record = try load() else {
            throw BankFailure(code: .notSetUp, message: "The bank link is not set up yet.")
        }
        return record
    }

    private func save(_ record: BankRecord) throws { try store.write(try JSONEncoder().encode(record)) }

    private func connected(_ record: BankRecord) -> Bool {
        guard record.sessionID != nil else { return false }
        return record.validUntil.map { $0 > now() } ?? true
    }

    private func status(_ record: BankRecord?) -> BankStatus {
        guard let record else { return BankStatus(hasKey: false, connected: false) }
        let time = now()
        return BankStatus(hasKey: true, connected: connected(record), validUntil: record.validUntil,
                          accounts: record.accounts.map { $0.info(time) },
                          waitUntil: record.waitUntil.flatMap { $0 > time ? $0 : nil })
    }

    // MARK: - Reading answers

    /// Montepio's current name in the bank list, which is never written into the code.
    static func montepio(_ list: [Any]) throws -> (name: String, validity: Int?) {
        func folded(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let banks = list.compactMap { $0 as? [String: Any] }.filter {
            guard let name = $0["name"] as? String, folded(name).contains("montepio") else { return false }
            guard let types = $0["psu_types"] as? [String] else { return true }
            return types.contains("personal")
        }
        let usual = banks.first { ["montepio", "banco montepio"].contains(folded($0["name"] as? String ?? "")) }
        guard let bank = usual ?? (banks.count == 1 ? banks[0] : nil), let name = bank["name"] as? String else {
            throw BankFailure(code: .badResponse, message: banks.isEmpty
                ? "Montepio is not in Enable Banking's list of banks."
                : "Enable Banking lists more than one Montepio, so none was chosen.")
        }
        return (name, bank["maximum_consent_validity"] as? Int)
    }

    private static func randomState() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw BankFailure(code: .badKey, message: "This Mac could not make a random number.")
        }
        return BankKey.base64URL(Data(bytes))
    }

    struct Pasted {
        var code: String?
        var state: String?
        var error: String?
        var description: String?
    }

    static func parse(_ pasted: String) throws -> Pasted {
        let wrong = BankFailure(code: .noCode, message:
            "Copy the address from the address bar of the error page that starts with \(BankNames.redirect), not from the bank's login page.")
        var text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        // Browsers may leave out the scheme. The host is fixed by this prefix, so adding it is safe.
        if text.hasPrefix("localhost/moneytree?") { text = "https://" + text }
        guard let parts = URLComponents(string: text), parts.scheme?.lowercased() == "https",
              parts.host?.lowercased() == "localhost", parts.port == nil || parts.port == 443,
              parts.user == nil, parts.password == nil, parts.path == "/moneytree"
        else { throw wrong }
        let items = parts.percentEncodedQueryItems ?? []
        func value(_ name: String, plusIsSpace: Bool = false) -> String? {
            guard var raw = items.first(where: { $0.name == name })?.value else { return nil }
            if plusIsSpace { raw = raw.replacingOccurrences(of: "+", with: " ") }
            let decoded = raw.removingPercentEncoding ?? raw
            return decoded.isEmpty ? nil : decoded
        }
        let answer = Pasted(code: value("code"), state: value("state"), error: value("error", plusIsSpace: true),
                            description: value("error_description", plusIsSpace: true))
        guard answer.code != nil || answer.error != nil || answer.description != nil else { throw wrong }
        return answer
    }

    private static func instant(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let whole = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: whole)
    }
}
