//
//  ZHRWatchApp.swift
//  ZHR Watch App
//
//  The watch side of the link.
//
//  The watch has exactly one job the iPhone cannot do: it is the thing on the
//  wrist, so it is the thing that can report position, battery and charging
//  state first-hand. Everything derived from those — the trail, the battery
//  forecast, the wear assessment — is computed on the iPhone, so none of it is
//  duplicated here.
//
//  Three rules shape the watch's behaviour:
//
//  1. Nothing is fabricated. The previous build sent hardcoded vitals
//     (5000 steps, 72 bpm, 7.5 h sleep, 98% SpO2) and reported 100% battery
//     whenever the real level was unknown. A care app that invents numbers is
//     worse than one that shows nothing, so a value that is not known is left
//     out of the payload entirely.
//
//  2. Reports are event-driven. There is no heartbeat timer: a message every
//     30 seconds saying "still here" costs battery and tells the caregiver
//     nothing they cannot already read from the timestamp on the last fix.
//
//  3. Delivery is safe to retry. Every position carries a monotonic sequence
//     number, persisted across launches, so an instant message and a queued
//     background transfer arriving out of order cannot corrupt the trail.
//
//  This file holds the part of that which needs a device: a watch session, a
//  location manager, a notification centre. The rules themselves — which
//  readings may be sent, what a payload looks like, what a command means, and
//  how a payload is delivered — are values in `WatchWire.swift`, where they can
//  be tested. What remains here is the wiring.
//

import SwiftUI
import Combine
import WatchConnectivity
import CoreLocation
import UserNotifications
import WatchKit

@main
struct ZHRWatchApp: App {

    @StateObject private var state = WatchState()

    var body: some Scene {
        WindowGroup {
            WatchMainView()
                .environmentObject(state)
        }
    }
}

// MARK: - Link state

enum WatchLinkState {
    case starting
    case linked
    case noiPhone

    var title: String {
        switch self {
        case .starting: return "Connecting"
        case .linked:   return "Linked"
        case .noiPhone: return "No iPhone"
        }
    }

    var icon: String {
        switch self {
        case .starting: return "ellipsis.circle"
        case .linked:   return "iphone.radiowaves.left.and.right"
        case .noiPhone: return "iphone.slash"
        }
    }
}

// MARK: - State

@MainActor
final class WatchState: NSObject, ObservableObject {

    // MARK: Published

    @Published private(set) var patientName = ""
    @Published private var list = WatchTaskList()
    @Published private(set) var link: WatchLinkState = .starting
    @Published private(set) var lastSentAt: Date?
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    @Published private(set) var battery: Double?
    @Published private(set) var isCharging = false
    @Published var note: String?

    /// The tasks the wearer should see. The rule lives in `WatchTaskList` so it
    /// can be tested; this is only the view's way in.
    var visibleTasks: [WatchTask] { list.visible() }

    // MARK: Collaborators

    private let locationManager = CLLocationManager()
    private let defaults = UserDefaults.standard

    /// Held as `AnyObject` because `CLBackgroundActivitySession` is watchOS 10
    /// and later, and this type also has to exist on watchOS 9.
    private var backgroundActivity: AnyObject?

    private var sequence = 0
    private var isTracking = false
    private var didRequestAuthorization = false
    private var didRequestNotifications = false
    private var lastReportedCharging: Bool?

    private static let tasksKey = "watch.tasks"
    private static let sequenceKey = "watch.sequence"
    private static let nameKey = "watch.patientName"

    // MARK: Lifecycle

    override init() {
        super.init()

        sequence = defaults.integer(forKey: Self.sequenceKey)
        patientName = defaults.string(forKey: Self.nameKey) ?? ""
        loadTasks()

        locationManager.delegate = self
        // Ten metres is street-level for finding someone, and costs a fraction
        // of the battery that `kCLLocationAccuracyBest` does. On a watch that
        // has to last a day, that trade is the whole point.
        locationManager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        locationManager.distanceFilter = 100
        locationManager.allowsBackgroundLocationUpdates = true

        if WCSession.isSupported() {
            let session = WCSession.default
            session.delegate = self
            session.activate()
        } else {
            link = .noiPhone
        }

        refreshBattery()
    }

    /// Called when the app appears and every time it becomes active.
    /// Idempotent, so it is safe to call from both.
    func resume() {
        requestAuthorizationIfNeeded()
        requestNotificationAuthorizationIfNeeded()
        startTracking()
        refreshBattery()
        updateLink()
    }

    var needsLocationPermission: Bool {
        authorization == .notDetermined
    }

    var isLocationDenied: Bool {
        authorization == .denied || authorization == .restricted
    }

    // MARK: Location

    private func requestAuthorizationIfNeeded() {
        guard !didRequestAuthorization else { return }
        didRequestAuthorization = true
        if locationManager.authorizationStatus == .notDetermined {
            locationManager.requestAlwaysAuthorization()
        }
    }

