//
//  WatchTaskList.swift
//  ZHR Watch App
//
//  A care task as the watch knows it, and the rules that decide what the wearer
//  sees and what gets an alarm.
//
//  These rules used to live inside `WatchState`, mixed in with the watch session,
//  the location manager and the notification centre — and all of them were
//  `private`, so none could be tested. They are the watch's half of the seam with
//  the iPhone, which is exactly where a defect once told a caregiver that a task
//  was done after the wearer had un-ticked it. So they live here instead: pure
//  values, no I/O, and testable without a watch session or a simulator.
//

import Foundation

// MARK: - A care task as the watch knows it

/// The watch keeps its own copy so the list survives a relaunch, and so a
/// reminder that arrives twice is still one task.
nonisolated struct WatchTask: Identifiable, Codable, Hashable {
    var id: UUID
    var title: String
    var date: Date
    var isDone: Bool = false
}

extension WatchTask {

    /// Whether this task should have an alarm armed for it.
    ///
    /// A confirmed task must not be re-armed, and neither must one whose moment
    /// has already passed — an alarm set for a past date fires at once, which
    /// would tell the wearer to do something that is already overdue.
    func needsAlarm(at now: Date = Date()) -> Bool {
        !isDone && date > now
    }
}

// MARK: - The list

/// The watch's copy of the care list, and the decisions it makes.
///
/// Always kept in date order, so the wrist shows the next thing first.
nonisolated struct WatchTaskList {

    private(set) var tasks: [WatchTask]

    init(_ tasks: [WatchTask] = []) {
        self.tasks = tasks.sorted { $0.date < $1.date }
    }

    func task(_ id: UUID) -> WatchTask? {
        tasks.first { $0.id == id }
    }

    /// Adds or updates a task, and returns the copy that was actually stored.
    ///
    /// The return value is the point. A re-delivery must not create a second
    /// copy, and must not undo a confirmation the wearer already made on the
    /// wrist — so the caller has to schedule from the stored copy rather than
    /// from the payload that just arrived, whose `isDone` is always `false`.
    @discardableResult
    mutating func upsert(_ task: WatchTask) -> WatchTask {
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index].title = task.title
            tasks[index].date = task.date
            sort()
            return tasks[index]
        }
        tasks.append(task)
        sort()
        return task
    }

    /// Toggles a task and returns it as it now stands.
    ///
    /// `nil` means the id is unknown, which the caller must not read as "not
    /// done" — there would be nothing to tell the phone about. Returning the
    /// task rather than a `Bool` saves the caller looking it up a second time.
    @discardableResult
    mutating func toggle(_ id: UUID) -> WatchTask? {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return nil }
        tasks[index].isDone.toggle()
        return tasks[index]
    }

    /// Applies a completion decided on the phone, and reports whether it changed
    /// anything — so a redundant delivery neither re-arms nor cancels an alarm.
    @discardableResult
    mutating func applyDone(_ id: UUID, _ done: Bool) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              tasks[index].isDone != done
        else { return false }

        tasks[index].isDone = done
        return true
    }

    /// Removes a task if it is there. Removing one that is not is not an error —
    /// the phone and the watch can each be the first to hear about a deletion.
    mutating func remove(_ id: UUID) {
        tasks.removeAll { $0.id == id }
    }

    /// The tasks the wearer should see: today's, plus anything still unconfirmed
    /// from before.
    ///
    /// The second half matters. A task that fell due yesterday and was never
    /// confirmed is still something to do, and hiding it because its date has
    /// passed would quietly drop a reminder the family is relying on.
    func visible(on day: Date = Date(), calendar: Calendar = .current) -> [WatchTask] {
        tasks.filter {
            calendar.isDate($0.date, inSameDayAs: day) || (!$0.isDone && $0.date < day)
        }
    }

    private mutating func sort() {
        tasks.sort { $0.date < $1.date }
    }
}
