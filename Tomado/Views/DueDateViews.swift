import SwiftUI

/// 行の右に出す締切。近づくほど目立たせる
struct DueLabel: View {
    let due: Date

    var body: some View {
        let days = DueDate.daysLeft(until: due)
        Text(Self.short(due, days: days))
            .font(.system(size: 10, weight: days <= 3 ? .semibold : .regular))
            .monospacedDigit()
            .foregroundColor(days <= 0 ? .red : days <= 3 ? .orange : .secondary)
            .fixedSize()
            .help(Self.full(due, days: days))
            .accessibilityLabel(Self.full(due, days: days))
    }

    private static func short(_ due: Date, days: Int) -> String {
        switch days {
        case ..<0: return String(localized: "due.overdue \(-days)")
        case 0: return String(localized: "due.today")
        case 1: return String(localized: "due.tomorrow")
        default: return String(localized: "due.on \(due.formatted(.dateTime.month(.defaultDigits).day()))")
        }
    }

    private static func full(_ due: Date, days: Int) -> String {
        let date = due.formatted(.dateTime.year().month(.defaultDigits).day().weekday(.abbreviated))
        return days < 0 ? String(localized: "due.fullOverdue \(date) \(-days)") : String(localized: "due.full \(date) \(days)")
    }
}

/// カレンダーから締切を選ぶ
struct DueDateSheet: View {
    let task: TodoTask
    let onSave: (Date?) -> Void
    let onCancel: () -> Void
    @State private var date: Date

    init(task: TodoTask, onSave: @escaping (Date?) -> Void, onCancel: @escaping () -> Void) {
        self.task = task
        self.onSave = onSave
        self.onCancel = onCancel
        _date = State(initialValue: task.due ?? Date())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(task.titleWithoutDue).font(.headline).lineLimit(2)
            DatePicker("", selection: $date, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .frame(maxWidth: .infinity)
            HStack {
                if task.due != nil { Button(String(localized: "due.clear")) { onSave(nil) } }
                Spacer()
                Button(String(localized: "button.cancel"), action: onCancel).keyboardShortcut(.cancelAction)
                Button(String(localized: "button.save")) { onSave(date) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 290)
    }
}
