//
//  AppState.swift
//  ZHR
//
//  The single place the caregiver app keeps its state.
//
//  Responsibilities are deliberately narrow: hold the current picture, persist
//  what must survive a relaunch, and decide when to warn. Anything platform
//  specific lives in its own type (`WatchSession`, `HealthReader`,
//  `NotificationService`, `ReportBuilder`).
//

import Foundation
import Combine
import CoreLocation

@MainActor
final class AppState: ObservableObject {

    // MARK: - Identity

    @Published private(set) var patientName: String
    @Published private(set) var hasOnboarded: Bool

    // MARK: - Watch link

    @Published private(set) var link: WatchLink = .unavailable
    @Published private(set) var history = LocationHistory()
    @Published private(set) var forecast: BatteryForecast?
    @Published private(set) var wear: WearAssessment = .unknown

    // MARK: - Health

    @Published private(set) var health: HealthSnapshot = .empty
    @Published private(set) var isRefreshingHealth = false
    /// HealthKit is present and its permission sheet has been answered. It does
    /// not mean access was *granted* — HealthKit deliberately never reveals a
    /// read decision — so this says "asked", not "allowed".
    @Published private(set) var healthPermissionGranted = false
    /// HealthKit is present and has never been asked, so offering to ask is
    /// still meaningful. False when HealthKit is unavailable, which is why it is
    /// not simply the negation of `healthPermissionGranted`.
    @Published private(set) var healthAccessNeedsRequest = false
    @Published private(set) var alertsAuthorized = false

    // MARK: - Reminders

    @Published private(set) var reminders: [Reminder] = []
    @Published var selectedDate: Date

    // MARK: - Care circle

    @Published private(set) var caregivers: [Caregiver] = []
    @Published private(set) var alerts: [CareAlert] = []

    // MARK: - Safe zones

    @Published private(set) var safeZones: [SafeZone] = []

    /// What the zones last established. `unknown` until a trustworthy fix has
    /// been seen, and it never raises or clears an alert on its own.
    @Published private(set) var zoneVerdict: SafeZoneGuard.Verdict = .unknown

    /// Set briefly after an action so the UI can confirm what happened.
    @Published var actionNote: String?

    // MARK: - Collaborators

    private let watch = WatchSession()
    private let notifications: NotificationService?
    private let healthReader = HealthReader()
    private var battery = BatteryGuardian()
    private let wearDetector = WearDetector()
    private var zoneGuard = SafeZoneGuard()

    // MARK: - Init

    // Unit tests can exercise alerts without scheduling real notifications.
    convenience init() { self.init(notifications: NotificationService()) }

    init(notifications: NotificationService?) {
        self.notifications = notifications
        patientName = Store.string(.patientName) ?? ""
        hasOnboarded = Store.bool(.didOnboard)
        selectedDate = Calendar.current.startOfDay(for: Date())

        if let saved = FileStore.load([LocationSample].self, from: .trail) {
            for sample in saved { history.add(sample) }
            history.adopt(sequence: Store.int(.lastSequence))
        }
        if let saved = FileStore.load([BatterySample].self, from: .battery) {
            for sample in saved {
                battery.record(level: sample.level, isCharging: sample.isCharging, at: sample.timestamp)
            }
        }
        reminders = Store.value([Reminder].self, .reminders) ?? []
        caregivers = Store.value([Caregiver].self, .caregivers) ?? []
        safeZones = Store.value([SafeZone].self, .safeZones) ?? []
        alerts = FileStore.load([CareAlert].self, from: .alerts) ?? []

        // Replay the stored trail so a relaunch restores the verdict those fixes
        // already established. Feeding only the newest fix would throw away the
        // run it belongs to and report `unknown` for a patient who has been
        // outside for hours. The guard is pure and cheap, so replaying the whole
        // 24-hour trail costs nothing measurable.
        for sample in history.samples {
            zoneVerdict = zoneGuard.assess(sample, zones: safeZones)
        }

        // Evaluate the alerts here as well as on new data. Without this the
        // screens show the state they were restored to — a flat battery, a
        // position hours old, a patient outside every safe zone — while the alert
        // list stays empty until the Health tab is opened or a fix arrives. That
        // disagreement is worst for the safe zones, where the whole point is to
        // be told without having to go looking.
        reassess()

        wireWatch()
        watch.activate()
    }

