import AppKit
import MoneyCore
import SwiftUI

struct AskFeature: Feature {
    let name = "Ask", title = "Ask", icon = "questionmark.bubble"
    let group = FeatureGroup.settings
    /// No screen of its own: Command-K opens it over any screen, and its switch is in Settings.
    let isHidden = true

    var settingsSection: SettingsSection? { SettingsSection(title: "Ask") { AnyView(AskSettings()) } }
    func overlay(go: @escaping (String) -> Void) -> AnyView? { AnyView(AskOverlay(go: go)) }
    func checks(in dir: URL, _ check: (String, Bool) -> Void) { askChecks(in: dir, check) }

    func snapshots(_ store: Store, _ shot: (AnyView, String, NSSize, Bool) -> Void) {
        let size = NSSize(width: 1180, height: 780)
        store.openDemo()
        shot(AnyView(RootView(screen: name).environmentObject(store)), "Ask dark", size, true)
        func pictures(_ title: String, _ typed: String, submit: Bool, sure: Bool = true) {
            let picture = AskPicture(typed: typed, submit: submit, model: PictureModel(sure: sure))
            for dark in [false, true] {
                shot(AnyView(RootView(screen: "Overview").environmentObject(store).environment(\.askPicture, picture)),
                     title + (dark ? " dark" : ""), size, dark)
            }
        }
        // Glass is not drawn into a picture, so one shows the field's solid surface.
        let solid = AskPicture(typed: "co", model: PictureModel(sure: true))
        shot(AnyView(RootView(screen: "Overview").environmentObject(store).environment(\.askPicture, solid)
            .environment(\.forceReduceTransparency, true)), "Ask reduce transparency", size, false)
        pictures("Ask results", "co", submit: false)
        pictures("Ask answer", "how much did I blow on eating out last month compared with the month before?", submit: true)
        pictures("Ask unsure", "quanto torrei em gelados?", submit: true, sure: false)
        store.hideAmounts = true
        pictures("Ask answer hidden", "how much on eating out this year?", submit: true)
        store.hideAmounts = false
    }
}

/// Stands in for the model while drawing.
private struct PictureModel: LocalModel {
    let sure: Bool
    let isAvailable = true
    func choose(instructions: String, prompt: String, fields: [ModelField]) async throws -> [String: String] {
        ["measure": "spent", "label": "Eating out", "merchant": "none", "period": "last month",
         "comparison": "previous period", "sure": sure ? "yes" : "no"]
    }
}
