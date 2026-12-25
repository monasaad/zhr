//
//  ZHR_Watch_App_Watch_AppTests.swift
//  ZHR Watch App Watch AppTests
//
//  The watch's half of the link.
//
//  These test the watch's rules and not `WatchState`, which owns a watch session,
//  a location manager and a notification centre and cannot be constructed
//  honestly in a test. That split is deliberate: it is why the rules were
//  extracted, first into `WatchTaskList` and then into `WatchWire`.
//
//  The rules are not decoration. They mirror decisions the iPhone makes, and a
//  disagreement across that seam is what once told a caregiver that a task was
//  done after the wearer had un-ticked it — a false confirmation, which is the
//  one error that stops someone checking.
//
//  The wire format is the seam itself, and it is the one place in this app where
//  nothing compares the two sides: the watch's builders and the iPhone's decoder
//  are written in different targets, so a field renamed on one side and not the
//  other is not a compile error — it is a position that never reaches the trail.
//  The suites below pin the field names for that reason.
//
//  Swift Testing, matching this target's existing file. The iPhone targets use
//  XCTest; the two coexist, and these are pure value tests with no shared state,
//  so running them in parallel is safe.
//

import Testing
import Foundation
import CoreLocation
@testable import ZHR_Watch_App_Watch_App

// MARK: - Fixtures

/// Fixed dates, so nothing here depends on when the suite runs.
private enum Fixture {

    /// A fixed calendar and time zone. `Calendar.current` would make these tests
    /// pass or fail according to the machine's locale, which is not a property of
    /// the code under test.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    /// Safe to force-unwrap: the components are fixed and valid, so a failure
    /// here would mean the fixture itself is wrong, and should be loud.
    static func at(day: Int, hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour))!
    }

    static func task(_ id: UUID = UUID(),
                     _ title: String = "Take the morning medication",
                     day: Int = 15,
                     hour: Int = 9,
                     done: Bool = false) -> WatchTask {
        WatchTask(id: id, title: title, date: at(day: day, hour: hour), isDone: done)
    }

    /// The "now" every test is written against: the same day the tasks are on,
    /// but before they fall due.
    static let now = at(day: 15, hour: 8)
    static let today = at(day: 15, hour: 9)
}

// MARK: - Adding and updating

@Suite("The watch's copy of a task")
struct WatchTaskListUpsertTests {

    @Test("A task the watch has never seen is added")
    func aNewTaskIsAdded() {
        var list = WatchTaskList()
        list.upsert(Fixture.task())

        #expect(list.tasks.count == 1)
    }

    @Test("A reminder that arrives twice is still one task")
    func aRedeliveryDoesNotDuplicate() {
        let id = UUID()
        var list = WatchTaskList()

        list.upsert(Fixture.task(id))
        list.upsert(Fixture.task(id))

        #expect(list.tasks.count == 1, "a re-delivered reminder became a second task")
    }

