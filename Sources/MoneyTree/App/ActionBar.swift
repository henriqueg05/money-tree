import AppKit
import MoneyUI
import SwiftUI

/// What is done most, floating at the bottom of the window. It draws back to a small capsule while
/// scrolling down and returns on scrolling up, or under the pointer. The menus hold the shortcuts.
struct ActionBar: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var shell: Shell
    @MayMove private var mayMove
    /// With VoiceOver it never draws back, so that every action stays within reach.
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var shrunk: Bool
    @State private var scrolls: Any?

    init(shrunk: Bool = false) { _shrunk = State(initialValue: shrunk) }

    var body: some View {
        FloatingGroup(spacing: 8) {
            if shrunk && !voiceOver {
                Button { draw(back: false) } label: {
                    Image(systemName: "ellipsis").font(.headline)
                        .frame(width: 56, height: 28).contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .floating(in: Capsule())
                .help("Show actions").accessibilityLabel("Show actions")
            } else {
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        action("Add", "plus", help: "Add a transaction") { shell.present(.addTransaction, store) }
                            .foregroundStyle(Theme.leaf)
                        action("Import", "square.and.arrow.down", help: "Import a statement") {
                            shell.present(.importStatement(nil), store)
                        }
                        let update = Features.bankUpdate(store)
                        action("Update from bank", "arrow.triangle.2.circlepath", help: "Update from bank") { update?() }
                            .disabled(update == nil)
                    }
                    .padding(4)
                    .floating(in: Capsule())
                    action("Search", "magnifyingglass", help: "Search transactions") { shell.find() }
                        .padding(4)
                        .floating(in: Capsule())
                }
                .fixedSize()
            }
        }
        .onHover { if $0 { draw(back: false) } }
        .onChange(of: shell.screen) { draw(back: false) }
        .onAppear(perform: watch)
        .onDisappear {
            if let scrolls { NSEvent.removeMonitor(scrolls) }
            scrolls = nil
        }
    }

    private func action(_ title: String, _ icon: String, help: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: icon).labelStyle(.titleAndIcon)
                .padding(.horizontal, 12).frame(height: 28).contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func draw(back: Bool) {
        guard shrunk != back else { return }
        withAnimation(mayMove ? .easeInOut(duration: Theme.Motion.settle) : nil) { shrunk = back }
    }

    /// Lists and pages scroll in different ways, so the wheel and trackpad are watched themselves.
    private func watch() {
        guard scrolls == nil else { return }
        scrolls = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            let y = event.scrollingDeltaY
            if abs(y) > 2, abs(y) > abs(event.scrollingDeltaX), !Windows.hasSheet { draw(back: y < 0) }
            return event
        }
    }
}
