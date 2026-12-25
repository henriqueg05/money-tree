import AppKit
import BankShared
import CryptoKit
@preconcurrency import LocalAuthentication
import MoneyCore
import MoneyUI
import SwiftUI

// SwiftUI has its own Transaction. In this app the word always means money.
typealias Transaction = MoneyCore.Transaction

enum KeyChangeStep: Equatable {
    /// The new recovery key is shown and waits for the owner.
    case confirm(String)
    /// Not clean: something under the old key is removed at the next unlock.
    case changed(clean: Bool)
    /// Nothing was changed, and why.
    case failed(String)
}

@MainActor
final class Store: ObservableObject {
    enum Phase: Equatable { case locked, needsRecovery, damaged, open }

    @Published private(set) var phase: Phase = .locked
    @Published private(set) var data = VaultData() { didSet { derived = Derived(data) } }
    private(set) var derived = Derived(VaultData())
    @Published var problem: String?
    @Published var hideAmounts = false
    /// In the background, when the owner chose to cover amounts then.
    @Published private(set) var covered = false
    var amountsHidden: Bool { hideAmounts || covered }
    @Published var lockMinutes = 5 { didSet { settings.lockMinutes = lockMinutes } }
    @Published var hideFromCapture = false {
        didSet { settings.hideFromCapture = hideFromCapture; Windows.setHidden(hideFromCapture) }
    }
    @Published var coverInBackground = false { didSet { settings.coverInBackground = coverInBackground } }
    /// Counts locks, so that views outside the data drop what was typed.
    @Published private(set) var lockCount = 0
    private let settings: PrivacySettings
    private var lid = LidWatch()
    @Published private(set) var isDemo = false
    /// While damaged: when the backup was saved, or nil if the backup will not open either.
    @Published private(set) var backupDate: Date?
    /// The file just opened is older than one opened here before.
    @Published var olderCopy = false
    /// The key is wrapped in the chip, and the owner is asked to confirm before the Keychain copy goes.
    @Published var askToMoveKey = false
    /// For the Security screen.
    @Published private(set) var keyInKeychain = false
    /// Where changing the key has got to, or nil when it is not being changed.
    @Published private(set) var keyChange: KeyChangeStep?
    /// Files set aside because they would not open.
    @Published private(set) var damagedCopies: [DamagedCopy] = []

    // What the bank link knows while unlocked. None of it is saved, and locking drops it.
    // Set only here and in BankModel.swift.
    /// True while the one bank operation allowed at a time is running.
    @Published var bankBusy = false
    @Published var bankStatus: BankStatus?
    /// The first fetch, held until the owner confirms where each account goes.
    @Published var bankTest: BankFetch?
    /// The rows of the last update, by bank account key, for checking a difference.
    @Published var bankRows: [String: [BankRow]] = [:]
    /// What to know about an account after the last update, by bank account key.
    @Published var bankNotes: [String: String] = [:]
    @Published var bankProblem: BankFailure?
    /// Pending rows the bank no longer lists.
    @Published var gonePending: [UUID] = []
    /// The update just made followed a long silence.
    @Published var bankGap = false
    /// Set after disconnecting: whether the consent was ended at the bank too.
    @Published var disconnected: Bool?

    // Live prices. Set only here and in InvestmentsModel.swift; locking drops it.
    /// The refresh that is running, if one is.
    @Published var priceRun: UUID?
    @Published var priceMessage: String?
    var priceCancel: (() -> Void)?
    /// Changes when a key is tried or deleted, so that an earlier try saves nothing.
    var priceKeyTry = 0
    /// When the last refresh was started.
    var lastPriceRun: Date?
    let market: PriceLinking

    let bank: BankLinking
    /// Cancels the request the bank helper is working on.
    var bankCancel: (() -> Void)?
    /// Read from the helper's old Keychain item and not yet saved in the vault.
    var bankOldRecord: BankRecord?
    /// For the checks.
    var bankHook: ((BankMoveStep) -> Void)?
    /// Changes on every lock and unlock, so that a late reply from the bank is dropped.
    private(set) var session = 0
    private var lastAutomatic: Date?