    /// The mirror of the defect this area was fixed for.
    ///
    /// A reminder payload always carries `isDone: false`, because the phone is
    /// describing the task and not the wearer's progress on it. So a re-delivery
    /// must not be allowed to un-confirm a task the wearer has already ticked —
    /// otherwise the wrist shows it undone again, and the family is told nothing.
    @Test("A re-delivery cannot un-confirm a task the wearer already ticked")
    func aRedeliveryPreservesAConfirmation() {
        let id = UUID()
        var list = WatchTaskList()

        list.upsert(Fixture.task(id))
        _ = list.toggle(id)
        #expect(list.task(id)?.isDone == true, "the fixture did not reach a confirmed state")

        // Exactly what a second `reminder` message carries.
        list.upsert(Fixture.task(id, done: false))

        #expect(list.task(id)?.isDone == true,
                "a re-delivered reminder un-confirmed a task the wearer had already confirmed")
    }

    /// The caller arms an alarm from the returned copy, so handing back the
    /// payload instead of the stored task would re-arm an alarm for a task that
    /// is already done.
    @Test("An update returns the stored task, not the payload that arrived")
    func upsertReturnsTheStoredCopy() {
        let id = UUID()
        var list = WatchTaskList()

        list.upsert(Fixture.task(id))
        _ = list.toggle(id)

        let stored = list.upsert(Fixture.task(id, done: false))

        #expect(stored.isDone,
                "upsert handed back the incoming copy, so the caller would re-arm an alarm for a done task")
        #expect(stored.needsAlarm(at: Fixture.now) == false)
    }

    @Test("An update refreshes the title and the time")
    func anUpdateRefreshesTheDetails() {
        let id = UUID()
        var list = WatchTaskList()

        list.upsert(Fixture.task(id, "Old title", hour: 9))
        list.upsert(Fixture.task(id, "New title", hour: 11))

        #expect(list.tasks.count == 1)
        #expect(list.task(id)?.title == "New title")
        #expect(list.task(id)?.date == Fixture.at(day: 15, hour: 11))
    }

    @Test("The list is kept in the order the tasks fall due")
    func theListStaysInDateOrder() {
        var list = WatchTaskList()

        list.upsert(Fixture.task(day: 16))
        list.upsert(Fixture.task(day: 14))
        list.upsert(Fixture.task(day: 15))

        let dates = list.tasks.map(\.date)
        #expect(dates == dates.sorted(), "the wrist would show the tasks out of order")
    }

    @Test("A list restored from storage is also put in order")
    func aRestoredListIsOrdered() {
        let unsorted = [Fixture.task(day: 16), Fixture.task(day: 14), Fixture.task(day: 15)]

        let list = WatchTaskList(unsorted)

        let dates = list.tasks.map(\.date)
        #expect(dates == dates.sorted())
    }
}

// MARK: - Confirming on the wrist

@Suite("Confirming a task on the wrist")
struct WatchTaskToggleTests {

    @Test("Ticking a task confirms it")
    func tickingConfirms() {
        let id = UUID()
        var list = WatchTaskList([Fixture.task(id)])

        let toggled = list.toggle(id)

        #expect(toggled?.isDone == true)
        #expect(list.task(id)?.isDone == true)
    }

    /// Un-confirming has to work, and has to travel. The row stays tappable once
    /// ticked, so a mistap is easy to make and easy to undo.
    @Test("Ticking a confirmed task reopens it")
    func tickingAgainReopens() {
        let id = UUID()
        var list = WatchTaskList([Fixture.task(id, done: true)])

        let toggled = list.toggle(id)

        #expect(toggled?.isDone == false)
        #expect(list.task(id)?.isDone == false)
    }

    @Test("Ticking a task the watch does not have does nothing")
    func tickingAnUnknownTaskDoesNothing() {
        let known = UUID()
        var list = WatchTaskList([Fixture.task(known)])

        let toggled = list.toggle(UUID())

        #expect(toggled == nil,
                "an unknown id must not read as 'not done', or the phone would be told about a task that does not exist")
        #expect(list.tasks.count == 1)
        #expect(list.task(known)?.isDone == false, "toggling an unknown id changed a real task")
    }
}

// MARK: - Confirming from the phone

@Suite("A completion decided on the iPhone")
struct WatchTaskApplyDoneTests {

    @Test("The phone can confirm a task")
    func thePhoneCanConfirm() {
        let id = UUID()
        var list = WatchTaskList([Fixture.task(id)])

        let changed = list.applyDone(id, true)

        #expect(changed)
        #expect(list.task(id)?.isDone == true)
    }

    @Test("The phone can reopen a task the wearer had confirmed")
    func thePhoneCanReopen() {
        let id = UUID()
        var list = WatchTaskList([Fixture.task(id, done: true)])

        let changed = list.applyDone(id, false)

        #expect(changed)
        #expect(list.task(id)?.isDone == false)
    }

    /// The caller only arms or cancels an alarm when this reports a change, so a
    /// redundant delivery must not claim to have done something.
    ///
    /// The call is hoisted out of `#expect` on purpose: the macro rewrites its
    /// expression, and a `mutating` call inside it will not compile.
    @Test("Repeating a state reports no change")
    func repeatingAStateReportsNoChange() {
        let id = UUID()
        var list = WatchTaskList([Fixture.task(id)])

        _ = list.applyDone(id, true)
        let repeated = list.applyDone(id, true)

        #expect(repeated == false, "a redundant delivery claimed to have changed the task")
    }

