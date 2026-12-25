//
//  ReminderSyncTests.swift
//  ZHRTests
//
//  A care task can be confirmed from either side of the link, and both sides
//  have to end up agreeing. The failure this file exists to prevent is a *false
//  confirmation*: the caregiver being told a task was done when it was not, or
//  was reopened. That is the one error that stops someone checking, so it is the
//  direction every test here leans on.
//
//  Three layers are covered:
//
//    1. The wire format — an un-confirm is distinguishable from a confirmation,
//       and a payload that predates the flag still reads as a confirmation.
//    2. The phone's state machine — completing, reopening, and the timestamps.
//    3. The alert list — confirming one of two overdue tasks must not silence
//       the alert for the other.
//
//  The watch's own `markDone` is in the watch target, and its rules are covered
//  by `ZHR_Watch_App_Watch_AppTests` — which is also where the payload it sends
//  is pinned. The decoder below is the contract that payload has to satisfy, and
//  the two are written in different targets, so nothing but these tests compares
//  them.
//

import Foundation
import Testing
@testable import ZHR

// MARK: - Wire format

@Suite("Watch reminder wire format")
struct WatchReminderWireTests {

    private static let id = UUID()

    private func payload(done: Bool?) -> [String: Any] {
        var message: [String: Any] = [
            "evt": "reminderDone",
            "id": Self.id.uuidString,
            "at": 1_700_000_000.0
        ]
        if let done { message["done"] = done }
        return message
    }

    @Test func aConfirmationCarriesDone() throws {
        let event = try #require(WatchEventDecoder.event(from: payload(done: true)))
        guard case .reminderCompleted(let id, _, let done) = event else {
            Issue.record("expected a reminderCompleted event, got \(event)")
            return
        }
        #expect(id == Self.id)
        #expect(done)
    }

    /// The defect: an un-tick used to send nothing at all, so the phone could
    /// never learn about it.
    @Test func anUnconfirmedTaskCarriesDoneFalse() throws {
        let event = try #require(WatchEventDecoder.event(from: payload(done: false)))
        guard case .reminderCompleted(let id, _, let done) = event else {
            Issue.record("expected a reminderCompleted event, got \(event)")
            return
        }
        #expect(id == Self.id)
        #expect(!done, "un-ticking a task was read as a confirmation.")
    }

    /// A payload without the flag can only ever have meant a confirmation, so
    /// the default has to be `true` rather than `false`.
    @Test func aPayloadWithoutTheFlagReadsAsAConfirmation() throws {
        let event = try #require(WatchEventDecoder.event(from: payload(done: nil)))
        guard case .reminderCompleted(_, _, let done) = event else {
            Issue.record("expected a reminderCompleted event, got \(event)")
            return
        }
        #expect(done, "an older payload with no `done` key was read as an un-confirmation.")
    }

    @Test func aMalformedMessageIsRejected() {
        // `WatchEvent` carries no `Equatable` conformance — it holds a
        // `LocationSample` — so "was it rejected" is asked by pattern rather
        // than by comparing against `nil`.
        func rejected(_ message: [String: Any]) -> Bool {
            if case .none = WatchEventDecoder.event(from: message) { return true }
            return false
        }

        #expect(rejected(["evt": "reminderDone"]),
                "a message with no id was decoded.")
        #expect(rejected(["evt": "reminderDone", "id": "not-a-uuid", "at": 0.0]),
                "a message with an unparseable id was decoded.")
        #expect(rejected(["evt": "unknown"]),
                "an unknown event name was decoded.")
    }

    /// The command that carries a phone-side change to the wrist.
    @Test func setDoneNamesTheTaskAndTheState() {
        let message = WatchCommand.setDone(Self.id, isDone: false)
        #expect(message["cmd"] as? String == "setReminderDone")
        #expect(message["id"] as? String == Self.id.uuidString)
        #expect(message["done"] as? Bool == false)
    }
}

// MARK: - Phone-side state machine

@MainActor
@Suite("Reminder completion")
struct ReminderCompletionTests {

    /// Distinct from anything the app or a person would type, so cleanup can
    /// recognise its own rows and nothing else.
    private static let probe = "zz-test-reminder"

