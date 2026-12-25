import MoneyUI
import SwiftUI

/// Everything set once and seldom changed, one section at a time.
struct SettingsScreen: View {
    @EnvironmentObject var shell: Shell

    var body: some View {
        let sections = Features.sections
        let current = sections.first { $0.name == shell.section } ?? sections.first
        VStack(spacing: 0) {
            Picker("Settings section", selection: $shell.section) {
                ForEach(sections, id: \.name) { Text($0.section.title).tag($0.name) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .accessibilityLabel("Settings section")
            .padding(.top, Theme.sectionSpacing)
            current?.section.view().id(current?.name)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
