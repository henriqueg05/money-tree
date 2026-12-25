import AppKit
import MoneyCore
import MoneyUI
import SwiftUI

struct RootView: View {
    @StateObject private var shell: Shell

    /// The app gives its own `shell`, which the menu bar uses too.
    init(screen: String = "Overview", shell: Shell? = nil) {
        _shell = StateObject(wrappedValue: shell ?? Shell(screen: screen))
    }

    var body: some View { WindowContent().environmentObject(shell) }
}

private struct WindowContent: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var shell: Shell

    var body: some View {
        // A stack rather than a group, so that the leaves stay the same view from locked to open.
        ZStack {
            if store.phase == .open { main } else { LockView() }
            LeafReveal(open: store.phase == .open)
        }
        .tint(Theme.leaf)
        .foregroundStyle(Theme.ink)
        .frame(minWidth: 980, minHeight: 640)
        .alert("Something went wrong", isPresented: Binding(get: { store.problem != nil }, set: { if !$0 { store.problem = nil } })) {
            Button("OK") {}
        } message: { Text(store.problem ?? "") }
        .showsMoney(store)
        .onChange(of: store.lockCount) { shell.forgetRequests() }
    }

    private var main: some View {
        HStack(spacing: 0) {
            Group {
                if shell.sidebarHidden { rail } else { sidebar }
            }
            .padding([.leading, .vertical], Theme.panelInset)
            .sheet(item: $shell.sheet) { sheet($0) }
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
                ForEach(Features.all, id: \.name) { $0.banner(shown: shell.screen) { shell.go($0) } }
                // The identity follows the name, so that switching starts a screen afresh.
                Features.named(shell.screen)?.view { shell.go($0) }.id(shell.screen)
            }
            .environment(\.barRoom, shell.canPresent(store) ? Theme.barRoom : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .bottom) {
                if shell.canPresent(store) {
                    ZStack(alignment: .bottom) {
                        barFade
                        ActionBar().padding(.bottom, Theme.panelInset)
                    }
                }
            }
        }
        .background { CanopyLight().ignoresSafeArea() }
        .overlay {
            ForEach(Features.all, id: \.name) { $0.overlay { shell.go($0) } }
        }
        // A file dropped anywhere on the open window is imported.
        .dropDestination(for: URL.self) { urls, _ in
            guard let file = urls.first(where: \.isFileURL), shell.canPresent(store), shell.sheet == nil, !Windows.hasSheet
            else { return false }
            shell.present(.importStatement(file), store)
            return true
        }
        .sheet(isPresented: $store.askToMoveKey) { KeyMoveSheet(recoveryKey: store.recoveryKey ?? "").environmentObject(store) }
    }

    /// What scrolls under the bar fades into the paper, so that nothing is read behind its labels.
    private var barFade: some View {
        LinearGradient(stops: [.init(color: Theme.paper.opacity(0), location: 0),
                               .init(color: Theme.paper, location: 0.38)], startPoint: .top, endPoint: .bottom)
            .frame(height: Theme.barRoom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func sheet(_ which: Shell.Sheet) -> some View {
        Group {
            switch which {
            case .addTransaction: Features.addTransactionSheet()
            case .importStatement(let file): Features.importSheet(file: file)
            case .checkStatement: Features.checkSheet()
            }
        }
        .environmentObject(store)
        .foregroundStyle(Theme.ink).tint(Theme.leaf)
        .showsMoney(store)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Mark(size: 28)
                Text("Money Tree").font(.system(size: 15, weight: .semibold, design: .serif))
                Spacer(minLength: 0)
                sidebarButton("Hide sidebar")
            }
            .padding(.horizontal, 8).padding(.bottom, 8)
            ForEach(FeatureGroup.allCases.filter { $0.heading != nil }, id: \.self) { group in
                Text(group.heading ?? "").font(.caption.weight(.semibold)).quiet()
                    .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Features.shown.filter { $0.group == group }, id: \.name) { entry($0) }
            }
            Spacer(minLength: 8)
            ForEach(Features.shown.filter { $0.group == .settings }, id: \.name) { entry($0) }
            HStack(spacing: 12) {
                Button { store.hideAmounts.toggle() } label: { Image(systemName: store.hideAmounts ? "eye.slash" : "eye") }
                    .help("Hide or show amounts").accessibilityLabel("Hide or show amounts")
                Button { store.lock() } label: { Image(systemName: "lock") }.help("Lock now").accessibilityLabel("Lock now")
            }
            .buttonStyle(.plain).quiet().padding(.horizontal, 12).padding(.top, 8)
        }
        .padding(.horizontal, Theme.panelInset).padding(.vertical, 12)
        .frame(width: 204)
        .floating(in: panel)
    }

    private var panel: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous) }

    /// What stays of a hidden sidebar: the way back.
    private var rail: some View {
        VStack {
            sidebarButton("Show sidebar")
            Spacer()
        }
        .padding(.vertical, 12)
        .frame(width: 32)
        .floating(in: panel)
    }

    private func sidebarButton(_ label: String) -> some View {
        Button { shell.sidebarHidden.toggle() } label: { Image(systemName: "sidebar.left") }
            .buttonStyle(.plain).quiet().help(label).accessibilityLabel(label)
    }

    private func entry(_ f: any Feature) -> some View {
        let on = shell.screen == f.name
        let waiting = f.badge(store)
        return Button { shell.go(f.name) } label: {
            HStack(spacing: 8) {
                Image(systemName: f.icon).frame(width: 20)
                Text(f.title)
                Spacer(minLength: 0)
                if waiting > 0 {
                    Text("\(waiting)").font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.clay)
                }
            }
            .foregroundStyle(on ? Theme.leaf : Theme.ink)
            .fontWeight(on ? .semibold : .regular)
            .padding(.horizontal, 8).padding(.vertical, 8)
            .background(on ? Theme.card : .clear, in: RoundedRectangle(cornerRadius: Theme.boxRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(waiting > 0 ? "\(f.title), \(waiting) \(waiting == 1 ? "needs" : "need") a decision" : f.title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