    /// Starts from a known-empty list. These tests run against the host app's
    /// real container, so anything left behind by an earlier run would otherwise
    /// change the overdue count the assertions depend on.
    private func emptyApp() -> AppState {
        let app = AppState(notifications: nil)
        for reminder in app.reminders { app.deleteReminder(reminder.id) }
        return app
    }

    private func addOverdue(_ app: AppState, _ suffix: String) -> UUID? {
        let title = "\(Self.probe) \(suffix)"
        app.addReminder(title: title, date: Date().addingTimeInterval(-3600))
        return app.reminders.first { $0.title == title }?.id
    }

    private func reminder(_ app: AppState, _ id: UUID) -> Reminder? {
        app.reminders.first { $0.id == id }
    }

    @Test func tickingATaskCompletesIt() throws {
        let app = emptyApp()
        defer { for r in app.reminders { app.deleteReminder(r.id) } }

        let id = try #require(addOverdue(app, "one"))
        app.toggleReminder(id)

        let task = try #require(reminder(app, id))
        #expect(task.isCompleted)
        #expect(task.completedAt != nil, "a completed task has no completion date, so adherence cannot be reported.")
    }

    /// The mirror of the watch defect, on the phone side: reopening has to work,
    /// and has to clear the completion date rather than leave a stale one behind
    /// that would still be counted as done.
    @Test func untickingATaskReopensIt() throws {
        let app = emptyApp()
        defer { for r in app.reminders { app.deleteReminder(r.id) } }

        let id = try #require(addOverdue(app, "one"))
        app.toggleReminder(id)
        app.toggleReminder(id)

        let task = try #require(reminder(app, id))
        #expect(!task.isCompleted, "a task ticked and then un-ticked stayed completed.")
        #expect(task.completedAt == nil, "the completion date survived the task being reopened.")
    }

    /// Two overdue tasks, one confirmed: the alert has to stay, because one task
    /// is still outstanding. Clearing it by hand did not notice that.
    @Test func confirmingOneOfTwoOverdueTasksKeepsTheAlert() throws {
        let app = emptyApp()
        defer { for r in app.reminders { app.deleteReminder(r.id) } }

        let first = try #require(addOverdue(app, "one"))
        _ = try #require(addOverdue(app, "two"))
        app.reassess()

        #expect(app.alerts.contains { $0.kind == .reminderMissed },
                "two overdue tasks raised no alert, so this test would prove nothing.")

        app.toggleReminder(first)

        // Stated as a presence check first, so a failure names the defect
        // instead of surfacing as a bare `nil` from a `#require`.
        let alert = app.alerts.first { $0.kind == .reminderMissed }
        #expect(alert != nil,
                "confirming one of two overdue tasks removed the alert entirely, so the caregiver is told nothing is outstanding while a task still is.")

        let message = alert?.message ?? ""
        #expect(!message.contains("2 care tasks"),
                "after confirming one of two tasks the alert still describes two as unconfirmed: \(message)")
        #expect(!message.contains("\(Self.probe) one"),
                "the alert still names the task that was just confirmed: \(message)")
    }

    @Test func confirmingTheLastOverdueTaskClearsTheAlert() throws {
        let app = emptyApp()
        defer { for r in app.reminders { app.deleteReminder(r.id) } }

        let only = try #require(addOverdue(app, "only"))
        app.reassess()
        #expect(app.alerts.contains { $0.kind == .reminderMissed },
                "an overdue task raised no alert, so this test would prove nothing.")

        app.toggleReminder(only)

        #expect(!app.alerts.contains { $0.kind == .reminderMissed },
                "the alert outlived the last overdue task.")
    }

    /// Reopening a task that is already past due makes it outstanding again, so
    /// the alert has to come back. Hand-clearing could only ever remove alerts.
    @Test func reopeningAnOverdueTaskRaisesTheAlertAgain() throws {
        let app = emptyApp()
        defer { for r in app.reminders { app.deleteReminder(r.id) } }

        let id = try #require(addOverdue(app, "one"))
        app.toggleReminder(id)
        #expect(!app.alerts.contains { $0.kind == .reminderMissed },
                "confirming the only overdue task left its alert in place.")

        app.toggleReminder(id)

        #expect(app.alerts.contains { $0.kind == .reminderMissed },
                "reopening an overdue task raised no alert — the caregiver is not told it is outstanding again.")
    }
}
