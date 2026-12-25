import BankShared
import Foundation
import MoneyCore

extension BankAccountData {
    /// What the owner is told was left out of a fetch, or nil when nothing was.
    var leftOutNote: String? {
        var parts: [String] = []
        if skipped > 0 {
            parts.append("\(skipped) row\(skipped == 1 ? "" : "s") from the bank could not be read. A statement import fills them in.")
        }
        if let foreign, foreign > 0 {
            parts.append("\(foreign) row\(foreign == 1 ? " is" : "s are") in another currency and \(foreign == 1 ? "was" : "were") left out. Money Tree counts only euros.")
        }
        if foreignBalance == true {
            parts.append("The bank gives this balance only in another currency, so it was left out. Money Tree counts only euros.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// A point in moving the old Keychain item into the vault, where the checks can interfere.
enum BankMoveStep { case saving, checking }

// The bank link. What it knows while unlocked is kept in Store; `opened` and `forgetBank` there belong to the lock.
// The secrets are a section of the vault, and go to the helper with each request.
extension Store {
    private static let unreadable = BankFailure(
        code: .badResponse, message: "What is stored for the bank link cannot be read by this version of Money Tree.")
    private static let notSaved = BankFailure(
        code: .badResponse, message: "The bank link could not be saved, so nothing was changed.")

    /// Sends one request. Nil when the app was locked meanwhile: the reply is then dropped.
    private func send<T: Codable & Sendable>(_ request: BankRequest, record: BankRecord?) async -> Result<BankReply<T>, BankFailure>? {
        let started = session, bank = bank
        let task = Task { () async throws -> BankReply<T> in try await bank.send(request, record: record) }
        bankCancel = { task.cancel() }
        defer { bankCancel = nil }
        let result: Result<BankReply<T>, BankFailure>
        do { result = .success(try await task.value) }
        catch let failure as BankFailure { result = .failure(failure) }
        catch { result = .failure(BankFailure(code: .badResponse, message: "The bank helper did not answer.")) }
        return session == started && phase == .open ? result : nil
    }

    /// Nothing in the vault yet, and nothing read from the old item.
    private var bankNeedsMove: Bool { !data.sections.contains(BankSecrets.section) && bankOldRecord == nil }

    /// Moves what the helper used to keep into the vault. Returns why the old item could not be read.
    private func moveOldItem() async -> BankFailure? {
        let answer: Result<BankReply<Bool>, BankFailure>? = await send(.oldItem, record: nil)
        switch answer {
        case nil: return nil
        case .failure(let failure): return failure
        case .success(let reply):
            if let failure = reply.failure {
                guard failure.code == .keychain else { return failure }
                return BankFailure(code: .keychain, message: "macOS did not give back the stored bank key, so Montepio has to be connected again. \(failure.message)")
            }
            guard let found = reply.value else { return Self.unreadable }
            // Remembered, so that it is not looked for again.
            guard found else { _ = keepBankSecrets(BankSecrets(record: nil, oldGone: true)); return nil }
            guard let record = reply.record else { return Self.unreadable }
            bankOldRecord = record
            await retireOldItem(BankSecrets(record: record, oldGone: false))
            return nil
        }
    }

    /// Saves, reads the file back, saves again so that the backup holds it too, and only then
    /// deletes the old item. Stopping anywhere leaves the item, and this is tried again.
    private func retireOldItem(_ secrets: BankSecrets) async {
        guard keepBankSecrets(secrets) else { return }
        bankHook?(.checking)
        guard bankSecretsOnDisk(backup: false) == secrets, keepBankSecrets(secrets),
              bankSecretsOnDisk(backup: true) == secrets else { return }
        let answer: Result<BankReply<Bool>, BankFailure>? = await send(.removeOldItem, record: nil)
        guard case .success(let reply)? = answer, reply.value == true else { return }
        _ = keepBankSecrets(BankSecrets(record: secrets.record, oldGone: true))
    }

    /// After every unlock: moves the old item into the vault, or tries again to delete it.
    func settleBankSecrets() async {
        guard phase == .open, !isDemo, !bankBusy else { return }
        bankBusy = true
        defer { bankBusy = false }
        if bankNeedsMove {
            if let failure = await moveOldItem(), failure.code == .keychain { bankProblem = failure }
        } else if let secrets = (try? bankSecrets()) ?? nil, !secrets.oldGone {
            await retireOldItem(secrets)
        }
    }

    /// The only way to the bank helper for all but disconnecting. Nil when not allowed now, or when
    /// the app was locked meanwhile. What the reply changed is saved before anything else happens.
    private func ask<T: Codable & Sendable>(_ request: BankRequest) async -> Result<T, BankFailure>? {
        guard phase == .open, !isDemo, !bankBusy else { return nil }
        bankBusy = true
        defer { bankBusy = false }
        let started = session
        if bankNeedsMove {
            let failure = await moveOldItem()
            guard session == started, phase == .open else { return nil }
            if let failure {
                // Connecting again is the way out when macOS refuses the item, and only then.
                var connectsAgain = false
                if case .setUp = request { connectsAgain = failure.code == .keychain }
                if !connectsAgain { return .failure(failure) }
            }
        }

        let secrets: BankSecrets?
        do { secrets = try bankSecrets() } catch { return .failure(Self.unreadable) }
        var record = secrets == nil ? bankOldRecord : secrets?.record
        // Counted and saved before asking, so that an update counts even when no reply comes back.
        if case .fetch(_, let attempt) = request, var counted = record {
            counted.countAttempt(attempt)
            if counted != record {
                guard keepBankRecord(counted) else { return .failure(Self.notSaved) }
                record = counted
            }
        }

        let answer: Result<BankReply<T>, BankFailure>? = await send(request, record: record)
        switch answer {
        case nil: return nil
        case .failure(let failure): return .failure(failure)
        case .success(let reply):
            if let new = reply.record, new != record {
                guard keepBankRecord(new) else { return .failure(Self.notSaved) }
                // Only now that its replacement is saved may the old session end.
                if let old = reply.retired {
                    let _: Result<BankReply<BankDisconnection>, BankFailure>? = await send(.disconnect, record: old)
                    guard session == started, phase == .open else { return nil }
                }
            }
            if let failure = reply.failure { return .failure(failure) }
            guard let value = reply.value else { return .failure(Self.unreadable) }
            return .success(value)
        }
    }

    private func keepBankRecord(_ record: BankRecord) -> Bool {
        let oldGone = ((try? bankSecrets()) ?? nil)?.oldGone ?? false
        return keepBankSecrets(BankSecrets(record: record, oldGone: oldGone))
    }

    /// The value, or nil with `bankProblem` set.
    private func value<T>(_ result: Result<T, BankFailure>?) -> T? {
        switch result {
        case .success(let v): bankProblem = nil; return v
        case .failure(let f): bankProblem = f; return nil
        case nil: return nil
        }
    }

    func clearBankProblem() { bankProblem = nil }

    @discardableResult
    func refreshBankStatus() async -> BankStatus? {
        let result: Result<BankStatus, BankFailure>? = await ask(.status)
        guard case .success(let status)? = result else { return nil }
        bankStatus = status
        return status
    }

    func setUpBank(applicationID: String, pem: Data) async -> Bool {
        let result: Result<BankStatus, BankFailure>? = await ask(.setUp(applicationID: applicationID, pem: pem))
        guard let status = value(result) else { return false }
        bankStatus = status
        return true
    }

    /// The page to approve at.
    func beginBankApproval() async -> URL? {
        let result: Result<BankAuthorization, BankFailure>? = await ask(.beginAuthorization)
        return value(result)?.url
    }

    func finishBankApproval(_ address: String) async -> BankStatus? {
        let result: Result<BankStatus, BankFailure>? = await ask(.finishAuthorization(pastedAddress: address))
        guard let status = value(result) else { return nil }
        bankStatus = status
        bankTest = nil
        if data.bank != nil, let ends = status.validUntil { change { $0.bank?.consentEnds = ends } }
        return status
    }

    /// Fetches everything, for the owner to look at. Nothing is saved.
    func testBank() async {
        let result: Result<BankFetch, BankFailure>? = await ask(.fetch(longest: true, attempt: .now))
        guard let fetch = value(result) else { return }
        bankTest = fetch
        bankStatus = fetch.status
    }

    func confirmBank(_ choices: [String: BankChoice]) {
        guard phase == .open, let fetch = bankTest, !data.bankChoicesClash(choices) else { return }
        take(fetch, choices: choices)
        bankTest = nil
        disconnected = nil
    }

    func updateBank() async {
        guard data.bank != nil else { return }
        let answer: Result<BankFetch, BankFailure>? = await ask(.fetch(longest: false, attempt: .now))
        guard let result = answer else { return }
        if let fetch = value(result) {
            bankStatus = fetch.status
            take(fetch, choices: [:])
        } else {
            let problem = bankProblem
            await refreshBankStatus()
            bankProblem = problem
        }
    }

    private func take(_ fetch: BankFetch, choices: [String: BankChoice]) {
        let gap = BankRules.mayHaveGap(last: data.bank?.lastUpdate)
        var applied = BankApplied()
        change(by: .bank) { applied = $0.applyBank(fetch.accounts, choices: choices, consentEnds: fetch.status.validUntil) }
        bankGap = gap
        gonePending = gonePending.filter { id in
            data.transactions.contains { $0.id == id && $0.isPending && !applied.merged.contains($0.accountID) }
        } + applied.gone
        for item in fetch.accounts {
            let key = item.account.key
            if let failure = item.failure {
                bankNotes[key] = failure.message
            } else {
                bankRows[key] = item.rows
                bankNotes[key] = item.leftOutNote
            }
        }
    }

    func removeGone(_ id: UUID) {
        change { $0.removeGonePending(id) }
        gonePending.removeAll { $0 == id }
    }

    func keepGone(_ id: UUID) {
        change { $0.keepGonePending(id) }
        gonePending.removeAll { $0 == id }
    }

    func disconnectBank() async {
        guard phase == .open, !isDemo, !bankBusy else { return }
        bankBusy = true
        defer { bankBusy = false }
        let started = session
        if bankNeedsMove {
            _ = await moveOldItem()
            guard session == started, phase == .open else { return }
        }
        let secrets = (try? bankSecrets()) ?? nil
        let record = secrets == nil ? bankOldRecord : secrets?.record
        // The record goes first, so that the old item is never imported again, whatever happens next.
        // Saved twice, so that the backup does not hold it either.
        let cleared = BankSecrets(record: nil, oldGone: secrets?.oldGone ?? false)
        guard keepBankSecrets(cleared, replacing: true), keepBankSecrets(cleared) else {
            bankProblem = BankFailure(code: .badResponse, message: "Not disconnected. \(Self.notSaved.message)")
            return
        }
        var ended = false
        if let record {
            let answer: Result<BankReply<BankDisconnection>, BankFailure>? = await send(.disconnect, record: record)
            guard let answer else { return }
            if case .success(let reply) = answer { ended = reply.value?.endedAtBank ?? false }
        }
        if !cleared.oldGone {
            let answer: Result<BankReply<Bool>, BankFailure>? = await send(.removeOldItem, record: nil)
            guard let answer else { return }
            if case .success(let reply) = answer, reply.value == true {
                _ = keepBankSecrets(BankSecrets(record: nil, oldGone: true))
            }
        }
        change { $0.disconnectBank() }
        forgetBank()
        disconnected = ended
    }

    func dismissDisconnected() { disconnected = nil }

    /// For snapshots: shows bank states in the demo, without the helper.
    func previewBank(status: BankStatus? = nil, test: BankFetch? = nil, rows: [String: [BankRow]] = [:],
                     gone: [UUID] = [], disconnected: Bool? = nil) {
        guard isDemo else { return }
        bankStatus = status; bankTest = test; bankRows = rows; gonePending = gone; self.disconnected = disconnected
    }
}