    @Test("A completion for a task the watch does not have reports no change")
    func anUnknownTaskReportsNoChange() {
        var list = WatchTaskList()

        let changed = list.applyDone(UUID(), true)

        #expect(changed == false)
        #expect(list.tasks.isEmpty)
    }
}

// MARK: - Removing

@Suite("Removing a task")
struct WatchTaskRemovalTests {

    @Test("A removed task is gone")
    func removingTakesItOut() {
        let id = UUID()
        var list = WatchTaskList([Fixture.task(id), Fixture.task(day: 16)])

        list.remove(id)

        #expect(list.task(id) == nil)
        #expect(list.tasks.count == 1, "removing one task took another with it")
    }

    /// The phone and the watch can each hear about a deletion first, so a removal
    /// for a task the watch does not have must be harmless rather than an error.
    @Test("Removing a task the watch does not have changes nothing")
    func removingAnUnknownTaskChangesNothing() {
        var list = WatchTaskList([Fixture.task()])

        list.remove(UUID())

        #expect(list.tasks.count == 1)
    }
}

// MARK: - What the wearer sees

@Suite("What the wrist shows")
struct WatchTaskVisibilityTests {

    @Test("Today's tasks are shown")
    func todaysTasksAreShown() {
        let list = WatchTaskList([Fixture.task(day: 15, hour: 9)])

        #expect(list.visible(on: Fixture.now, calendar: Fixture.calendar).count == 1)
    }

    @Test("A task for another day is not shown early")
    func futureTasksAreHidden() {
        let list = WatchTaskList([Fixture.task(day: 16)])

        #expect(list.visible(on: Fixture.now, calendar: Fixture.calendar).isEmpty)
    }

    /// A reminder that quietly disappears is worse than one that repeats.
    @Test("An unconfirmed task from yesterday is still shown")
    func outstandingTasksStayVisible() {
        let list = WatchTaskList([Fixture.task(day: 14, done: false)])

        #expect(list.visible(on: Fixture.now, calendar: Fixture.calendar).count == 1,
                "an unconfirmed task from yesterday vanished, so the family is relying on a reminder the wearer cannot see")
    }

    @Test("A confirmed task from yesterday is not still shown")
    func confirmedOldTasksDropOff() {
        let list = WatchTaskList([Fixture.task(day: 14, done: true)])

        #expect(list.visible(on: Fixture.now, calendar: Fixture.calendar).isEmpty)
    }

    @Test("A confirmed task today stays on the list, so it can be un-ticked")
    func confirmedTasksTodayRemainVisible() {
        let list = WatchTaskList([Fixture.task(day: 15, hour: 9, done: true)])

        #expect(list.visible(on: Fixture.now, calendar: Fixture.calendar).count == 1,
                "a confirmed task vanished from the wrist, so a mistap could not be undone there")
    }
}

// MARK: - Alarms

@Suite("Which tasks get an alarm")
struct WatchTaskAlarmTests {

    @Test("A task still to come is armed")
    func aFutureTaskIsArmed() {
        let task = Fixture.task(day: 15, hour: 9)

        #expect(task.needsAlarm(at: Fixture.now))
    }

    @Test("A confirmed task is not armed")
    func aConfirmedTaskIsNotArmed() {
        let task = Fixture.task(day: 15, hour: 9, done: true)

        #expect(task.needsAlarm(at: Fixture.now) == false,
                "a confirmed task would still alert the wearer")
    }

    /// An alarm set for a moment that has passed fires immediately, which would
    /// tell the wearer to do something that is already overdue.
    @Test("A task whose moment has passed is not armed")
    func aPastTaskIsNotArmed() {
        let task = Fixture.task(day: 14, hour: 9)

        #expect(task.needsAlarm(at: Fixture.now) == false,
                "a past task was armed, so the alarm would fire the moment it was set")
    }

    @Test("A task due this exact moment is not armed")
    func theBoundaryIsNotArmed() {
        let task = Fixture.task(day: 15, hour: 8)

        #expect(task.needsAlarm(at: Fixture.now) == false)
    }
}

// MARK: - Storage shape

@Suite("The watch's stored copy")
struct WatchTaskCodingTests {

