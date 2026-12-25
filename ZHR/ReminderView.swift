//
//  ReminderView.swift
//  ZHR
//
//  Care tasks: what is scheduled, and what has actually been confirmed.
//
//  The distinction between "scheduled" and "confirmed" is the whole point. A
//  list that only records intent tells a caregiver nothing; recording the
//  confirmation is what makes adherence reportable to a doctor.
//

import SwiftUI

struct ReminderView: View {

    @EnvironmentObject private var app: AppState
    @State private var isAddingTask = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    DayStrip(selection: $app.selectedDate)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                }

                Section {
                    if tasks.isEmpty {
                        Text("Nothing scheduled for this day.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .cardRowBackground()
                    } else {
                        ForEach(tasks) { task in
                            TaskRow(reminder: task) { app.toggleReminder(task.id) }
                                .cardRowBackground()
                        }
                        .onDelete(perform: delete)
                    }
                } header: {
                    Text(dayTitle)
                } footer: {
                    Text(footer)
                }

                Section {
                    Button {
                        isAddingTask = true
                    } label: {
                        Label("Add a care task", systemImage: "plus.circle.fill")
                    }
                    .cardRowBackground()

                    NavigationLink {
                        ActivityView()
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Something to do together")
                                    .font(.subheadline.weight(.medium))
                                Text("Ideas that suit someone living with memory loss.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "sparkles")
                                .foregroundStyle(Palette.accent)
                        }
                    }
                    .cardRowBackground()
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Palette.page.ignoresSafeArea())
            .navigationTitle("Care")
            .sheet(isPresented: $isAddingTask) { AddTaskSheet() }
        }
    }

    private var tasks: [Reminder] {
        app.reminders(on: app.selectedDate)
    }

    private var dayTitle: String {
        Calendar.current.isDateInToday(app.selectedDate)
            ? "Today"
            : app.selectedDate.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    private var footer: String {
        guard !tasks.isEmpty else {
            return "Tap Add a care task to schedule the first one."
        }
        let confirmed = tasks.filter(\.isCompleted).count
        let overdue = tasks.filter { !$0.isCompleted && $0.date < Date() }.count

        var text = "\(confirmed) of \(tasks.count) confirmed."
        if overdue > 0 {
            text += " \(overdue) overdue and unconfirmed."
        }
        return text
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            app.deleteReminder(tasks[index].id)
        }
    }
}

// MARK: - Day strip

/// Seven days, starting today. Forward-looking on purpose: this screen is about
/// what still needs doing, and the record of what happened lives in the report.
private struct DayStrip: View {

    @Binding var selection: Date

    private var days: [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(days, id: \.self) { day in
                DayButton(day: day,
                          isSelected: Calendar.current.isDate(day, inSameDayAs: selection)) {
                    selection = day
                }
            }
        }
    }
}

private struct DayButton: View {

    let day: Date
    let isSelected: Bool
    let action: () -> Void

    private var isToday: Bool { Calendar.current.isDateInToday(day) }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(day.formatted(.dateTime.weekday(.narrow)))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.85) : .secondary)

                Text(day.formatted(.dateTime.day()))
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? .white : .primary)

                Circle()
                    .fill(isToday ? (isSelected ? Color.white : Palette.accent) : .clear)
                    .frame(width: 5, height: 5)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(isSelected ? Palette.accent : Palette.card,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

// MARK: - Task row

private struct TaskRow: View {

    let reminder: Reminder
    let toggle: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: toggle) {
                Image(systemName: reminder.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(reminder.isCompleted ? Palette.ok : Color.secondary)
                    .frame(width: Metrics.minTapTarget, height: Metrics.minTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(reminder.isCompleted ? "Mark as not done" : "Mark as done")
            .accessibilityValue(reminder.isCompleted ? "Done" : "Not done")

            VStack(alignment: .leading, spacing: 3) {
                Text(reminder.title)
                    .font(.body)
                    .strikethrough(reminder.isCompleted, color: .secondary)
                    .foregroundStyle(reminder.isCompleted ? Color.secondary : Color.primary)

                HStack(spacing: 5) {
                    Text(Fmt.time(reminder.date))

                    if reminder.isCompleted, let confirmedAt = reminder.completedAt {
                        Text("· confirmed \(Fmt.ago(confirmedAt))")
                    } else if reminder.date < Date() {
                        Text("· due \(Fmt.ago(reminder.date))")
                            .foregroundStyle(Palette.caution)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.top, 12)

            Spacer(minLength: 0)
        }
    }
}

// MARK: - Add

private struct AddTaskSheet: View {

    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var date = Date()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What needs doing?", text: $title)
                        .textInputAutocapitalization(.sentences)
                }

                Section {
                    DatePicker("When", selection: $date, displayedComponents: [.date, .hourAndMinute])
                } footer: {
                    Text("ZHR notifies you on this iPhone and pushes the task to the watch, "
                         + "so it can be confirmed from the wrist.")
                }
            }
            .navigationTitle("New task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        app.addReminder(title: title, date: date)
                        dismiss()
                    }
                    .disabled(trimmedTitle.isEmpty)
                }
            }
            .onAppear {
                date = defaultDate
            }
        }
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A sensible starting point: the next whole hour today, or 9am on a day
    /// that has not started yet.
    private var defaultDate: Date {
        let calendar = Calendar.current
        let selected = app.selectedDate

        if calendar.isDateInToday(selected) {
            var components = DateComponents()
            components.minute = 0
            return calendar.nextDate(after: Date(),
                                     matching: components,
                                     matchingPolicy: .nextTime) ?? Date()
        }

        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: selected) ?? selected
    }
}