    /// The watch alerts on a care task so the wearer does not have to be near
    /// the iPhone. Asked once, on first run.
    private func requestNotificationAuthorizationIfNeeded() {
        guard !didRequestNotifications else { return }
        didRequestNotifications = true
        Task {
            _ = try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])
        }
    }

    private func startTracking() {
        let status = locationManager.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }

        // On watchOS 10 and later a background activity session is what tells
        // the system the tracking is deliberate. On watchOS 9 the `location`
        // background mode alone carries it.
        if #available(watchOS 10.0, *), backgroundActivity == nil {
            backgroundActivity = CLBackgroundActivitySession()
        }

        guard !isTracking else { return }
        isTracking = true
        locationManager.startUpdatingLocation()
    }

    /// Asks for a single fresh fix. The caregiver's "Ask the watch" button lands
    /// here, and so does the wearer's own "Send my location" button.
    func sendLocationNow() {
        let status = locationManager.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else {
            requestAuthorizationIfNeeded()
            note = "Waiting for location permission."
            return
        }

        startTracking()
        locationManager.requestLocation()
        note = "Sending your position…"
    }

    /// Sends a fix that has already been judged worth sending.
    ///
    /// The parameter is a `WatchFix` rather than a `CLLocation` on purpose: this
    /// cannot be handed a reading that is not a real position, so the rule about
    /// which readings are trustworthy is enforced by the type rather than by a
    /// `guard` here that a later edit could remove.
    private func report(_ fix: WatchFix) {
        sequence += 1
        defaults.set(sequence, forKey: Self.sequenceKey)

        refreshBattery()
        send(WatchPayload.location(fix,
                                   sequence: sequence,
                                   battery: battery,
                                   isCharging: isCharging))
        lastSentAt = Date()
    }

    // MARK: Battery

    private func refreshBattery() {
        let device = WKInterfaceDevice.current()
        device.isBatteryMonitoringEnabled = true
        battery = device.batteryLevel >= 0 ? Double(device.batteryLevel) : nil
        isCharging = device.batteryState == .charging || device.batteryState == .full
        reportChargingChangeIfNeeded()
    }

    /// Charging state is the watch's one piece of first-hand evidence about
    /// whether it is being worn — nobody wears a watch on its charger. It is
    /// sent when it *changes*, which is a real event, rather than on a timer.
    private func reportChargingChangeIfNeeded() {
        defer { lastReportedCharging = isCharging }
        guard let previous = lastReportedCharging, previous != isCharging else { return }

        send(WatchPayload.chargingChange(isCharging: isCharging))
    }

    // MARK: Tasks

    /// Toggles a task and tells the phone either way.
    ///
    /// Un-confirming has to travel too. The row stays tappable once ticked, so a
    /// mistap is easy to make and easy to undo — and if only the confirmation
    /// were sent, the caregiver would keep being told a task was done that the
    /// wearer has just un-ticked. A false confirmation is the one error that
    /// stops someone checking.
    func markDone(_ id: UUID) {
        guard let task = list.toggle(id) else { return }
        saveTasks()

        if task.isDone {
            UNUserNotificationCenter.current()
                .removePendingNotificationRequests(withIdentifiers: [id.uuidString])
            WKInterfaceDevice.current().play(.success)
            note = "Confirmed."
        } else {
            // Re-arm the alert that ticking the box cancelled, so a task the
            // wearer has un-ticked still reminds them.
            schedule(task)
            WKInterfaceDevice.current().play(.click)
            note = "Not done."
        }

        send(WatchPayload.reminderDone(id: id, at: Date(), done: task.isDone))
    }

    /// Applies a completion state decided on the phone.
    ///
    /// This is the caregiver reopening a task they had ticked, or confirming one
    /// from the phone rather than the wrist. It is deliberately a separate
    /// command from `reminder` so it can never race a wrist confirmation:
    /// `reminder` preserves `isDone`, this one sets it on purpose.
    private func applyDone(_ id: UUID, _ done: Bool) {
        guard list.applyDone(id, done) else { return }
        saveTasks()

        if done {
            UNUserNotificationCenter.current()
                .removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        } else if let task = list.task(id) {
            schedule(task)
        }
    }

    private func remove(_ id: UUID) {
        list.remove(id)
        saveTasks()
        // Cancelled whether or not the task was still in the list: a notification
        // should not outlive the task it is for, and cancelling one that does not
        // exist costs nothing.
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [id.uuidString])
    }

    private func loadTasks() {
        guard let data = defaults.data(forKey: Self.tasksKey),
              let decoded = try? JSONDecoder().decode([WatchTask].self, from: data)
        else { return }
        list = WatchTaskList(decoded)
    }

    private func saveTasks() {
        guard let data = try? JSONEncoder().encode(list.tasks) else { return }
        defaults.set(data, forKey: Self.tasksKey)
    }

    private func schedule(_ task: WatchTask) {
        guard task.needsAlarm() else { return }

        let content = UNMutableNotificationContent()
        content.title = patientName.isEmpty ? "Reminder" : "Reminder for \(patientName)"
        content.body = task.title
        content.sound = .default

        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: task.date
        )
        let request = UNNotificationRequest(
            identifier: task.id.uuidString,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        )
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: Sending

    private func send(_ payload: [String: Any]) {
        let session = WCSession.default
        Self.deliver(payload,
                     via: WatchDelivery.decide(isActivated: session.activationState == .activated,
                                               isReachable: session.isReachable))
    }

    /// Carries out a delivery decision.
    ///
    /// The decision itself is a value in `WatchWire.swift` so it can be tested;
    /// this is only the part that has to touch a real session.
    private nonisolated static func deliver(_ payload: [String: Any], via delivery: WatchDelivery) {
        let session = WCSession.default

        switch delivery {
        case .immediate:
            session.sendMessage(payload, replyHandler: nil) { _ in
                // The reachability check and the send are not atomic, so a
                // failed instant send falls through to the queue rather than
                // being dropped.
                deliver(payload, via: delivery.fallback)
            }

        case .queued:
            // `transferUserInfo` is FIFO and survives the app being suspended,
            // which is the normal state of a watch app. The queue is bounded, so
            // it is checked before anything is added to it.
            guard session.activationState == .activated,
                  WatchDelivery.canQueue(outstanding: session.outstandingUserInfoTransfers.count)
            else { return }
            session.transferUserInfo(payload)

        case .undeliverable:
            break
        }
    }

    private func updateLink() {
        guard WCSession.isSupported() else {
            link = .noiPhone
            return
        }
        switch WCSession.default.activationState {
        case .activated: link = .linked
        case .inactive:  link = .starting
        default:         link = .noiPhone
        }
    }

    // MARK: Receiving

    /// Acts on a command from the iPhone.
    ///
    /// The decoding is a value in `WatchWire.swift` so that "an unknown or
    /// malformed command does nothing" can be tested rather than asserted. What
    /// is left here is only what needs this object's own state.
    private func handle(_ message: [String: Any]) {
        guard let command = WatchCommand(message) else { return }

        switch command {

        case .askForLocation:
            sendLocationNow()

        case .upsertReminder(let task):
            // Schedule from what was stored, not from what arrived: the stored
            // copy carries any confirmation the wearer has already made.
            let stored = list.upsert(task)
            saveTasks()
            schedule(stored)

        case .setReminderDone(let id, let done):
            applyDone(id, done)

        case .removeReminder(let id):
            remove(id)

        case .greeting(let name):
            patientName = name
            defaults.set(name, forKey: Self.nameKey)
        }
    }
}

