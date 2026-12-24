import MoneyCore
import SwiftUI

/// Which part of the app a feature belongs to. Not shown yet.
enum FeatureGroup { case money, plan, wealth, settings }

/// What another feature adds to the Accounts screen: buttons in its header and cards above the list.
struct AccountsAdditions {
    var actions: AnyView?
    var cards: AnyView?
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
    /// A quiet line on Overview.
    func overviewNotice(go: @escaping (String) -> Void) -> AnyView?
    /// Importing a statement.
    func importSheet() -> AnyView?
    /// Checking an account against a statement.
    func checkSheet(statement: Statement?, account: UUID?, fromBank: Bool) -> AnyView?
    /// Draws the Accounts screen with additions of its own, and holds what they open.
    func aroundAccounts(_ page: @escaping (AccountsAdditions) -> AnyView) -> AnyView?
}

extension Feature {
    var shortcut: KeyEquivalent? { nil }
    var isHidden: Bool { false }
    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(EmptyView()) }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) {}
    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {}
    func banner(shown: String, go: @escaping (String) -> Void) -> AnyView? { nil }
    func overviewNotice(go: @escaping (String) -> Void) -> AnyView? { nil }
    func importSheet() -> AnyView? { nil }
    func checkSheet(statement: Statement?, account: UUID?, fromBank: Bool) -> AnyView? { nil }
    func aroundAccounts(_ page: @escaping (AccountsAdditions) -> AnyView) -> AnyView? { nil }
}

/// The only list of features. The sidebar follows its order.
@MainActor enum Features {
    static let all: [any Feature] = [
        OverviewFeature(), TransactionsFeature(), BudgetsFeature(), SubscriptionsFeature(), GoalsFeature(),
        InvestmentsFeature(), AccountsFeature(), CategoriesFeature(), TaxFeature(), SecurityFeature(),
        ReviewFeature(), ImportFeature(), BankFeature(), SettingsFeature(), AskFeature(),
        ForecastFeature(), QuickAddFeature(), MonthFeature(),
    ]

    static var shown: [any Feature] { all.filter { !$0.isHidden } }
    static func named(_ name: String) -> (any Feature)? { all.first { $0.name == name } }

    static func importSheet() -> AnyView? { all.lazy.compactMap { $0.importSheet() }.first }

    static func checkSheet(statement: Statement? = nil, account: UUID? = nil, fromBank: Bool = false) -> AnyView? {
        all.lazy.compactMap { $0.checkSheet(statement: statement, account: account, fromBank: fromBank) }.first
    }

    static func aroundAccounts(_ page: @escaping (AccountsAdditions) -> some View) -> AnyView {
        let erased: (AccountsAdditions) -> AnyView = { AnyView(page($0)) }
        return all.lazy.compactMap { $0.aroundAccounts(erased) }.first ?? erased(AccountsAdditions())
    }
}