    // MARK: - Onboarding and identity

    func completeOnboarding() {
        Store.set(true, .didOnboard)
        hasOnboarded = true
    }

    /// Trims the name so a run of spaces can never be stored as the patient's name.
    func setPatientName(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Store.set(trimmed, .patientName)
        patientName = trimmed
        watch.sendGreeting(trimmed)
    }

    // MARK: - Watch link

    private func wireWatch() {
        watch.onLinkChange = { [weak self] link in
            self?.link = link
        }

        watch.onLocation = { [weak self] sample in
            self?.ingest(sample)
        }

        watch.onReminderCompleted = { [weak self] id, date, done in
            self?.setCompleted(id, at: date, done: done, fromWatch: true)
        }

        watch.onWearReport = { [weak self] onWrist, reason in
            guard let self else { return }
            // The watch's own reading is more direct than anything we can infer,
            // so it takes precedence when it says the watch is off the wrist.
            if !onWrist {
                self.wear = WearAssessment(state: .likelyOff,
                                           reason: reason,
                                           lastHeartRate: self.health.heartRateRecordedAt)
            }
        }
    }

    /// Asks the watch for a fresh position.
    ///
    /// Always available: if the watch app is asleep the request is queued and
    /// delivered when it next runs. Gating this on reachability — as the
    /// previous build did — disabled the app's main action in its normal state.
    func refreshLocation() {
        watch.requestLocation()
        note("Location requested. The watch will answer as soon as it can.")
    }

    private func ingest(_ sample: LocationSample) {
        guard history.add(sample) else { return }   // duplicate or out of order

        Store.set(history.lastSequence, .lastSequence)
        FileStore.save(history.samples, to: .trail)

        if let level = sample.batteryLevel {
            battery.record(level: level,
                           isCharging: sample.isCharging ?? false,
                           at: sample.timestamp)
            FileStore.save(battery.samples, to: .battery)
            forecast = battery.forecast()
        }

        // Every accepted fix is tested against the zones. Done here rather than
        // in `reassess` because the guard needs the fix itself, not the clock.
        zoneVerdict = zoneGuard.assess(sample, zones: safeZones)

        reassess()
    }

    /// Recomputes everything that depends on the passage of time rather than on
    /// a new event. Cheap — no sensors, no network — so the UI stays honest even
    /// when nothing has arrived for hours.
    func reassess(now: Date = Date()) {
        // The watch's charging flag is decisive but only while it is current:
        // a report from this morning says nothing about where the watch is now,
        // and treating it as live would pin the assessment to a stale answer.
        let charging: Bool? = history.latest.flatMap { sample in
            now.timeIntervalSince(sample.timestamp) < Self.chargingSignalLifetime
                ? sample.isCharging
                : nil
        }

        wear = wearDetector.assess(lastHeartRate: health.heartRateRecordedAt,
                                   lastChargingState: charging,
                                   lastStepSample: health.stepsRecordedAt,
                                   now: now)
        forecast = battery.forecast(now: now)
        evaluateAlerts(now: now)
    }

    /// How long a charging reading stays meaningful. Long enough to survive a
    /// quiet afternoon, short enough that a stale flag cannot mask a real gap.
    private static let chargingSignalLifetime: TimeInterval = 30 * 60

    // MARK: - Health

    /// Records what is known about Health access without asking for anything.
    /// Cheap — one status call, no queries — so it is safe to run at launch.
    ///
    /// Where HealthKit is unavailable there is nothing to ask for and nothing to
    /// read, so both flags keep their defaults and the screen shows "No reading"
    /// rather than offering a button that cannot work.
    func refreshHealthAccessStatus() async {
        guard healthReader.isAvailable else { return }
        let answered = await healthReader.accessHasBeenAnswered()
        healthAccessNeedsRequest = !answered
        healthPermissionGranted = answered
    }

