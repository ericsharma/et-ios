import ETCore
import SwiftUI

/// Later on a task for you (Board #450): Tonight, Tomorrow, Next week, or a
/// date. etd blocks it until then, takes it out of the lists, and brings it
/// back on top with one push.
struct LaterButtons: View {
    /// The moment picked, as Unix seconds (UTC).
    let pick: (UInt64) -> Void
    let pickDate: () -> Void

    var body: some View {
        let calendar = Calendar.current
        ForEach(Later.choices(now: Date(), calendar: calendar), id: \.choice) { choice in
            Button(Later.label(choice.choice, choice.date, calendar: calendar)) { pick(UInt64(choice.date.timeIntervalSince1970)) }
        }
        Button("A date…") { pickDate() }
    }
}

/// A day and time of the owner's choosing, from tomorrow on.
struct LaterDateSheet: View {
    let task: BoardTask
    let pick: (UInt64) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = Later.date(.tomorrow, now: Date(), calendar: .current) ?? Date().addingTimeInterval(86400)

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("#\(task.id) \(task.title)").lineLimit(3)
                    DatePicker("Back on", selection: $date, in: Date().addingTimeInterval(60)..., displayedComponents: [.date, .hourAndMinute])
                        .datePickerStyle(.graphical)
                } footer: {
                    Text("Until then it leaves the lists and counts. On that day it is open again on top, with one push.")
                }
            }
            .navigationTitle("Later")
            .boardInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Later") {
                        pick(UInt64(date.timeIntervalSince1970))
                        dismiss()
                    }
                }
            }
        }
    }
}

/// The tasks that wait for a date, in one closed row: "3 later".
struct LaterRows: View {
    let tasks: [BoardTask]
    let now: (UInt32) -> Void
    @State private var open = false

    var body: some View {
        Button {
            withAnimation { open.toggle() }
        } label: {
            HStack {
                Label(Later.count(tasks.count), systemImage: "clock")
                Spacer()
                Image(systemName: "chevron.right").rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if open {
            ForEach(tasks) { task in
                NavigationLink(value: task.id) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("#\(task.id) \(task.title)").lineLimit(2)
                        if let until = task.waitsUntil {
                            Text("Back \(Later.text(Date(timeIntervalSince1970: TimeInterval(until)), now: Date(), calendar: .current))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .swipeActions {
                    Button("Now", systemImage: "arrow.uturn.backward") { now(task.id) }.tint(.blue)
                }
            }
        }
    }
}