    /// The watch persists this across launches, so a change to the shape would
    /// silently lose the wearer's confirmations.
    @Test("A task survives being written and read back")
    func aTaskSurvivesARoundTrip() throws {
        let original = WatchTask(id: UUID(),
                                 title: "Take the morning medication",
                                 date: Fixture.today,
                                 isDone: true)

        let data = try JSONEncoder().encode([original])
        let decoded = try JSONDecoder().decode([WatchTask].self, from: data)

        #expect(decoded == [original])
    }
}

// MARK: - Which readings may be sent

@Suite("A fix the watch is willing to send")
struct WatchFixTests {

    private static let latitude = 24.7136
    private static let longitude = 46.6753

    private func fix(accuracy: Double = 10,
                     latitude: Double = WatchFixTests.latitude,
                     longitude: Double = WatchFixTests.longitude) -> WatchFix? {
        WatchFix(latitude: latitude,
                 longitude: longitude,
                 timestamp: Fixture.today,
                 horizontalAccuracy: accuracy)
    }

    @Test("A real reading is accepted and keeps every part of itself")
    func aRealReadingIsAccepted() throws {
        let accepted = try #require(fix())

        #expect(accepted.latitude == Self.latitude)
        #expect(accepted.longitude == Self.longitude)
        #expect(accepted.timestamp == Fixture.today)
        #expect(accepted.horizontalAccuracy == 10)
    }

    /// CoreLocation reports a *negative* accuracy for a fix it could not place.
    /// It is a failure signal wearing the clothes of a measurement, and sending
    /// it would put a position in the trail that is not where the wearer is.
    @Test("A fix CoreLocation could not place is refused")
    func anUnplaceableFixIsRefused() {
        #expect(fix(accuracy: -1) == nil,
                "a fix that CoreLocation said it could not place was sent anyway")
    }

    @Test("A fix claiming impossible accuracy is refused")
    func aZeroAccuracyFixIsRefused() {
        #expect(fix(accuracy: 0) == nil)
    }

    /// `(0, 0)` is the Gulf of Guinea, and is what an unset coordinate looks
    /// like. Nobody this app is for is there, so it is a null value.
    @Test("The unset coordinate is refused")
    func theOriginIsRefused() {
        #expect(fix(latitude: 0, longitude: 0) == nil)
    }

    /// The rule is about the *pair*, not about a zero on its own. The equator
    /// and the prime meridian are places people live, and a rule that refused
    /// any zero would silently stop reporting for every one of them.
    @Test("A real place on the equator is accepted")
    func aPlaceOnTheEquatorIsAccepted() {
        #expect(fix(latitude: 0) != nil,
                "a fix on the equator was refused as though it were an unset coordinate")
    }

    @Test("An out-of-range latitude is refused")
    func anOutOfRangeLatitudeIsRefused() {
        #expect(fix(latitude: 91) == nil)
    }

    @Test("An out-of-range longitude is refused")
    func anOutOfRangeLongitudeIsRefused() {
        #expect(fix(longitude: 181) == nil)
    }

    /// The trail has to say when a fix was taken, not when it was sent. A cached
    /// fix delivered late is still a real fix, at the moment it was read.
    @Test("A fix read from CoreLocation keeps its own timestamp")
    func aFixKeepsItsOwnTimestamp() throws {
        let taken = Fixture.at(day: 15, hour: 7)
        let location = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: Self.latitude, longitude: Self.longitude),
            altitude: 0,
            horizontalAccuracy: 12,
            verticalAccuracy: 8,
            timestamp: taken
        )

        let accepted = try #require(WatchFix(location))

        #expect(accepted.timestamp == taken,
                "the fix was stamped with the moment it was read rather than the moment it was taken")
    }

    @Test("A reading CoreLocation could not place is refused by the same rule")
    func aLocationIsJudgedByTheSameRule() {
        let location = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: Self.latitude, longitude: Self.longitude),
            altitude: 0,
            horizontalAccuracy: -1,
            verticalAccuracy: -1,
            timestamp: Fixture.today
        )

        #expect(WatchFix(location) == nil)
    }
}

// MARK: - What goes on the wire

@Suite("What the watch puts on the wire")
struct WatchPayloadTests {

