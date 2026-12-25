//
//  AppStateTests.swift
//  ZHRTests
//
//  `reassess()` is the app's single decision point. It recomputes the wear
//  assessment, the battery forecast, and the whole alert list, and it runs on
//  every launch, on every incoming fix, after any change to a care task, after a
//  health read, and whenever the app returns to the foreground.
//
//  Running it repeatedly is therefore normal rather than exceptional, and the
//  alert list has to survive that. `raise` must *replace* an alert of the same
//  kind, not add a second one — otherwise a watch left flat all afternoon would
//  collect a fresh "Watch battery low" every time the phone is unlocked, and the
//  list would grow without bound while saying the same thing.
//
//  The other suites cover the arithmetic; this one covers the accumulation. The
//  property is invisible from the outside until it breaks, which is exactly why
//  it is asserted here instead of assumed.
//
//  Each test first plants an overdue task, because that raises `.reminderMissed`
//  with certainty. Without it the list could be empty, and "the list did not grow"
//  would pass while proving nothing at all — a green test for a broken feature.
//  The precondition is asserted for the same reason.
//
//  Only the *shape* of the list is asserted, never its full contents: which other
//  alerts fire depends on ambient stored state, and a test that named them would
//  fail for reasons that have nothing to do with the defect it guards.
//

import Foundation
import Testing
@testable import ZHR

@MainActor
@Suite("AppState alerts")
struct AppStateTests {

    /// Distinct from anything the app or a person would type, so the cleanup
    /// below can recognise its own rows and nothing else.
    private static let probeTitle = "zz-test-overdue-probe"

    /// Plants an overdue, unconfirmed task and returns the app.
    ///
    /// The task is deliberately in the past: `addReminder` skips scheduling a
    /// notification for a past date, so this cannot leave a pending notification
    /// behind, and an overdue task is exactly what `evaluateAlerts` reports.
    private func appWithAnOverdueTask() -> AppState {
        let app = AppState(notifications: nil)
        app.addReminder(title: Self.probeTitle, date: Date().addingTimeInterval(-3600))
        return app
    }

    /// Removes every probe row, so the host container is left as it was found and
    /// a later run does not inherit this one's state.
    private func removeProbes(from app: AppState) {
        for reminder in app.reminders where reminder.title == Self.probeTitle {
            app.deleteReminder(reminder.id)
        }
    }

    /// The first call settles the list; the five after it must not extend it.
    @Test func repeatedReassessmentDoesNotAccumulateAlerts() {
        let app = appWithAnOverdueTask()
        defer { removeProbes(from: app) }

        app.reassess()

        #expect(app.alerts.contains { $0.kind == .reminderMissed },
                "an overdue unconfirmed task raised no alert, so this test would have passed without exercising anything.")

        let settled = app.alerts.count
        for _ in 0..<5 { app.reassess() }

        #expect(app.alerts.count == settled,
                "reassess() ran six times and the alert list went from \(settled) to \(app.alerts.count) entries — alerts are being appended instead of recomputed.")
    }

    /// The same defect seen from the other side: two entries of one kind is what
    /// the caregiver would actually read as "Reminder not confirmed" twice.
    @Test func eachKindAppearsAtMostOnce() {
        let app = appWithAnOverdueTask()
        defer { removeProbes(from: app) }

        for _ in 0..<5 { app.reassess() }

        let kinds = app.alerts.map(\.kind)
        #expect(kinds.count == Set(kinds).count,
                "the alert list holds a duplicate kind: \(kinds.map(\.rawValue)).")
    }

    /// A settled list stays settled. `raise` and `clear` run in the same pass, so a
    /// branch that clears one kind while another raises it would make the list
    /// flicker between passes.
    @Test func aSettledListIsStableAcrossCalls() {
        let app = appWithAnOverdueTask()
        defer { removeProbes(from: app) }

        app.reassess()
        let first = Set(app.alerts.map(\.kind))

        for _ in 0..<5 { app.reassess() }
        let second = Set(app.alerts.map(\.kind))

        #expect(!first.isEmpty, "the list was empty, so stability across passes proved nothing.")
        #expect(first == second,
                "the set of alert kinds changed between passes, from \(first.map(\.rawValue).sorted()) to \(second.map(\.rawValue).sorted()).")
    }
}
