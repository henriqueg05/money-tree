import Foundation

/// What Transactions is asked to show.
struct TransactionsRequest: Equatable {
    /// Any moment of the month, or nil for all time.
    let month: Date?
    let category: Derived.CategoryPick
    let onlyPending: Bool
}

/// What the window shows, apart from the data: the screen, the sheet on it and what was asked of a screen.
@MainActor final class Shell: ObservableObject {
    enum Sheet: Identifiable, Equatable {
        case addTransaction, importStatement(URL?), checkStatement
        var id: String {
            switch self {
            case .addTransaction: "add"
            case .importStatement(let file): "import " + (file?.path ?? "")
            case .checkStatement: "check"
            }
        }
    }

    static let settings = "Settings"

    /// The name of the feature on screen.
    @Published private(set) var screen = "Overview"
    /// The name of the feature whose section Settings shows.
    @Published var section = Features.sections.first?.name ?? ""
    @Published var sheet: Sheet?
    @Published var sidebarHidden = false
    /// The search field is asked to take the keyboard.
    @Published private(set) var findRequested = false
    @Published private(set) var transactionsRequest: TransactionsRequest?

    /// Review is asked to open its list of every merchant without a label.
    @Published private(set) var labelAllRequested = false

    init(screen: String = "Overview") { go(screen) }

    func showLabelSuggestions() {
        labelAllRequested = true
        go("Review")
    }

    /// True once for each request.
    func takeLabelAll() -> Bool {
        guard labelAllRequested else { return false }
        labelAllRequested = false
        return true
    }

    /// Opens the feature with that name. One that is a section of Settings opens Settings there.
    func go(_ name: String) {
        if Features.named(name)?.settingsSection != nil {
            section = name
            screen = Self.settings
        } else {
            screen = name
        }
    }

    func find() {
        go("Transactions")
        findRequested = true
    }

    /// True once for each request.
    func takeFind() -> Bool {
        guard findRequested else { return false }
        findRequested = false
        return true
    }

    func showTransactions(month: Date?, category: Derived.CategoryPick, onlyPending: Bool) {
        transactionsRequest = TransactionsRequest(month: month, category: category, onlyPending: onlyPending)
        go("Transactions")
    }

    /// Each request is given out once.
    func takeTransactionsRequest() -> TransactionsRequest? {
        guard let request = transactionsRequest else { return nil }
        transactionsRequest = nil
        return request
    }

    /// Whether a sheet about the accounts may open now.
    func canPresent(_ store: Store) -> Bool { store.phase == .open && !store.data.accounts.isEmpty }

    /// Nothing happens while locked, without accounts, or while any sheet is open.
    func present(_ new: Sheet, _ store: Store) {
        guard canPresent(store), sheet == nil, !store.askToMoveKey, !Windows.hasSheet else { return }
        sheet = new
    }

    /// On locking: nothing asked for before comes back afterwards.
    func forgetRequests() {
        sheet = nil
        findRequested = false
        transactionsRequest = nil
        labelAllRequested = false
    }
}
