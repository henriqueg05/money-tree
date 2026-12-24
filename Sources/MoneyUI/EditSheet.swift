import SwiftUI

/// The sheet that adds or changes one thing: a form with Cancel and Save.
public struct EditSheet<Content: View>: View {
    @Environment(\.dismiss) var dismiss
    let title: String
    let ok: Bool
    let content: Content
    let save: () -> Void
    public init(title: String, ok: Bool, @ViewBuilder content: () -> Content, save: @escaping () -> Void) {
        self.title = title; self.ok = ok; self.content = content(); self.save = save
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.title2.weight(.semibold)).padding([.horizontal, .top], 20)
            Form { content }.formStyle(.grouped).scrollContentBackground(.hidden)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save(); dismiss() }.keyboardShortcut(.defaultAction).disabled(!ok)
            }.padding(20)
        }
        .frame(width: 460)
    }
}