    /// Safe to force-unwrap: the values are fixed and valid, so a failure here
    /// would mean the fixture is wrong, and should be loud.
    private static let fix = WatchFix(latitude: 24.7136,
                                      longitude: 46.6753,
                                      timestamp: Date(timeIntervalSince1970: 1_700_000_000),
                                      horizontalAccuracy: 12)!

    /// The iPhone's `WatchEventDecoder` reads these names. Nothing compares the
    /// two sides, so the shape is pinned here: a field renamed on one side only
    /// is not a compile error, it is a position that never reaches the trail.
    @Test("A position carries the fields the iPhone reads, and only those")
    func aPositionCarriesTheExpectedFields() {
        let payload = WatchPayload.location(Self.fix, sequence: 7, battery: 0.62, isCharging: false)

        #expect(payload["evt"] as? String == "location")
        #expect(payload["seq"] as? Int == 7)
        #expect(payload["lat"] as? Double == Self.fix.latitude)
        #expect(payload["lon"] as? Double == Self.fix.longitude)
        #expect(payload["ts"] as? Double == 1_700_000_000)
        #expect(payload["acc"] as? Double == 12)
        #expect(payload.keys.sorted() == ["acc", "battery", "charging", "evt", "lat", "lon", "seq", "ts"],
                "the payload's shape changed, and the iPhone's decoder is written against it")
    }

    /// Stamping a position with the moment of sending would make a late fix look
    /// like a recent one, which is the opposite of what a trail is for.
    @Test("A position is stamped with the fix, not with the send")
    func aPositionIsStampedWithTheFix() {
        let payload = WatchPayload.location(Self.fix, sequence: 1, battery: nil, isCharging: false)

        #expect(payload["ts"] as? Double == Self.fix.timestamp.timeIntervalSince1970)
    }

    /// The one rule the battery guardian rests on. A made-up 100% would hide a
    /// flat battery, which is the failure the guardian exists to catch.
    @Test("An unknown battery level is left out rather than invented")
    func anUnknownBatteryIsLeftOut() {
        let payload = WatchPayload.location(Self.fix, sequence: 1, battery: nil, isCharging: false)

        #expect(payload["battery"] == nil,
                "an unknown battery level was sent as a number, so a flat watch would report a healthy one")
        #expect(payload["charging"] == nil,
                "a charging flag travelled with no level beside it, which is a claim about a battery nobody measured")
        #expect(payload.keys.sorted() == ["acc", "evt", "lat", "lon", "seq", "ts"])
    }

    @Test("A known battery level travels with its charging state")
    func aKnownBatteryTravels() {
        let payload = WatchPayload.location(Self.fix, sequence: 1, battery: 0.35, isCharging: true)

        #expect(payload["battery"] as? Double == 0.35)
        #expect(payload["charging"] as? Bool == true)
    }

    @Test("A wear report says what the iPhone reads")
    func aWearReportSaysWhatIsRead() {
        let payload = WatchPayload.wear(onWrist: true, reason: "The watch came off its charger.")

        #expect(payload["evt"] as? String == "wear")
        #expect(payload["onWrist"] as? Bool == true)
        #expect(payload["reason"] as? String == "The watch came off its charger.")
    }

    /// Nobody wears a watch on its charger, so the charging state *is* the wear
    /// state, inverted. This is the only evidence the watch has about being
    /// worn, and the whole wear assessment on the iPhone is built from it.
    @Test("A charging watch is reported as off the wrist, and an unplugged one as worn")
    func chargingIsTheInverseOfWearing() {
        #expect(WatchPayload.chargingChange(isCharging: true)["onWrist"] as? Bool == false,
                "a watch on its charger was reported as being worn")
        #expect(WatchPayload.chargingChange(isCharging: false)["onWrist"] as? Bool == true,
                "a watch taken off its charger was reported as off the wrist")
    }

    /// The caregiver reads this sentence, so a blank one would be an alert with
    /// no explanation, and the two directions have to be told apart.
    @Test("The reason for a wear change is a sentence, and the two directions differ")
    func theReasonIsReadable() {
        let pluggedIn = WatchPayload.chargingReason(isCharging: true)
        let unplugged = WatchPayload.chargingReason(isCharging: false)

        #expect(!pluggedIn.isEmpty, "the caregiver would be shown an alert whose explanation is a blank line")
        #expect(!unplugged.isEmpty, "the caregiver would be shown an alert whose explanation is a blank line")
        #expect(pluggedIn != unplugged,
                "putting the watch on its charger and taking it off read identically")
    }

    @Test("A confirmation says what the iPhone reads")
    func aConfirmationSaysWhatIsRead() {
        let id = UUID()
        let payload = WatchPayload.reminderDone(id: id, at: Date(timeIntervalSince1970: 1_700_000_000), done: true)

        #expect(payload["evt"] as? String == "reminderDone")
        #expect(payload["id"] as? String == id.uuidString)
        #expect(payload["at"] as? Double == 1_700_000_000)
        #expect(payload["done"] as? Bool == true)
    }

    /// An un-tick has to be representable, and has to be distinguishable from a
    /// confirmation. Sending nothing at all was the defect: the caregiver kept
    /// being told a task was done that the wearer had just reopened.
    @Test("An un-tick carries the flag rather than omitting it")
    func anUntickCarriesTheFlag() {
        let payload = WatchPayload.reminderDone(id: UUID(), at: Fixture.today, done: false)

        #expect(payload.keys.contains("done"),
                "an un-tick omitted the flag, so the iPhone's default read it as a confirmation")
        #expect(payload["done"] as? Bool == false)
    }
}