    /// Reads HealthKit on the iPhone. The watch writes its measurements into the
    /// same store, so there is nothing to fetch over WatchConnectivity.
    ///
    /// This never asks for access, and that is deliberate. Onboarding explains
    /// both permissions and offers them, promising that nothing will interrupt
    /// the caregiver later; a sheet raised merely for opening this tab would
    /// break that promise, and it would cover the screen's own explanation of
    /// what the readings are for. So reading and asking are separate calls, and
    /// only the button asks.
    func loadHealth() async {
        guard !isRefreshingHealth else { return }
        isRefreshingHealth = true
        defer { isRefreshingHealth = false }

        await refreshHealthAccessStatus()
        guard healthPermissionGranted else { return }

        health = await healthReader.snapshot()
        reassess()
    }

    /// Asks HealthKit for access, then reads. The only path that raises the
    /// permission sheet, so the only path a caregiver can decline.
    func requestHealthAccess() async {
        guard !isRefreshingHealth else { return }
        isRefreshingHealth = true
        defer { isRefreshingHealth = false }

        healthPermissionGranted = await healthReader.requestAuthorization()
        healthAccessNeedsRequest = false
        guard healthPermissionGranted else { return }

        health = await healthReader.snapshot()
        reassess()
    }

    // MARK: - Battery

    /// The raw battery readings, for the drain chart. Read-only: the guardian
    /// owns the samples and this only exposes them for display.
    var batterySamples: [BatterySample] { battery.samples }

    // MARK: - Notifications

    /// Reads the current permission so Settings can show the truth on open.
    func refreshNotificationStatus() async {
        alertsAuthorized = await notifications?.refreshAuthorization() ?? false
    }

    func enableNotifications() async {
        await notifications?.requestAuthorization()
        alertsAuthorized = notifications?.isAuthorized ?? false
        note(alertsAuthorized
             ? "Alerts are on."
             : "Alerts are off. You can turn them on in the Settings app.")
    }

    // MARK: - Reminders

    func reminders(on date: Date) -> [Reminder] {
        reminders
            .filter { Calendar.current.isDate($0.date, inSameDayAs: date) }
            .sorted { $0.date < $1.date }
    }

    /// Tasks that are due in the future and not yet confirmed. Drives the tab badge.
    var pendingReminderCount: Int {
        let now = Date()
        return reminders.filter { !$0.isCompleted && $0.date > now }.count
    }

    func addReminder(title: String, date: Date) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let reminder = Reminder(title: trimmed, date: date)
        reminders.append(reminder)
        reminders.sort { $0.date < $1.date }
        persistReminders()

        notifications?.schedule(reminder, patientName: patientName)
        watch.push(reminder)

