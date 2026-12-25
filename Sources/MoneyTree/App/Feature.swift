import MoneyCore
import SwiftUI

/// Which part of the sidebar a feature belongs to.
enum FeatureGroup: CaseIterable {
    case money, plan, wealth, settings

    /// The heading above its features. Settings stand apart, without one.
    var heading: String? {
        switch self {
        case .money: "Money"
        case .plan: "Plan"
        case .wealth: "Wealth"
        case .settings: nil
        }
    }
}

/// What another feature adds to the Accounts screen: buttons in its header and cards above the list.
struct AccountsAdditions {
    var actions: AnyView?
    var cards: AnyView?
}

/// A part of the Settings screen.
struct SettingsSection {
    let title: String
    /// With Command.
    var shortcut: KeyEquivalent? = nil
    let view: @MainActor () -> AnyView
}

/// Everything the app needs to know about one feature. Features never name each other's types:
/// where one shows a piece of another, the owner offers it through one of the slots below.
@MainActor protocol Feature {
    /// The folder's name. Other code refers to a feature by this.
    var name: String { get }
    var title: String { get }
    var icon: String { get }
    var group: FeatureGroup { get }
    /// With Command.
    var shortcut: KeyEquivalent? { get }
    /// No sidebar entry and no screen. Its slots still work.
    var isHidden: Bool { get }
    /// `go` opens the feature with that name.
    func view(go: @escaping (String) -> Void) -> AnyView

    /// Its self-tests. `dir` is a folder of this run's own, not made yet.
    func checks(in dir: URL, _ check: (String, Bool) -> Void)
    /// Its pictures beyond the screen itself. Opens whatever state it needs in `store`.
    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void)

    // MARK: Slots

    /// A slim line above every screen. `shown` is the name of the screen below it.
    func banner(shown: String, go: @escaping (String) -> Void) -> AnyView?
    /// Drawn over the whole open window, for what may open on any screen.
    func overlay(go: @escaping (String) -> Void) -> AnyView?
    /// A quiet line on Overview.
    func overviewNotice(go: @escaping (String) -> Void) -> AnyView?
    /// Whether that line asks something of the owner, so that Overview does not say nothing does.
    func hasNeeds(_ store: Store) -> Bool
    /// Its part of the Settings screen.
    var settingsSection: SettingsSection? { get }
    /// Importing a statement, of `file` when one is given.
    func importSheet(file: URL?) -> AnyView?
    /// Checking an account against a statement.
    func checkSheet(statement: Statement?, account: UUID?, fromBank: Bool) -> AnyView?
    /// Adding a transaction by hand.
    func addTransactionSheet() -> AnyView?
    /// Adding a subscription from a payment.
    func subscriptionSheet(for row: MoneyCore.Transaction) -> AnyView?
    /// Fetching from the bank, or nil while that is not possible.
    func bankUpdate(_ store: Store) -> (() -> Void)?
    /// How many things on its screen need a decision. Shown beside it in the sidebar.
    func badge(_ store: Store) -> Int
    /// Draws the Accounts screen with additions of its own, and holds what they open.
    func aroundAccounts(_ page: @escaping (AccountsAdditions) -> AnyView) -> AnyView?
    /// Its item in the menu bar, only Text or Image, and the panel it opens.
    func menuBarLabel(_ store: Store) -> AnyView?
    func menuBarContent(_ store: Store) -> AnyView?
}

extension Feature {
    var shortcut: KeyEquivalent? { nil }
    var isHidden: Bool { false }
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(EmptyView()) }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) {}
    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {}
    func banner(shown: String, go: @escaping (String) -> Void) -> AnyView? { nil }
    func overlay(go: @escaping (String) -> Void) -> AnyView? { nil }
    func overviewNotice(go: @escaping (String) -> Void) -> AnyView? { nil }
    func hasNeeds(_ store: Store) -> Bool { false }
    var settingsSection: SettingsSection? { nil }
    func importSheet(file: URL?) -> AnyView? { nil }
    func checkSheet(statement: Statement?, account: UUID?, fromBank: Bool) -> AnyView? { nil }
    func addTransactionSheet() -> AnyView? { nil }
    func subscriptionSheet(for row: MoneyCore.Transaction) -> AnyView? { nil }
    func bankUpdate(_ store: Store) -> (() -> Void)? { nil }
    func badge(_ store: Store) -> Int { 0 }
    func aroundAccounts(_ page: @escaping (AccountsAdditions) -> AnyView) -> AnyView? { nil }
    func menuBarLabel(_ store: Store) -> AnyView? { nil }
    func menuBarContent(_ store: Store) -> AnyView? { nil }
}

/// The only list of features. The sidebar follows its order, and so do the sections of Settings.
@MainActor enum Features {
    static let all: [any Feature] = [
        OverviewFeature(), TransactionsFeature(), AccountsFeature(), BudgetsFeature(), PlanFeature(), SubscriptionsFeature(),
        GoalsFeature(), InvestmentsFeature(), TaxFeature(), CategoriesFeature(), BankFeature(), SecurityFeature(),
        ReviewFeature(), ImportFeature(), SettingsFeature(), AskFeature(), ForecastFeature(), QuickAddFeature(),
        MonthFeature(),
    ]

    static var shown: [any Feature] { all.filter { !$0.isHidden } }
    static func named(_ name: String) -> (any Feature)? { all.first { $0.name == name } }

    /// The parts of the Settings screen, each under its feature's name.
    static var sections: [(name: String, section: SettingsSection)] {
        all.compactMap { f in f.settingsSection.map { (f.name, $0) } }
    }

    static func importSheet(file: URL? = nil) -> AnyView? { all.lazy.compactMap { $0.importSheet(file: file) }.first }

    static func checkSheet(statement: Statement? = nil, account: UUID? = nil, fromBank: Bool = false) -> AnyView? {
        all.lazy.compactMap { $0.checkSheet(statement: statement, account: account, fromBank: fromBank) }.first
    }

    static func addTransactionSheet() -> AnyView? { all.lazy.compactMap { $0.addTransactionSheet() }.first }

    static func subscriptionSheet(for row: MoneyCore.Transaction) -> AnyView? {
        all.lazy.compactMap { $0.subscriptionSheet(for: row) }.first
    }

    static func bankUpdate(_ store: Store) -> (() -> Void)? { all.lazy.compactMap { $0.bankUpdate(store) }.first }

    static func menuBarLabel(_ store: Store) -> AnyView? { all.lazy.compactMap { $0.menuBarLabel(store) }.first }

    static func menuBarContent(_ store: Store) -> AnyView? { all.lazy.compactMap { $0.menuBarContent(store) }.first }

    static func aroundAccounts(_ page: @escaping (AccountsAdditions) -> some View) -> AnyView {
        let erased: (AccountsAdditions) -> AnyView = { AnyView(page($0)) }
        return all.lazy.compactMap { $0.aroundAccounts(erased) }.first ?? erased(AccountsAdditions())
    }
}
