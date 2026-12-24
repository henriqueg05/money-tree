import SwiftUI

func monthName(_ d: Date) -> String { d.formatted(.dateTime.month(.wide).year()) }

struct MonthPicker: View {
    @Binding var month: Date
    private func move(_ n: Int) { month = Calendar.current.date(byAdding: .month, value: n, to: month) ?? month }
    var body: some View {
        HStack(spacing: 8) {
            Button { move(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Previous month")
            Text(monthName(month)).frame(width: 130)
            Button { move(1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Next month")
                .disabled(Calendar.current.isDate(month, equalTo: .now, toGranularity: .month))
        }
    }
}
