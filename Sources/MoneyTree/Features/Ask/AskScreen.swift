import MoneyCore
import MoneyUI
import SwiftUI

/// Opens the panel with something typed, for the pictures.
struct AskPicture {
    var typed: String
    var submit = false
    var model: any LocalModel
}

private struct AskPictureKey: EnvironmentKey { static var defaultValue: AskPicture? { nil } }

extension EnvironmentValues {
    var askPicture: AskPicture? {
        get { self[AskPictureKey.self] }
        set { self[AskPictureKey.self] = newValue }
    }
}

/// Command-K and what it opens, over the whole window.
struct AskOverlay: View {
    let go: (String) -> Void
    @EnvironmentObject var store: Store
    @EnvironmentObject var shell: Shell
    @StateObject private var ask = AskModel()
    @Environment(\.askPicture) private var picture
    @FocusState private var typing: Bool

    var body: some View {
        ZStack {
            // Holds the shortcut, so that it works on every screen of the open window.
            Button("Ask", action: toggle)
                .keyboardShortcut("k", modifiers: .command)
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            if ask.isOpen { panel }
        }
        .onChange(of: store.lockCount) { ask.close() }
        .onChange(of: shell.screen) { ask.close() }
        .onChange(of: shell.sheet) { if shell.sheet != nil { ask.close() } }
        .onDisappear { ask.close() }
        .onAppear {
            guard let picture else { return }
            ask.model = picture.model
            ask.open(store.data)
            ask.type(picture.typed)
            if picture.submit { submit() }
        }
    }

    private func toggle() {
        if ask.isOpen { return ask.close() }
        // Review answers to Return, digits and Space, which would label a merchant while he types here.
        guard store.phase == .open, shell.screen != "Review", shell.sheet == nil, !store.askToMoveKey, store.problem == nil,
              !Windows.hasSheet else { return }
        ask.open(store.data)
    }

    private var panel: some View {
        ZStack {
            Theme.paper.opacity(0.7).ignoresSafeArea()
                .onTapGesture { ask.close() }
                .accessibilityHidden(true)
            VStack(spacing: Theme.cardSpacing) {
                field
                Card { content }.frame(height: 420)
            }
            .frame(width: 600)
            .padding(.vertical, Theme.pageInset)
        }
        .onExitCommand { ask.close() }
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").quiet()
            TextField("Find or ask", text: Binding(get: { ask.text }, set: { ask.type($0) }), prompt: Text("Find, or ask how much"))
                .textFieldStyle(.plain).font(.title3)
                .focused($typing)
                .onSubmit(submit)
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
                .onKeyPress(.escape) { ask.close(); return .handled }
        }
        .padding(Theme.cardInset)
        .floating(in: RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
        .onAppear { typing = true }
    }

    @ViewBuilder private var content: some View {
        switch ask.shown {
        case .find: found
        case .thinking:
            Text("Reading your question…").quiet()
        case .answer(let q):
            AskAnswerView(answer: store.data.askAnswer(q), words: store.data.askWords(q, merchants: ask.merchants)) { id, month in
                ask.close()
                shell.showTransactions(month: month, category: .one(id), onlyPending: false)
            }
        case .filters(let queries):
            VStack(alignment: .leading, spacing: 8) {
                Text("Not sure what you meant. Did you mean one of these?").quiet()
                ForEach(Array(queries.enumerated()), id: \.offset) { i, q in
                    row(store.data.askWords(q, merchants: ask.merchants), kind: "", icon: "line.3.horizontal.decrease",
                        on: i == ask.selection) { ask.show(q) }
                }
            }
        }
    }