// MARK: - What arrives from the iPhone

@Suite("A command from the iPhone")
struct WatchCommandTests {

    private static let id = UUID()

    @Test("A request for a position decodes")
    func aLocationRequestDecodes() {
        #expect(WatchCommand(["cmd": "location"]) == .askForLocation)
    }

    @Test("A reminder decodes into a task")
    func aReminderDecodes() throws {
        let command = try #require(WatchCommand([
            "cmd": "reminder",
            "id": Self.id.uuidString,
            "title": "Take the morning medication",
            "date": 1_700_000_000.0
        ]))

        guard case .upsertReminder(let task) = command else {
            Issue.record("expected a reminder, got \(command)")
            return
        }

        #expect(task.id == Self.id)
        #expect(task.title == "Take the morning medication")
        #expect(task.date == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(task.isDone == false, "an arriving reminder claimed to be already done")
    }

    /// The reason the date is not read with a single cast.
    ///
    /// Swift will not read a whole number as a `TimeInterval`, and the wire does
    /// not promise which numeric form arrives — so a reader written against one
    /// form drops the command for any other, silently. On the wrist a dropped
    /// reminder is indistinguishable from a reminder that was never sent.
    @Test("A whole number is not readable as a TimeInterval")
    func aWholeNumberIsNotATimeInterval() {
        let value: Any = 1_700_000_000

        #expect(value as? TimeInterval == nil,
                "if this ever stops holding, the tolerant number reader is no longer load-bearing")
    }

    @Test("A date is read whichever numeric form it arrives in")
    func aDateIsReadInEitherForm() throws {
        func reminder(date: Any) -> WatchCommand? {
            WatchCommand(["cmd": "reminder",
                          "id": Self.id.uuidString,
                          "title": "Take the morning medication",
                          "date": date])
        }

        let asDouble = try #require(reminder(date: 1_700_000_000.0))
        let asInt = try #require(reminder(date: 1_700_000_000))
        let asNumber = try #require(reminder(date: NSNumber(value: 1_700_000_000.0)))

        #expect(asDouble == asInt,
                "a whole-number date was dropped, so the reminder would never reach the wrist")
        #expect(asInt == asNumber)
    }

    /// The two directions have to stay distinguishable, or the phone cannot tell
    /// a confirmation from a reopening.
    @Test("A completion decided on the phone decodes either way")
    func aPhoneCompletionDecodes() throws {
        let confirmed = try #require(WatchCommand([
            "cmd": "setReminderDone", "id": Self.id.uuidString, "done": true
        ]))
        let reopened = try #require(WatchCommand([
            "cmd": "setReminderDone", "id": Self.id.uuidString, "done": false
        ]))

        #expect(confirmed == .setReminderDone(id: Self.id, done: true))
        #expect(reopened == .setReminderDone(id: Self.id, done: false))
        #expect(confirmed != reopened, "reopening a task decoded as confirming it")
    }

    @Test("A removal decodes")
    func aRemovalDecodes() {
        #expect(WatchCommand(["cmd": "removeReminder", "id": Self.id.uuidString]) == .removeReminder(id: Self.id))
    }

    @Test("A greeting decodes")
    func aGreetingDecodes() {
        #expect(WatchCommand(["cmd": "greeting", "name": "Fatimah"]) == .greeting(name: "Fatimah"))
    }

    /// Every alternative to doing nothing is inventing an instruction the
    /// caregiver did not give, so each of these has to be refused rather than
    /// guessed at.
    @Test("A command that cannot be understood does nothing")
    func aMalformedCommandIsRefused() {
        let cases: [(String, [String: Any])] = [
            ("a message with no command at all", [:]),
            ("an unknown command name", ["cmd": "somethingNew"]),
            ("a reminder with no id", ["cmd": "reminder"]),
            ("a reminder whose id is not a UUID",
             ["cmd": "reminder", "id": "not-a-uuid", "title": "t", "date": 0.0]),
            ("a reminder with no title",
             ["cmd": "reminder", "id": Self.id.uuidString, "date": 0.0]),
            ("a reminder whose date is not a number",
             ["cmd": "reminder", "id": Self.id.uuidString, "title": "t", "date": "tomorrow"]),
            ("a completion with no state",
             ["cmd": "setReminderDone", "id": Self.id.uuidString]),
            ("a completion whose state is not a flag",
             ["cmd": "setReminderDone", "id": Self.id.uuidString, "done": "yes"]),
            ("a removal with no id", ["cmd": "removeReminder"]),
            ("a greeting with no name", ["cmd": "greeting"]),
            ("a greeting with an empty name", ["cmd": "greeting", "name": ""])
        ]

        for (label, message) in cases {
            #expect(WatchCommand(message) == nil, "\(label) was decoded anyway: \(message)")
        }
    }
}