        // Show the day the reminder belongs to, so the new task is visible.
        selectedDate = Calendar.current.startOfDay(for: date)
        note("Added for \(Fmt.dayAndTime(date)).")
    }

    /// Reopens a task the caregiver had ticked, or confirms one they had not.
    func toggleReminder(_ id: UUID) {
        guard let reminder = reminders.first(where: { $0.id == id }) else { return }
        setCompleted(id, at: Date(), done: !reminder.isCompleted, fromWatch: false)
    }

    func deleteReminder(_ id: UUID) {
        notifications?.cancel(id)
        watch.remove(id)
        reminders.removeAll { $0.id == id }
        persistReminders()
        reassess()
    }

    /// Applies a completion state to a task, whichever side of the link it came
    /// from.
    ///
    /// One function rather than two, because the two directions have to agree. A
    /// confirmation that could be made but never taken back would leave the
    /// caregiver told a task was done that the wearer had just un-ticked — the
    /// one error that stops someone checking, in the one app where that matters
    /// most.
    ///
    /// `fromWatch` is what stops an echo: when the wrist reports a change, the
    /// phone must not send the same change straight back at it.
    private func setCompleted(_ id: UUID, at date: Date, done: Bool, fromWatch: Bool) {
        guard let index = reminders.firstIndex(where: { $0.id == id }) else { return }
        guard reminders[index].isCompleted != done else { return }

        reminders[index].isCompleted = done
        reminders[index].completedAt = done ? date : nil
        persistReminders()

        if done {
            notifications?.cancel(id)
        } else {
            notifications?.schedule(reminders[index], patientName: patientName)
        }

        if !fromWatch {
            watch.setDone(id, isDone: done)
        }

        // Re-decide rather than clearing one alert by hand. With two overdue
        // tasks, confirming one must not silence the alert for the other — and
        // hand-clearing cannot notice when un-ticking makes a task overdue again.
        reassess()
    }

    private func persistReminders() {
        Store.set(reminders, .reminders)
    }

    // MARK: - Care circle

    func addCaregiver(name: String, relation: String, phone: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }

        let isFirst = caregivers.isEmpty
        caregivers.append(Caregiver(name: name,
                                    relation: relation.trimmingCharacters(in: .whitespacesAndNewlines),
                                    phone: phone.trimmingCharacters(in: .whitespacesAndNewlines),
                                    isPrimary: isFirst))
        Store.set(caregivers, .caregivers)
    }

    func deleteCaregiver(_ id: UUID) {
        caregivers.removeAll { $0.id == id }
        if !caregivers.contains(where: \.isPrimary), let first = caregivers.first,
           let index = caregivers.firstIndex(where: { $0.id == first.id }) {
            caregivers[index].isPrimary = true
        }
        Store.set(caregivers, .caregivers)
    }

    func makePrimary(_ id: UUID) {
        for index in caregivers.indices {
            caregivers[index].isPrimary = caregivers[index].id == id
        }
        Store.set(caregivers, .caregivers)
    }

    // MARK: - Safe zones

    /// Adds a zone and forgets the current run: the set of zones just changed,
    /// so evidence gathered against the old set does not apply to the new one.
    func addSafeZone(name: String, centre: GeoPoint, radiusMeters: Double) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, centre.isValid, radiusMeters > 0 else { return }

        safeZones.append(SafeZone(name: name, centre: centre, radiusMeters: radiusMeters))
        persistSafeZones()
        note("Safe zone \"\(name)\" added.")
    }

    func deleteSafeZone(_ id: UUID) {
        guard let zone = safeZones.first(where: { $0.id == id }) else { return }
        safeZones.removeAll { $0.id == id }
        persistSafeZones()
        note("Safe zone \"\(zone.name)\" removed.")
    }

    private func persistSafeZones() {
        Store.set(safeZones, .safeZones)
        zoneGuard.forget()
        zoneVerdict = .unknown
        // The old alert was reached from the old zones, so it is no longer a
        // statement about the current ones. The next fix re-decides.
        clear(.geofenceExit)
    }

    /// A hand-off message the caregiver can send to the rest of the family.
    /// Escalation is a share sheet in this version because there is no server;
    /// see `CareCircleView` for the CloudKit path that makes it automatic.
    func handoffMessage() -> String {
        var lines: [String] = []
        let who = patientName.isEmpty ? "Our family member" : patientName
        lines.append("ZHR update — \(who)")

        if let latest = history.latest {
            lines.append("Last position: \(String(format: "%.5f, %.5f", latest.point.latitude, latest.point.longitude))")
            lines.append("Recorded: \(Fmt.dayAndTime(latest.timestamp)) (\(Fmt.ago(latest.timestamp)))")
        } else {
            lines.append("No position has been recorded yet.")
        }

        if let forecast {
            lines.append("Watch battery: \(Fmt.percent(forecast.level))"
                         + (forecast.hoursRemaining.map { ", about \(Fmt.duration(hours: $0)) left" } ?? ""))
        }

        lines.append("Watch worn: \(wear.state == .worn ? "yes" : wear.state == .likelyOff ? "probably not" : "unknown")")

        // Only stated once a trustworthy fix has decided it — "inside" would be
        // an invented reassurance if no usable fix has arrived.
        if !safeZones.isEmpty, zoneVerdict != .unknown {
            lines.append("Safe zone: \(zoneVerdict == .outside ? "outside" : "inside")")
        }

        let due = reminders.filter { !$0.isCompleted && $0.date < Date() }
        if !due.isEmpty {
            lines.append("Not confirmed: " + due.prefix(5).map(\.title).joined(separator: ", "))
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Alerts

    private func note(_ message: String) {
        actionNote = message
    }

    func clearNote() {
        actionNote = nil
    }

    private func raise(_ kind: CareAlert.Kind, message: String) {
        if let index = alerts.firstIndex(where: { $0.kind == kind }) {
            guard alerts[index].message != message else { return }
            alerts[index].message = message
            alerts[index].date = Date()
        } else {
            alerts.insert(CareAlert(kind: kind, date: Date(), message: message), at: 0)
        }

        alerts = Array(alerts.prefix(50))
        FileStore.save(alerts, to: .alerts)

        let alert = CareAlert(kind: kind, date: Date(), message: message)
        notifications?.post(alert)
    }

    private func clear(_ kind: CareAlert.Kind) {
        guard alerts.contains(where: { $0.kind == kind }) else { return }
        alerts.removeAll { $0.kind == kind }
        FileStore.save(alerts, to: .alerts)
        notifications?.clear(kind)
    }

    private func evaluateAlerts(now: Date) {

        // Battery — warn while there is still time to reach a charger.
        if let forecast, !forecast.isCharging {
            if let hours = forecast.hoursRemaining, hours <= BatteryGuardian.warningHours {
                raise(.batteryLow,
                      message: "About \(Fmt.duration(hours: hours)) of watch battery left. "
                             + "Charge it when you can.")
            } else {
                clear(.batteryLow)
            }
        } else {
            clear(.batteryLow)
        }

        // Wear — the watch has to be on a wrist to be useful.
        if wear.state == .likelyOff {
            raise(.watchOff, message: wear.reason)
        } else if wear.state == .worn {
            clear(.watchOff)
        }

        // Safe zones — the one alert a family acts on immediately, so it is only
        // raised on a sustained, trustworthy exit. See `SafeZoneGuard` for why a
        // single fix is never enough. An `unknown` verdict deliberately leaves
        // any existing alert alone rather than clearing it on no evidence.
        if zoneVerdict == .outside, let latest = history.latest,
           let zone = SafeZoneGuard.nearest(to: latest.point, in: safeZones) {
            let since = zoneGuard.outsideSince.map { " since \(Fmt.time($0))" } ?? ""
            raise(.geofenceExit, message: "Outside \"\(zone.name)\"\(since).")
        } else if zoneVerdict == .inside {
            clear(.geofenceExit)
        }

        // Staleness — a green "connected" badge on six-hour-old data is a lie.
        if let latest = history.latest {
            let age = now.timeIntervalSince(latest.timestamp)
            if age > 2 * 3600 {
                raise(.staleLocation,
                      message: "The last position is \(Fmt.duration(hours: age / 3600)) old.")
            } else {
                clear(.staleLocation)
            }
        }

        // Reminders past due and unconfirmed.
        let overdue = reminders.filter { !$0.isCompleted && $0.date < now }
        if let worst = overdue.first {
            raise(.reminderMissed,
                  message: overdue.count == 1
                      ? "\"\(worst.title)\" was due \(Fmt.ago(worst.date))."
                      : "\(overdue.count) care tasks are unconfirmed, the oldest from \(Fmt.ago(worst.date)).")
        } else {
            clear(.reminderMissed)
        }
    }

    // MARK: - Stored history

    /// Forgets the recorded trail and battery history.
    ///
    /// Reminders and the care circle are left alone — those are things the
    /// caregiver wrote, not observations the app collected. The sequence
    /// watermark is carried across so a queued sample from before the reset
    /// cannot come back as if it were new.
    func clearRecordedHistory() {
        let watermark = history.lastSequence
        history = LocationHistory()
        history.adopt(sequence: watermark)
        battery = BatteryGuardian()

        FileStore.remove(.trail)
        FileStore.remove(.battery)

        reassess()
        note("Recorded history cleared.")
    }

    // MARK: - Report

    func makeReportPDF() -> Data {
        let now = Date()
        return ReportBuilder.makePDF(
            .init(patientName: patientName,
                  period: DateInterval(start: now.addingTimeInterval(-24 * 3600), end: now),
                  health: health,
                  trail: history.samples,
                  reminders: reminders,
                  alerts: alerts,
                  battery: forecast,
                  wear: wear)
        )
    }
}