    private let disk: Vault
    /// Saves run here one at a time, in the order the changes were made.
    private let saves = DispatchQueue(label: "\(Store.bundleID).save", qos: .userInitiated)
    /// Everything but saving goes through this, so that no queued save can land after it:
    /// one under the old key, after the key was changed, would destroy the data.
    private var vault: Vault { flush(); return disk }
    private var key: SymmetricKey?
    /// The last changes, for undo. Never written to the disk.
    private var history = UndoHistory()
    /// Shown to the owner and not used for anything until he confirms it.
    private var newKey: SymmetricKey?
    /// The owner's approval from unlocking, so that the chip does not ask again. Dropped on locking.
    private var context: LAContext?
    private var idleSince: Date?

    static let bundleID = "pt.henrique.moneytree"

    /// Snapshots give a vault of their own, so that drawing never looks at the owner's files or Keychain.
    init(bank: BankLinking = BankClient(), defaults: UserDefaults = .standard, vault given: Vault? = nil,
         market: PriceLinking = PriceClient()) {
        self.bank = bank
        self.market = market
        settings = PrivacySettings(defaults: defaults)
        _lockMinutes = Published(initialValue: settings.lockMinutes)
        _hideFromCapture = Published(initialValue: settings.hideFromCapture)
        _coverInBackground = Published(initialValue: settings.coverInBackground)
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MoneyTree", isDirectory: true)
        disk = given ?? Vault(url: dir.appendingPathComponent("money.vault"), service: Self.bundleID,
                              chip: SecureEnclave.isAvailable ? .enclave(userPresence: true) : .keychain, seen: .standard)
        keyInKeychain = disk.chip == .keychain
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lock() }
            }
        }
        // Lock after the chosen time in the background.
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.idleSince = .now
                self.covered = self.coverInBackground
            }
        }
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.lockIfIdle() // a timer can be late while the app naps
                self?.idleSince = nil
                self?.covered = false
                self?.refreshPricesIfDue()
            }
        }
        center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkLid() }
        }
        for name in [NSWindow.didUpdateNotification, NSWindow.didBecomeKeyNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    if let self, let window = note.object as? NSWindow { Windows.shield(window, hidden: self.hideFromCapture) }
                }
            }
        }
        center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush(); KeyClipboard.clear() }
        }
        // Common modes, so that it also runs while a menu or panel is open.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkLid(); self?.lockIfIdle() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
    }

    private func lockIfIdle() {
        guard settings.lockIsDue(idleSince: idleSince) else { return }
        idleSince = nil
        lock()
    }

    private func checkLid() {
        if lid.justClosed() { lock() }
    }

    // MARK: Lock

    func unlock() {
        askOwner("open your money data", or: "This Mac has no password or Touch ID set, so the app stays locked.") { ctx in
            self.context = ctx
            self.openVault()
        }
    }

    /// Asks for Touch ID or the Mac password. Without a yes, or if the app locked meanwhile, nothing happens.
    private func askOwner(_ reason: String, or cannot: String, then: @escaping @MainActor (LAContext) -> Void) {
        let ctx = LAContext()
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            problem = cannot
            return
        }
        let started = session
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            Task { @MainActor in
                guard ok, self.session == started else { return }
                then(ctx)
            }
        }
    }

    /// Asks again before something that lets data or control out. The demo has nothing to guard.
    func askAgain(_ reason: String, then: @escaping @MainActor () -> Void) {
        guard phase == .open else { return }
        if isDemo { return then() }
        askOwner(reason, or: "This Mac has no password or Touch ID set, so this is not allowed.") { ctx in
            ctx.invalidate()
            if self.phase == .open { then() }
        }
    }

    private func openVault() {
        do {
            let (d, k) = try vault.open(context: context)
            data = d; key = k; isDemo = false; phase = .open
            olderCopy = vault.noteOpened(k) // before anything is saved
            settleKeyChange(k)
            let upgraded = data.upgrade()
            if upgraded || !vault.exists { save() }
            opened()
        } catch VaultError.missingKey { phase = .needsRecovery }
        catch VaultError.cannotOpen { enterDamaged() }
        catch VaultError.cancelled { context = nil } // stays locked
        catch { problem = error.localizedDescription }
    }

    func recover(_ text: String) {
        do {
            let (d, k) = try vault.recover(with: text, context: context)
            data = d; key = k; isDemo = false; phase = .open
            olderCopy = vault.noteOpened(k)
            settleKeyChange(k)
            if data.upgrade() { save() }
            opened()
        } catch VaultError.cannotOpen { enterDamaged() }
        catch { problem = error.localizedDescription }
    }

    private func enterDamaged() {
        do {
            backupDate = try vault.backupDate(context: context)
            key = nil; data = VaultData(); phase = .damaged
        } catch VaultError.cancelled { context = nil }
        catch { problem = error.localizedDescription }
    }

    /// Only ever called from the owner's button.
    func restore() {
        guard phase == .damaged else { return }
        do {
            let (d, k) = try vault.restoreBackup(context: context)
            data = d; key = k; isDemo = false; backupDate = nil; phase = .open
            olderCopy = vault.noteOpened(k)
            settleKeyChange(k)
            if data.upgrade() { save() }
            opened()
        } catch VaultError.cancelled { context = nil }
        catch {
            problem = "The backup was not restored. \(error.localizedDescription)"
            backupDate = (try? vault.backupDate(context: context)) ?? nil
        }
    }

    /// While the Keychain still holds the key: puts it in the chip too, and asks to finish the move.
    private func settleKey() {
        keyInKeychain = vault.chip == .keychain || vault.hasKeychainKey()
        guard vault.chip != .keychain, keyInKeychain, vault.exists, !vault.keyChangePending, let key else { return }
        do {
            try vault.moveKeyToChip(key, context: context)
            askToMoveKey = problem == nil // a message comes first, and this waits for the next unlock
        } catch VaultError.cancelled {}
        catch { problem = "The key was not moved to the Touch ID chip. Your data opens as before." }
    }

    /// False when the characters typed are not the end of the recovery key.
    func confirmKeyMove(_ typed: String) -> Bool {
        guard phase == .open, !isDemo, let key else { return false }
        do {
            guard try vault.retireKeychainKey(typed: typed, key: key, context: context) else { return false }
            keyInKeychain = false
        } catch { problem = "The key stays in your Keychain too. \(error.localizedDescription)" }
        askToMoveKey = false
        return true
    }

    // MARK: Change key

    /// Right after opening: finishes or undoes a change of key that was interrupted.
    private func settleKeyChange(_ key: SymmetricKey) {
        do {
            guard try vault.settleKeyChange(key, context: context) else { return }
            problem = "Changing the key was interrupted, and that is now cleared up. The recovery key that opens your data starts with \(Vault.text(for: key).prefix(8)). Keep that one."
        } catch {
            problem = "Changing the key was interrupted and could not be cleared up yet. Your data is open, and the app tries again at the next unlock. The recovery key that opens your data starts with \(Vault.text(for: key).prefix(8)). Keep both keys until then."
        }
    }

    /// Asks for the owner again, then shows him a new key. Nothing on the disk changes here.
    func beginKeyChange() {
        guard phase == .open, !isDemo, key != nil, keyChange == nil else { return }
        askOwner("change the key of your money data", or: "This Mac has no password or Touch ID set, so the key cannot be changed.") { ctx in
            guard self.phase == .open, !self.isDemo, self.key != nil, self.keyChange == nil else { return }
            self.context = ctx
            let new = SymmetricKey(size: .bits256)
            self.newKey = new
            self.keyChange = .confirm(Vault.text(for: new))
        }
    }

    /// False when the characters typed are not the end of the new key. Nothing is changed then.
    func confirmKeyChange(_ typed: String) -> Bool {
        guard phase == .open, !isDemo, let old = key, let new = newKey, Vault.isEnd(typed, of: new) else { return false }
        newKey = nil
        do {
            let clean = try vault.changeKey(from: old, to: new, context: context)
            key = new
            keyInKeychain = vault.chip == .keychain || vault.hasKeychainKey()
            findDamagedCopies()
            keyChange = .changed(clean: clean)
        } catch { keyChange = .failed(error.localizedDescription) }
        return true
    }

    func endKeyChange() { newKey = nil; keyChange = nil }

    func findDamagedCopies() {
        damagedCopies = phase == .open && !isDemo ? vault.damagedCopies() : []
    }

    /// Only ever called after the owner said yes to deleting the copies he was shown.
    func deleteDamagedCopies(_ copies: [DamagedCopy]) {
        guard phase == .open, !isDemo else { return }
        do { try vault.deleteDamagedCopies(copies) }
        catch { problem = "Not every copy was deleted. \(error.localizedDescription)" }
        findDamagedCopies()
    }

    private func forgetKeyState() {
        context?.invalidate(); context = nil
        endKeyChange(); damagedCopies = []
        askToMoveKey = false; olderCopy = false
        keyInKeychain = vault.chip == .keychain
    }

    /// For snapshots: shows the screen without reading any file or the Keychain.
    func previewDamaged(backup: Date?) {
        key = nil; data = VaultData(); isDemo = false; backupDate = backup; phase = .damaged
    }

    // MARK: Encrypted copies

    /// The bytes of a copy, dated now.
    func makeCopy() -> Data? {
        guard phase == .open, !isDemo, let key else { return nil }
        var dated = data
        dated.lastCopy = .now
        dated.sections.remove(PriceKey.section) // the price key never leaves in a copy
        do { return try vault.copyData(dated, key) }
        catch { problem = "The copy was not made. \(error.localizedDescription)"; return nil }
    }

    /// Only after the copy is on the disk.
    func copySaved() {
        guard phase == .open, !isDemo else { return }
        change { $0.lastCopy = .now }
    }

    /// Where there is no data at all, a copy can be restored from the lock screen.
    var canRestoreOnEmpty: Bool { phase == .locked && vault.isEmptyHere }
    /// Also where the data will not open, which is when a copy is needed most.
    private var isUnopened: Bool { phase == .damaged || phase == .needsRecovery }

    /// Only ever after the owner saw what is inside and said yes. `done` gets nil, or why nothing was restored.
    func restoreCopy(_ copy: VaultData, key copyKey: SymmetricKey, done: @escaping @MainActor (String?) -> Void) {
        var restored = copy
        _ = restored.upgrade()
        // The bank connection never comes out of a copy. What this vault has now stays.
        restored.sections.take(BankSecrets.section, from: data.sections)
        restored.sections.take(PriceKey.section, from: data.sections)
        restored.keepPriceCalls(from: data)
        if phase == .open, !isDemo, let key {
            do {
                try vault.replace(with: restored, key, context: context)
                forgetBank()
                data = restored
                findDamagedCopies()
                done(nil)
            } catch { done("Nothing was restored. \(error.localizedDescription)") }
        } else if canRestoreOnEmpty || isUnopened {
            let unopened = isUnopened
            askOwner("restore your money data", or: "This Mac has no password or Touch ID set, so the app stays locked.") { ctx in
                guard self.canRestoreOnEmpty || self.isUnopened else { return }
                do {
                    let key = unopened ? try self.vault.restoreOverUnopened(restored, copyKey: copyKey, context: ctx)
                        : try self.vault.restoreOnEmpty(restored, copyKey: copyKey, context: ctx)
                    self.context = ctx
                    self.data = restored; self.key = key; self.isDemo = false; self.backupDate = nil; self.phase = .open
                    self.settleKeyChange(key)
                    done(nil)
                    self.opened()
                } catch { done("Nothing was restored. \(error.localizedDescription)") }
            }
        } else {
            done("Nothing was restored. \(VaultError.notEmpty.localizedDescription)")
        }
    }

    func lock() {
        flush()
        session += 1 // an answer still on its way is for before the lock
        lockCount += 1
        problem = nil // can name the start of a key
        Windows.closeSheets()
        forgetKeyState()
        guard phase != .locked else { return }
        key = nil; data = VaultData(); isDemo = false; backupDate = nil; phase = .locked
        forgetBank()
    }

    /// Invented data, held in memory only. Nothing is written and the real file is not opened.
    func openDemo() {
        forgetKeyState()
        forgetBank()
        key = nil; data = Demo.make(); isDemo = true; phase = .open
    }

    var recoveryKey: String? { key.map(Vault.text(for:)) }

    // MARK: Changes

    func change(by kind: ChangeKind = .owner, _ edit: (inout VaultData) -> Void) {
        // Before the change, so that a label it adds is known to be newer than "Not regular".
        var noted = data
        if noted.noteUnlabelledIgnores() { data = noted }
        let before = data
        edit(&data)
        history.record(before: before, after: data, by: kind)
        save()
    }

    /// Takes back the last change to transactions or labels.
    func undo() {
        guard phase == .open, !history.isEmpty, history.undo(&data) else { return }
        save()
    }

    private func save() {
        guard !isDemo, let key else { return }
        // Copies of values that nothing changes afterwards, so the queue can have them.
        nonisolated(unsafe) let vault = disk, contents = data
        saves.async { [weak self] in
            do { try vault.save(contents, key) }
            catch {
                let message = "Your last change was not saved. \(error.localizedDescription)"
                // Never sync: the main thread may be waiting in flush().
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.problem = message } }
            }
        }
    }

    /// Returns once every change made so far has been written, or has failed.
    func flush() { saves.sync {} }

    // MARK: Prices

    /// A change for live prices: written to the disk before it counts, and never a step for undo.
    /// False, with nothing changed, when `edit` refuses or the file could not be written.
    func keepPrices(_ edit: (inout VaultData) throws -> Bool) -> Bool {
        guard phase == .open, !isDemo, let key else { return false }
        var next = data
        do {
            guard try edit(&next) else { return false }
            try vault.save(next, key)
        } catch {
            problem = "Your last change was not saved. \(error.localizedDescription)"
            return false
        }
        data = next
        return true
    }

    func forgetPrices() {
        priceCancel?(); priceCancel = nil
        priceRun = nil; priceMessage = nil
    }

    // MARK: Bank link

    /// Called wherever the data is replaced or dropped, so the undo history goes here too.
    func forgetBank() {
        history = UndoHistory()
        session += 1
        forgetPrices()
        bankCancel?(); bankCancel = nil
        bankOldRecord = nil
        bankStatus = nil; bankTest = nil; bankRows = [:]; bankNotes = [:]; bankProblem = nil
        gonePending = []; bankGap = false; disconnected = nil
    }

    /// The bank link's secrets as the vault holds them. Nil when there is no such section.
    func bankSecrets() throws -> BankSecrets? {
        try data.sections.value(BankSecrets.self, for: BankSecrets.section)
    }

    /// Returns true only once the secrets are on the disk. When they are not, nothing is changed.
    /// A stored section that cannot be read is left alone unless `replacing`.
    func keepBankSecrets(_ secrets: BankSecrets, replacing: Bool = false) -> Bool {
        guard phase == .open, !isDemo, let key else { return false }
        var next = data
        if replacing, (try? bankSecrets()) == nil { next.sections.remove(BankSecrets.section) }
        do {
            try next.sections.set(secrets, for: BankSecrets.section)
            bankHook?(.saving)
            try vault.save(next, key)
        } catch {
            problem = "The bank link was not saved. \(error.localizedDescription)"
            return false
        }
        data = next
        bankOldRecord = nil
        return true
    }

    /// Read back from the file, or from its backup.
    func bankSecretsOnDisk(backup: Bool) -> BankSecrets? {
        guard let key else { return nil }
        let file = backup ? Vault(url: vault.backupURL, service: disk.service) : vault
        guard let saved = try? file.load(key) else { return nil }
        return (try? saved.sections.value(BankSecrets.self, for: BankSecrets.section)) ?? nil
    }

    /// After unlocking: settles the bank secrets, reads the state, and updates when the last one is old.
    private func opened() {
        forgetBank()
        settleKey()
        refreshPricesIfDue()
        let started = session
        Task {
            guard session == started else { return }
            await settleBankSecrets()
            guard session == started, let state = data.bank else { return }
            await refreshBankStatus()
            guard session == started, BankRules.updateIsDue(last: state.lastUpdate),
                  BankRules.consent(ends: state.consentEnds) != .ended,
                  state.links.contains(where: { data.bankTarget($0) != nil }),
                  // A failed one is not tried again at every unlock, which would use up the day's four.
                  lastAutomatic.map({ Date.now.timeIntervalSince($0) > 3600 }) ?? true else { return }
            lastAutomatic = .now
            await updateBank()
        }
    }

    func category(_ id: UUID?) -> MoneyCore.Category? { id.flatMap { derived.categories[$0] } }
    func account(_ id: UUID) -> Account? { derived.accounts[id] }
    func transaction(_ id: UUID) -> Transaction? { derived.transactions[id] }

    func money(_ cents: Int, sign: Bool = false) -> String {
        amountsHidden ? MoneyDisplay.hiddenText : Money.format(cents, sign: sign)
    }
}