// MARK: - CLLocationManagerDelegate

extension WatchState: CLLocationManagerDelegate {

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            switch status {
            case .authorizedAlways, .authorizedWhenInUse:
                self.startTracking()
            default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager,
                                     didUpdateLocations locations: [CLLocation]) {
        // CoreLocation reports a *negative* horizontal accuracy for a fix it
        // could not place, and `CLLocationCoordinate2DIsValid` catches the
        // out-of-range values. Sending either would put a position in the trail
        // that is not where the wearer is — and the safe-zone check would read a
        // stray fix as having left home. The guard on the iPhone rejects
        // untrustworthy fixes too, but a wrong position should not be sent at all.
        //
        // The rule itself lives in `WatchFix`, so it is stated once and is
        // covered by a test rather than only by this comment.
        guard let location = locations.last, let fix = WatchFix(location) else { return }

        Task { @MainActor in self.report(fix) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            // A transient failure is expected and the system retries on its own,
            // so only a permission problem is worth telling the wearer about.
            if let clError = error as? CLError, clError.code == .denied {
                self.note = "Location is off. Turn it on in Settings."
            }
        }
    }
}

// MARK: - WCSessionDelegate

extension WatchState: WCSessionDelegate {

    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        Task { @MainActor in self.updateLink() }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.updateLink() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in self.handle(message) }
    }

    nonisolated func session(_ session: WCSession,
                             didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor in self.handle(userInfo) }
    }
}

// MARK: - Availability shims

extension View {

    /// `onChange(of:perform:)` is deprecated from watchOS 10, and its
    /// two-parameter replacement does not exist before it. The split lives here
    /// once so no call site has to carry it.
    @ViewBuilder
    func onValueChange<V: Equatable>(of value: V,
                                     perform action: @escaping (V) -> Void) -> some View {
        if #available(watchOS 10.0, *) {
            self.onChange(of: value) { _, newValue in action(newValue) }
        } else {
            self.onChange(of: value) { newValue in action(newValue) }
        }
    }
}
