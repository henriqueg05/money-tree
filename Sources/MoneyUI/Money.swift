import SwiftUI

/// How amounts are written and whether they may be seen. The app hands this down through the
/// environment. Where nothing was handed down, `Amount` shows the hidden form, never the figure.
public struct MoneyDisplay {
    public static let hiddenText = "•••• €"
    let hidden: Bool
    let format: (Int, Bool) -> String
    public init(hidden: Bool, format: @escaping (_ cents: Int, _ sign: Bool) -> String) {
        self.hidden = hidden; self.format = format
    }
    public func text(_ cents: Int, sign: Bool = false) -> String { hidden ? Self.hiddenText : format(cents, sign) }
}

private struct MoneyDisplayKey: EnvironmentKey {
    static var defaultValue: MoneyDisplay? { nil }
}

public extension EnvironmentValues {
    var moneyDisplay: MoneyDisplay? {
        get { self[MoneyDisplayKey.self] }
        set { self[MoneyDisplayKey.self] = newValue }
    }
}

/// An amount of money on screen. Its digits roll when it changes, never while it is hidden.
public struct Amount: View {
    @Environment(\.moneyDisplay) private var display
    @MayMove private var mayMove
    let cents: Int
    let sign: Bool
    public init(_ cents: Int, sign: Bool = false) { self.cents = cents; self.sign = sign }
    public var body: some View {
        // Hiding must be immediate: a rolling change to the hidden form would still show digits.
        let rolls = mayMove && display?.hidden == false
        Text(display?.text(cents, sign: sign) ?? MoneyDisplay.hiddenText)
            .contentTransition(rolls ? .numericText(value: Double(cents)) : .identity)
            .animation(rolls ? .snappy(duration: Theme.Motion.settle) : nil, value: cents)
    }
}

/// A money field that keeps what was typed until it is a valid amount.
public struct MoneyField: View {
    let title: String
    @Binding var cents: Int?
    let covered: Bool
    let parse: (String) -> Int?
    @State private var text = ""
    public init(title: String, cents: Binding<Int?>, covered: Bool = true, parse: @escaping (String) -> Int?) {
        self.title = title; _cents = cents; self.covered = covered; self.parse = parse
    }
    public var body: some View {
        TextField(title, text: $text, prompt: Text("0,00"))
            .opacity(covered ? 0 : 1)
            .onAppear { if let c = cents { text = String(format: "%d,%02d", abs(c) / 100, abs(c) % 100) } }
            .onChange(of: text) { _, new in cents = parse(new) }
    }
}