enum Demo {
    static func make(now: Date = .now) -> VaultData {
        var d = VaultData.starter()
        let cal = Calendar.current
        let bank = Account(name: "Montepio", kind: .current, openingCents: 84_210)
        let save = Account(name: "Emergency fund", kind: .savings, openingCents: 120_000)
        let cash = Account(name: "Wallet", kind: .cash, openingCents: 4_500)
        d.accounts = [bank, save, cash]
        var list: [Transaction] = []
        let start = cal.dateInterval(of: .month, for: now)!.start
        func add(_ a: Account, _ back: Int, _ day: Int, _ text: String, _ cents: Int) {
            let m = cal.date(byAdding: .month, value: -back, to: start)!
            let date = cal.date(byAdding: DateComponents(day: day - 1, hour: 12), to: m)!
            if date <= now { list.append(Transaction(accountID: a.id, date: date, text: text, cents: cents)) }
        }
        for m in 0..<8 {
            let w = (m * 37) % 11
            add(bank, m, 1, "ORDENADO PART-TIME", 78_000)
            add(bank, m, 2, "RENDA QUARTO", -32_000)
            add(bank, m, 3, "TRF POUPANCA", -10_000); add(save, m, 3, "TRF POUPANCA", 10_000)
            add(bank, m, 4, "SPOTIFY", m == 0 ? -849 : -749)
            add(bank, m, 6, "COMPRA PINGO DOCE PORTO", -2_345 - w * 110)
            add(bank, m, 7, "NETFLIX.COM", -899)
            add(bank, m, 8, "ANDANTE METRO DO PORTO", -4_000)
            add(bank, m, 10, "COMPRA CONTINENTE", -3_160 - w * 90)
            add(bank, m, 11, "UBER EATS", -1_490 - w * 45)
            add(bank, m, 12, "VODAFONE", -1_500)
            add(cash, m, 13, "CAFE DA FACULDADE", -360 - w * 25)
            add(bank, m, 15, "FARMACIA SA DA BANDEIRA", -640 - w * 60)
            add(bank, m, 17, "RESTAURANTE A GRADE", -1_850 - w * 120)
            add(bank, m, 18, "COMPRA LIDL", -2_780 - w * 75)
            add(bank, m, 20, "FNAC NORTESHOPPING", -1_299 - w * 210)
            add(bank, m, 21, "CINEMA NOS ALAMEDA", -760 - w * 40)
            if m % 3 == 1 { add(bank, m, 9, "PROPINA FACULDADE", -6_970) }
        }
        // No rule knows these, so the screens show a row waiting for a category.
        add(bank, 0, 1, "COMPRA LOJA INVENTADA", -1_275)
        add(bank, 1, 14, "COMPRA LOJA INVENTADA", -890)
        d.merge(list)
        // Appended, not merged: two rows the bank has not booked, one recent and one waiting too long.
        for (ago, text, cents) in [(2, "COMPRA CONTINENTE", -990), (16, "COMPRA HOTEL INVENTADO", -6_000)] {
            d.transactions.append(Transaction(accountID: bank.id, date: cal.date(byAdding: .day, value: -ago, to: now)!,
                                              text: text, cents: cents, categoryID: d.category(for: text), pending: true))
        }
        let budgets = ["Groceries": 12_000, "Eating out": 4_000, "Transport": 4_500, "Shopping": 3_500, "Leisure": 2_500, "Health": 2_000]
        for i in d.categories.indices { d.categories[i].budgetCents = budgets[d.categories[i].name] }
        func ahead(_ m: Int) -> Date { cal.date(byAdding: .month, value: m, to: now)! }
        d.goals = [Goal(name: "Interrail", targetCents: 90_000, savedCents: 52_000, due: ahead(7)),
                   Goal(name: "New laptop", targetCents: 140_000, savedCents: 38_500, due: ahead(14)),
                   Goal(name: "Emergency fund", targetCents: 200_000, savedCents: 200_000, due: ahead(1)),
                   Goal(name: "Driving licence", targetCents: 80_000, savedCents: 12_000, due: ahead(11))]
        addInvestments(&d, now: now)
        d.savePlanIncome(PlanIncome(name: "Allowance", kind: .allowance, cents: 120_000, day: 1))
        return d
    }