// MARK: - How a payload gets there

@Suite("How a payload is delivered")
struct WatchDeliveryTests {

    @Test("A live link with the iPhone app open means send it now")
    func aReachableLinkSendsNow() {
        #expect(WatchDelivery.decide(isActivated: true, isReachable: true) == .immediate)
    }

    /// `isReachable` is only true while the watch app is in the foreground, which
    /// is the exception. The queue is the normal path.
    @Test("A live link with a sleeping iPhone app means queue it")
    func anUnreachableLinkQueues() {
        #expect(WatchDelivery.decide(isActivated: true, isReachable: false) == .queued)
    }

    /// Activation is the gate. A session that is not active has no path at all,
    /// so reachability cannot be believed.
    @Test("An inactive session delivers nothing, reachable or not", arguments: [true, false])
    func anInactiveSessionDeliversNothing(isReachable: Bool) {
        #expect(WatchDelivery.decide(isActivated: false, isReachable: isReachable) == .undeliverable,
                "a payload was queued onto a session that was not active, so it would be lost quietly")
    }

    /// The reachability check and the send are not atomic — the link can drop
    /// between them. Losing a position because it was sent at the wrong moment is
    /// the failure the trail cannot afford.
    @Test("A failed instant send falls through to the queue")
    func aFailedSendFallsThrough() {
        #expect(WatchDelivery.immediate.fallback == .queued,
                "a failed instant send was dropped instead of queued")
    }

    @Test("There is nowhere to fall through to once queued")
    func theQueueHasNoFallback() {
        #expect(WatchDelivery.queued.fallback == .undeliverable)
        #expect(WatchDelivery.undeliverable.fallback == .undeliverable)
    }

    @Test("The queue admits transfers up to its bound and no further")
    func theQueueIsBounded() {
        #expect(WatchDelivery.canQueue(outstanding: 0))
        #expect(WatchDelivery.canQueue(outstanding: WatchDelivery.queueLimit - 1))
        #expect(WatchDelivery.canQueue(outstanding: WatchDelivery.queueLimit) == false,
                "the queue admitted more transfers than its bound, so it can grow without limit")
    }
}
