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

    let bank: BankLinking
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
    /// Shown to the owner and not used for anything until he confirms it.
    private var newKey: SymmetricKey?
    /// The owner's approval from unlocking, so that the chip does not ask again. Dropped on locking.
    private var context: LAContext?
    private var idleSince: Date?

    static let bundleID = "pt.henrique.moneytree"

    /// Snapshots give a vault of their own, so that drawing never looks at the owner's files or Keychain.
    init(bank: BankLinking = BankClient(), defaults: UserDefaults = .standard, vault given: Vault? = nil) {
        self.bank = bank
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

    func change(_ edit: (inout VaultData) -> Void) {
        edit(&data)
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

    // MARK: Bank link

    func forgetBank() {
        session += 1
        bankStatus = nil; bankTest = nil; bankRows = [:]; bankNotes = [:]; bankProblem = nil
        gonePending = []; bankGap = false; disconnected = nil
    }

    /// After unlocking: reads what the helper holds, and updates when the last one is old.
    private func opened() {
        forgetBank()
        settleKey()
        guard let state = data.bank else { return }
        let started = session
        Task {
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
            if m % 3 == 0 { add(bank, m, 9, "PROPINA FACULDADE", -6_970) }
        }
        // No rule knows these, so the screens show a row waiting for a category.
        add(bank, 0, 1, "COMPRA LOJA INVENTADA", -1_275)
        add(bank, 1, 14, "COMPRA LOJA INVENTADA", -890)
        d.merge(list)
        // Appended, not merged: two rows the bank has not booked, one recent and one waiting too long.
        for (ago, text, cents) in [(2, "COMPRA CONTINENTE", -2_190), (16, "COMPRA HOTEL INVENTADO", -6_000)] {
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
        d.holdings = [Holding(name: "World index fund", quantity: 9.4, costCents: 98_000, valueCents: 112_640),
                      Holding(name: "Certificados de Aforro", quantity: 500, costCents: 50_000, valueCents: 51_180),
                      Holding(name: "PPR", quantity: 31.2, costCents: 40_000, valueCents: 39_120)]
        return d
    }
}
