import BankShared
import Foundation
import MoneyCore

// The bank link. What it knows while unlocked is kept in Store; `opened` and `forgetBank` there belong to the lock.
extension Store {
    /// The only way to the bank helper. Nil when not allowed now, or when the app was locked meanwhile.
    private func ask<T: Sendable>(_ work: @Sendable (BankLinking) async throws -> T) async -> Result<T, BankFailure>? {
        guard phase == .open, !isDemo, !bankBusy else { return nil }
        bankBusy = true
        defer { bankBusy = false }
        let started = session
        let result: Result<T, BankFailure>
        do { result = .success(try await work(bank)) }
        catch let failure as BankFailure { result = .failure(failure) }
        catch { result = .failure(BankFailure(code: .badResponse, message: error.localizedDescription)) }
        return session == started && phase == .open ? result : nil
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
        guard case .success(let status)? = await ask({ try await $0.status() }) else { return nil }
        bankStatus = status
        return status
    }

    func setUpBank(applicationID: String, pem: Data) async -> Bool {
        guard let status = value(await ask({ try await $0.setUp(applicationID: applicationID, pem: pem) })) else { return false }
        bankStatus = status
        return true
    }

    /// The page to approve at.
    func beginBankApproval() async -> URL? {
        value(await ask({ try await $0.beginAuthorization() }))?.url
    }

    func finishBankApproval(_ address: String) async -> BankStatus? {
        guard let status = value(await ask({ try await $0.finishAuthorization(pastedAddress: address) })) else { return nil }
        bankStatus = status
        bankTest = nil
        if data.bank != nil, let ends = status.validUntil { change { $0.bank?.consentEnds = ends } }
        return status
    }

    /// Fetches everything, for the owner to look at. Nothing is saved.
    func testBank() async {
        guard let fetch = value(await ask({ try await $0.fetch(longest: true) })) else { return }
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
        guard data.bank != nil, let result = await ask({ try await $0.fetch(longest: false) }) else { return }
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
        change { applied = $0.applyBank(fetch.accounts, choices: choices, consentEnds: fetch.status.validUntil) }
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
                bankNotes[key] = item.skipped == 0 ? nil
                    : "\(item.skipped) row\(item.skipped == 1 ? "" : "s") from the bank could not be read. A statement import fills them in."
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
        guard let result = await ask({ try await $0.disconnect() }) else { return }
        switch result {
        case .success(let answer):
            change { $0.disconnectBank() }
            forgetBank()
            disconnected = answer.endedAtBank
        case .failure(let f):
            bankProblem = BankFailure(code: f.code, message: "Not disconnected. \(f.message)", until: f.until)
        }
    }

    func dismissDisconnected() { disconnected = nil }

    /// For snapshots: shows bank states in the demo, without the helper.
    func previewBank(status: BankStatus? = nil, test: BankFetch? = nil, rows: [String: [BankRow]] = [:],
                     gone: [UUID] = [], disconnected: Bool? = nil) {
        guard isDemo else { return }
        bankStatus = status; bankTest = test; bankRows = rows; gonePending = gone; self.disconnected = disconnected
    }
}
