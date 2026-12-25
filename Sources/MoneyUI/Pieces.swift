import SwiftUI

// The pieces more than two screens are made of.

public extension View {
    /// Text that explains or dates something and should not compete with it.
    func quiet() -> some View { foregroundStyle(Theme.soft) }
}

private struct BarRoomKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

public extension EnvironmentValues {
    /// How much room a floating bar takes at the bottom of what scrolls. Nothing where there is none.
    var barRoom: CGFloat {
        get { self[BarRoomKey.self] }
        set { self[BarRoomKey.self] = newValue }
    }
}

/// A screen: its title, its buttons, and what scrolls below.
public struct Page<Content: View, Actions: View>: View {
    let title: String
    let actions: Actions
    let content: Content
    @Environment(\.barRoom) private var barRoom
    public init(title: String, @ViewBuilder actions: () -> Actions, @ViewBuilder content: () -> Content) {
        self.title = title; self.actions = actions(); self.content = content()
    }
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                HStack {
                    Text(title).font(Theme.pageTitle).foregroundStyle(Theme.ink)
                    Spacer()
                    actions
                }
                content
            }
            .padding(Theme.pageInset)
            .padding(.bottom, barRoom)
            .frame(maxWidth: 1080)
            .frame(maxWidth: .infinity)
        }
    }
}

public struct Card<Content: View>: View {
    let title: String?
    let content: Content
    @Environment(\.colorScheme) private var scheme
    public init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.content = content()
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: Theme.cardSpacing) {
            if let title { Text(title).font(.headline).foregroundStyle(Theme.ink) }
            content
        }
        .padding(Theme.cardInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).stroke(Theme.line))
        .overlay {
            // Light catching the top edge, in the dark only.
            if scheme == .dark {
                RoundedRectangle(cornerRadius: Theme.cardRadius).strokeBorder(Theme.highlight)
                    .mask(alignment: .top) { Rectangle().frame(height: Theme.cardRadius / 2) }
                    .allowsHitTesting(false)
            }
        }
    }
}

/// A title over a second line, with what belongs to it on the right. With an action, the whole row is a button.
public struct ListRow<Trailing: View>: View {
    let title: String, detail: String
    let action: (() -> Void)?
    let trailing: Trailing
    public init(title: String, detail: String, action: (() -> Void)? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.detail = detail; self.action = action; self.trailing = trailing()
    }
    public var body: some View {
        if let action {
            Button(action: action) { row.contentShape(Rectangle()) }.buttonStyle(.plain).padding(.vertical, Theme.rowInset)
        } else {
            row.padding(.vertical, Theme.rowInset)
        }
    }
    private var row: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.medium))
                Text(detail).quiet()
            }
            Spacer()
            trailing
        }
    }
}

/// What a list says when there is nothing in it.
public struct EmptyState: View {
    let title: String, text: String
    public init(title: String, text: String) { self.title = title; self.text = text }
    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Text(text).quiet()
        }
        .padding(.vertical, 12)
    }
}

public struct ProgressLine: View {
    let fraction: Double
    let color: Color
    public init(fraction: Double, color: Color = Theme.leaf) { self.fraction = fraction; self.color = color }
    public var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line)
                Capsule().fill(color).frame(width: max(4, g.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 7)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int(fraction * 100)) percent")
    }
}

/// A slim bar above a screen that asks to be looked at. Its content is laid out in a row.
public struct Notice<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        HStack { content }
            .padding(.horizontal, Theme.pageInset).padding(.vertical, 8)
            .background(Theme.clay.opacity(0.14)).background(Theme.paper)
    }
}

public extension View {
    /// Asks before deleting.
    func confirmDelete(_ title: LocalizedStringKey, isPresented: Binding<Bool>, delete: @escaping () -> Void) -> some View {
        confirmationDialog(title, isPresented: isPresented) {
            Button("Delete", role: .destructive, action: delete)
        }
    }

    /// Asks before deleting `item`, which is nil while nothing is asked, and says what goes with it.
    func confirmDelete<Item>(_ title: LocalizedStringKey, item: Binding<Item?>, message: @escaping (Item) -> Text,
                             delete: @escaping (Item) -> Void) -> some View {
        confirmationDialog(title, isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
                           presenting: item.wrappedValue) { one in
            Button("Delete", role: .destructive) { delete(one) }
        } message: { one in
            message(one)
        }
    }
}