    /// A year of invented prices and purchases: a fund, a crypto, a PPR with typed prices, and a fund to compare with.
    private static func addInvestments(_ d: inout VaultData, now: Date) {
        let today = CalendarDay(now)
        /// A smooth invented path from about `start`, `days` before today.
        func price(_ days: Int, start: Double, growth: Double, swing: Double) -> Decimal {
            let t = Double(400 - days)
            let value = start * (1 + growth * t / 365 + swing * sin(t / 19) + swing / 2 * sin(t / 5))
            return Decimal(Int((value * 100).rounded())) / 100
        }
        func closes(start: Double, growth: Double, swing: Double) -> PriceReply {
            .closes((0...400).reversed().map { DayClose(day: today.adding(-$0), close: price($0, start: start, growth: growth, swing: swing)) })
        }
        guard let fund = d.addHolding(name: "World index fund", symbol: "WRLD.XETRA", exchange: "XETRA", currency: "EUR", now: now),
              let coin = d.addHolding(name: "Bitcoin", symbol: "BTC-EUR.CC", exchange: "CC", currency: "EUR", now: now),
              let ppr = d.addHolding(name: "PPR", now: now) else { return }
        d.applyPrices(closes(start: 100, growth: 0.11, swing: 0.025), for: "WRLD.XETRA", now: now)
        d.applyPrices(closes(start: 62_000, growth: 0.05, swing: 0.09), for: "BTC-EUR.CC", now: now)
        d.applyPrices(closes(start: 48, growth: 0.04, swing: 0.02), for: "INDX.XETRA", now: now)
        for month in (1...11).reversed() {
            d.addPurchase(fund, day: today.monthsBefore(month), euroCents: 10_000, now: now)
        }
        for month in [9, 4] { d.addPurchase(coin, day: today.monthsBefore(month), euroCents: 7_500, now: now) }
        for month in (0...11).reversed() {
            let day = today.monthsBefore(month)
            d.typePrice(Decimal(1_250 - month * 6) / 100, of: ppr, day: day, now: now)
            if month == 11 || month == 5 {
                d.addPurchase(ppr, day: day, euroCents: 20_000, units: month == 11 ? Decimal(string: "16.9") : Decimal(string: "16.4"), now: now)
            }
        }
        d.addDividend(fund, day: today.monthsBefore(2), euroCents: 640, now: now)
        d.setCompareFund("INDX.XETRA", currency: "EUR")
    }
}
