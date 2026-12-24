import AppKit
import MoneyCore
import MoneyUI
import SwiftUI

struct RootView: View {
    @EnvironmentObject var store: Store
    /// The name of the feature on screen.
    @State var screen = "Overview"

    var body: some View {
        Group {
            if store.phase == .open { main } else { LockView() }
        }
        .tint(Theme.leaf)
        .foregroundStyle(Theme.ink)
        .frame(minWidth: 980, minHeight: 640)
        .alert("Something went wrong", isPresented: Binding(get: { store.problem != nil }, set: { if !$0 { store.problem = nil } })) {
            Button("OK") {}
        } message: { Text(store.problem ?? "") }
        .showsMoney(store)
    }

    private var main: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Theme.line).frame(width: 1)
            VStack(spacing: 0) {
                if store.isDemo {
                    Notice {
                        Text("Demo with invented numbers. Nothing here is saved.")
                        Spacer()
                        Button("Leave demo") { store.lock() }
                    }
                }
                if store.olderCopy {
                    Notice {
                        Text("This is an older copy of your data than the last one opened here.")
                        Spacer()
                        Button("OK") { store.olderCopy = false }
                    }
                }
                ForEach(Features.all, id: \.name) { $0.banner(shown: screen) { screen = $0 } }
                // The identity follows the name, so that switching starts a screen afresh.
                Features.named(screen)?.view { screen = $0 }.id(screen)
            }
        }
        .sheet(isPresented: $store.askToMoveKey) { KeyMoveSheet(recoveryKey: store.recoveryKey ?? "").environmentObject(store) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Mark(size: 28)
                Text("Money Tree").font(.system(size: 15, weight: .semibold, design: .serif))
            }
            .padding(.horizontal, 8).padding(.bottom, 18)
            ForEach(Features.shown, id: \.name) { f in
                let on = screen == f.name
                Button { screen = f.name } label: {
                    HStack(spacing: 10) {
                        Image(systemName: f.icon).frame(width: 20)
                        Text(f.title)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(on ? Theme.leaf : Theme.ink)
                    .fontWeight(on ? .semibold : .regular)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(on ? Theme.card : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(f.shortcut.map { KeyboardShortcut($0, modifiers: .command) })
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer()
            HStack(spacing: 14) {
                Button { store.hideAmounts.toggle() } label: { Image(systemName: store.hideAmounts ? "eye.slash" : "eye") }
                    .help("Hide or show amounts").accessibilityLabel("Hide or show amounts")
                Button { store.lock() } label: { Image(systemName: "lock") }.help("Lock now").accessibilityLabel("Lock now")
            }
            .buttonStyle(.plain).quiet().padding(.horizontal, 12)
        }
        .padding(.horizontal, 12).padding(.vertical, 20)
        .frame(width: 212)
        .background(Theme.side)
    }
}
