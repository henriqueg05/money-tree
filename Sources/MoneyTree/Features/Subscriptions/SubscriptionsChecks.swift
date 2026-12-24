import MoneyCore

/// Finding regular charges in the demo's invented rows.
func subscriptionsChecks(_ check: (String, Bool) -> Void) {
    let demo = Demo.make(now: Statement.date("23-12-2026")!)
    let subs = demo.subscriptions(now: Statement.date("23-12-2026")!)
    check("finds Spotify and its price rise", subs.contains { $0.key == "SPOTIFY" && $0.priceRise })
    check("supermarkets are not subscriptions", !subs.contains { $0.key.contains("LIDL") || $0.key.contains("DOCE") || $0.key.contains("CONTINENTE") })
    check("cancelled ones disappear", demo.subscriptions(now: Statement.date("23-06-2027")!).isEmpty)
}
