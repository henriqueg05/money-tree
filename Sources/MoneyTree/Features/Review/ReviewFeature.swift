import AppKit
import MoneyCore
import SwiftUI

struct ReviewFeature: Feature {
    let name = "Review", title = "Review", icon = "checklist"
    let group = FeatureGroup.money
    /// No sidebar entry: it is reached from what needs the owner on Overview.
    let isHidden = true

    func view(go: @escaping (String) -> Void) -> AnyView { AnyView(ReviewScreen(go: go)) }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) { reviewChecks(in: dir, check) }

    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
        let size = NSSize(width: 1180, height: 780)
        func page() -> AnyView { AnyView(RootView(screen: name).environmentObject(store)) }
        // The whole window can only be drawn with the real model, so it is switched off for these.
        store.change { $0.modelIsOff = true }
        defer { store.change { $0.modelIsOff = false } }
        shot(page(), "Review", size, false)
        shot(page(), "Review dark", size, true)
        let any = store.data.categories[0].id
        store.change { d in
            for i in d.transactions.indices where d.transactions[i].categoryID == nil { d.transactions[i].categoryID = any }
        }
        shot(page(), "Review empty", size, false)
        shot(page(), "Review empty dark", size, true)
        store.undo()
        store.change { $0.modelIsOff = false }
        let suggested = onPaper(ReviewScreen(model: PictureModel()), store)
        shot(suggested, "Review suggested", size, false)
        shot(suggested, "Review suggested dark", size, true)
        labelAllSnapshots(store, shot)
    }

    /// The list of every merchant and what follows Apply, over invented rows. The data is put back.
    private func labelAllSnapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
        let size = NSSize(width: 1180, height: 780)
        let before = store.data
        defer { store.change { $0 = before } }
        store.change { d in
            let account = d.accounts[0].id
            let rows: [(String, Int, Int)] = [
                ("COMPRA MAKRO", -4_310, 5), ("STARBUCKS PORTO", -520, 4), ("PAPELARIA CENTRAL", -275, 3),
                ("XPTO ATELIER", -3_900, 3), ("REEMBOLSO XPTO", 2_500, 1), ("MISTERIO INVENTADO", -1_830, 2),
                ("QUIMERA INVENTADA", -990, 1), ("ZETA INVENTADA", -400, 1), ("OMEGA INVENTADA", -350, 1),
                ("SIGMA INVENTADA", -310, 1), ("DELTA INVENTADA", -290, 1),
            ]
            for (text, cents, count) in rows {
                for _ in 0..<count { d.transactions.append(Transaction(accountID: account, date: .now, text: text, cents: cents)) }
            }
        }
        let filled = store.data
        func prepared() -> LabelAllRun {
            var list = filled.labelPlan(asking: false).list
            let shopping = filled.categories.first { $0.name == "Shopping" }?.id
            list.answer(shopping, for: "XPTO ATELIER".merchantKey)
            list.moveEmptyToEnd()
            let run = LabelAllRun()
            run.show(list, store)
            return run
        }
        for dark in [false, true] {
            let suffix = dark ? " dark" : ""
            shot(onPaper(ReviewScreen(run: prepared(), showsAll: true), store), "Review all" + suffix, size, dark)
            shot(AnyView(RootView(screen: "Overview").environmentObject(store)), "Review needs you" + suffix, size, dark)
            let run = prepared()
            run.apply(store)
            shot(onPaper(ReviewScreen(run: run, showsAll: true), store), "Review all applied" + suffix, size, dark)
            store.change { $0 = filled }
        }
    }
}

/// Stands in for the model while drawing.
private struct PictureModel: LocalModel {
    let isAvailable = true
    func choose(instructions: String, prompt: String, fields: [ModelField]) async throws -> [String: String] {
        Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.choices.contains("Shopping") ? "Shopping" : $0.choices[0]) })
    }
}