    @ViewBuilder private var found: some View {
        let items = items
        VStack(alignment: .leading, spacing: 8) {
            if ask.text.looksLikeQuestion { Text("Press Return to answer.").quiet() }
            if items.isEmpty {
                if !ask.text.looksLikeQuestion {
                    EmptyState(title: "Nothing found", text: "Try a merchant, a label, a screen or a question.")
                }
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                                row(item.title, kind: item.kind, icon: item.icon, on: i == ask.selection) { perform(item.pick) }
                                    .id(i)
                            }
                        }
                    }
                    .onChange(of: ask.selection) { scroll.scrollTo(ask.selection) }
                }
            }
        }
    }

    private func row(_ title: String, kind: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 20).quiet()
                Text(title)
                Spacer(minLength: 0)
                Text(kind).font(.caption).quiet()
            }
            .padding(.horizontal, 8).padding(.vertical, 8)
            .background(on ? Theme.paper : .clear, in: RoundedRectangle(cornerRadius: Theme.boxRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var items: [AskModel.Item] {
        var screens = Features.shown.map { AskModel.Item(title: $0.title, kind: "Screen", icon: $0.icon, pick: .screen($0.name)) }
        screens += Features.sections.map {
            AskModel.Item(title: $0.section.title, kind: "Settings", icon: Features.named($0.name)?.icon ?? "gearshape", pick: .screen($0.name))
        }
        var actions: [AskModel.Item] = []
        func action(_ title: String, _ icon: String, _ a: AskModel.Action) {
            actions.append(AskModel.Item(title: title, kind: "Action", icon: icon, pick: .action(a)))
        }
        if shell.canPresent(store) {
            action("Add transaction", "plus", .add)
            action("Import statement", "square.and.arrow.down", .importStatement)
            action("Check a statement", "checkmark.circle", .check)
        }
        if Features.bankUpdate(store) != nil { action("Update from bank", "arrow.clockwise", .update) }
        action(store.hideAmounts ? "Show amounts" : "Hide amounts", store.hideAmounts ? "eye" : "eye.slash", .amounts)
        action("Lock now", "lock", .lock)
        return ask.items(store.data, screens: screens, actions: actions)
    }

    private func move(_ by: Int) -> KeyPress.Result {
        let count: Int
        switch ask.shown {
        case .find: count = items.count
        case .filters(let q): count = q.count
        case .thinking, .answer: return .ignored
        }
        if count > 0 { ask.selection = (ask.selection + by + count) % count }
        return .handled
    }

    private func submit() {
        typing = true
        switch ask.shown {
        case .filters(let queries):
            if queries.indices.contains(ask.selection) { ask.show(queries[ask.selection]) }
        case .find:
            let items = items
            // An arrow picks a result even while a question is typed.
            if items.indices.contains(ask.selection), !ask.text.looksLikeQuestion || ask.selection > 0 {
                return perform(items[ask.selection].pick)
            }
            guard let asked = ask.submit(store.data) else { return }
            let model = ask.model
            Task {
                let q = await asked.question.query(from: model)
                ask.receive(q, ticket: asked.ticket, closest: asked.closest)
            }
        case .thinking, .answer:
            break
        }
    }

    private func perform(_ pick: AskModel.Pick) {
        if case .query(let q) = pick { return ask.show(ask.fitted(q, store.data)) }
        ask.close()
        switch pick {
        case .screen(let name): go(name)
        case .action(.add): shell.present(.addTransaction, store)
        case .action(.importStatement): shell.present(.importStatement(nil), store)
        case .action(.check): shell.present(.checkStatement, store)
        case .action(.update): Features.bankUpdate(store)?()
        case .action(.lock): store.lock()
        case .action(.amounts): store.hideAmounts.toggle()
        case .query: break
        }
    }
}

/// The figure, what was asked in plain words, and the rows that make the figure up.
private struct AskAnswerView: View {
    @EnvironmentObject var store: Store
    let answer: AskAnswer
    let words: String
    let showLabel: (UUID, Date?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(words).quiet()
            figure(answer.value)
                .font(Theme.figureTotal)
                .foregroundStyle(answer.query.measure == .received ? Theme.leaf : Theme.ink)
            if let other = answer.other {
                HStack(spacing: 4) {
                    Text("\(other.period.title):")
                    figure(other.value)
                    Text("·")
                    figure(abs(answer.value - other.value))
                    Text(answer.value == other.value ? "difference" : answer.value > other.value ? "more now" : "less now")
                }
                .quiet()
            }
            if answer.query.measure == .spent, answer.value < 0 { Text("More came back than was spent.").quiet() }
            if case .label(let id) = answer.query.target {
                Button("Show in Transactions") { showLabel(id, month) }.buttonStyle(.link)
            }
            if answer.rows.isEmpty {
                EmptyState(title: "Nothing found", text: "No rows match this.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(answer.rows) { t in
                            ListRow(title: store.derived.name(t.text), detail: t.date.formatted(.dateTime.day().month(.abbreviated).year())) {
                                Amount(t.cents, sign: true).monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func figure(_ value: Int) -> some View {
        if answer.query.measure == .count { Text("\(value)") } else { Amount(value) }
    }

    /// Transactions can show one month or all time, not a year.
    private var month: Date? {
        guard case .month = answer.query.period else { return nil }
        return answer.query.period.interval(.current)?.start
    }
}

/// The one switch for the model on this Mac.
struct AskSettings: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Page(title: "Ask") {} content: {
            Card {
                Toggle("Use the model on this Mac", isOn: Binding(
                    get: { !store.data.modelIsOff },
                    set: { on in store.change { $0.modelIsOff = !on } }))
                    .toggleStyle(.switch)
                Text("It helps to read a question in Ask and suggests labels. It runs on this Mac, never adds anything up and never changes your data. With it off, both work by rules.").quiet()
                if !OnDeviceModel().isAvailable { Text("This Mac has no model available now, so rules are used.").quiet() }
                Text("Press Command-K on any screen to find or ask.").quiet()
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
