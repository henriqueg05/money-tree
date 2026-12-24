import BankShared
import CryptoKit
import Foundation
import MoneyCore

/// Saving happens off the main thread: in order, and finished by the time the app is locked. Invented data only.
@MainActor func saveChecks(in dir: URL, _ check: (String, Bool) -> Void) {
    let service = TestRun.name("save"), fm = FileManager.default
    let v = Vault(url: dir.appendingPathComponent("t.vault"), service: service)
    defer { v.deleteKey(); TestRun.removeSettings("save"); try? fm.removeItem(at: dir) }
    do {
        let key = SymmetricKey(size: .bits256), words = Vault.text(for: key)
        try v.save(VaultData.starter(), key)
        let store = Store(bank: QuietBank(), defaults: UserDefaults(suiteName: service)!, vault: v)
        store.recover(words)
        let marks = (1...5).map { "SAVE \($0)" }
        for mark in marks { store.change { $0.ignoredSubscriptions.append(mark) } }
        store.lock()
        let last = try v.load(key).ignoredSubscriptions
        let before = try Vault(url: v.backupURL, service: service).load(key).ignoredSubscriptions
        check("locking waits for every change, saved in order", last == marks && before == Array(marks.dropLast()))

        store.recover(words)
        // A file where the folder should be, so that nothing can be written.
        try fm.removeItem(at: dir)
        try Data().write(to: dir)
        store.change { $0.ignoredSubscriptions.append("LOST") }
        store.flush()
        let end = Date.now.addingTimeInterval(2)
        while store.problem == nil, Date.now < end { RunLoop.main.run(until: Date.now.addingTimeInterval(0.01)) }
        check("a failed save is told to the owner", store.problem?.hasPrefix("Your last change was not saved.") == true)
    } catch { check("saving: \(error.localizedDescription)", false) }
}

/// Stands in for the helper. These checks never link a bank.
struct QuietBank: BankLinking {
    private var no: BankFailure { BankFailure(code: .notSetUp, message: "No bank in the checks.") }
    func status() async throws -> BankStatus { throw no }
    func setUp(applicationID: String, pem: Data) async throws -> BankStatus { throw no }
    func beginAuthorization() async throws -> BankAuthorization { throw no }
    func finishAuthorization(pastedAddress: String) async throws -> BankStatus { throw no }
    func fetch(longest: Bool) async throws -> BankFetch { throw no }
    func disconnect() async throws -> BankDisconnection { throw no }
}
