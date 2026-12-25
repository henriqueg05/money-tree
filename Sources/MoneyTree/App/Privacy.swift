import AppKit
import IOKit

// What keeps the figures and keys from leaking while the Mac is in use.

/// The privacy switches and the lock delay. They belong to this Mac, not to the data.
struct PrivacySettings {
    static let lockChoices = [1, 5, 15]
    let defaults: UserDefaults

    /// Minutes in the background before locking. Anything that is not a choice counts as 5.
    var lockMinutes: Int {
        get { let m = defaults.integer(forKey: "lock-minutes"); return Self.lockChoices.contains(m) ? m : 5 }
        nonmutating set { defaults.set(newValue, forKey: "lock-minutes") }
    }
    var hideFromCapture: Bool {
        get { defaults.bool(forKey: "hide-from-capture") }
        nonmutating set { defaults.set(newValue, forKey: "hide-from-capture") }
    }
    var coverInBackground: Bool {
        get { defaults.bool(forKey: "cover-in-background") }
        nonmutating set { defaults.set(newValue, forKey: "cover-in-background") }
    }

    func lockIsDue(idleSince: Date?, now: Date = .now) -> Bool {
        idleSince.map { now.timeIntervalSince($0) >= Double(lockMinutes * 60) } ?? false
    }
}

/// Whether the lid has just closed. A Mac used with its lid closed can still be unlocked.
struct LidWatch {
    private var closed: Bool
    init(closed: Bool = LidWatch.isClosed()) { self.closed = closed }

    mutating func justClosed(_ now: Bool = LidWatch.isClosed()) -> Bool {
        defer { closed = now }
        return now && !closed
    }

    static func isClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool ?? false
    }
}

@MainActor enum Windows {
    /// No window comes back after quitting, and when asked, none shows in screenshots or screen sharing.
    static func shield(_ window: NSWindow, hidden: Bool) {
        if window.isRestorable { window.isRestorable = false }
        if hidden, window.sharingType != .none { window.sharingType = .none }
    }

    static func setHidden(_ hidden: Bool) {
        for w in NSApp?.windows ?? [] { w.sharingType = hidden ? .none : .readOnly }
    }

    static var hasSheet: Bool { NSApp?.windows.contains { $0.attachedSheet != nil } ?? false }

    /// Ends every sheet and panel, the deepest first.
    static func closeSheets() {
        func close(_ window: NSWindow) {
            guard let sheet = window.attachedSheet else { return }
            close(sheet)
            window.endSheet(sheet)
        }
        for w in NSApp?.windows ?? [] { close(w) }
    }
}

/// A copied key stays on this Mac, is marked as a secret, and is cleared after a minute or on quitting.
@MainActor enum KeyClipboard {
    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private static var copied: (board: NSPasteboard, count: Int)?

    /// Only tests give another board.
    static func copy(_ key: String, to board: NSPasteboard = .general) {
        board.prepareForNewContents(with: .currentHostOnly)
        board.setString(key, forType: .string)
        board.setString("", forType: concealed)
        let mine = board.changeCount
        copied = (board, mine)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
            // A later copy of a key has its own minute.
            if copied?.count == mine { clear() }
        }
    }

    /// Empties the board only if nothing else was copied since.
    static func clear() {
        if let copied, copied.board.changeCount == copied.count { copied.board.clearContents() }
        copied = nil
    }
}
