//
//  WatchSession.swift
//  ZHR
//
//  The iPhone side of the watch link.
//
//  Two rules shape this file:
//
//  1. `isReachable` is only true while the watch app is in the FOREGROUND.
//     That is the exception, not the norm, so no feature may depend on it.
//     Anything that cannot be delivered instantly goes through
//     `transferUserInfo`, which the system queues and delivers the next time
//     the watch app runs. The UI is therefore never disabled on reachability.
//
//  2. WatchConnectivity delivers delegate callbacks on a background queue, and
//     instant messages and queued transfers can arrive out of order. Events are
//     decoded to plain values on that queue, then handed to the main actor. The
//     receiver rejects anything older than what it already holds.
//

import Foundation
import WatchConnectivity

// MARK: - Wire format

/// Commands sent from the iPhone to the watch.
nonisolated enum WatchCommand {

    static func requestLocation() -> [String: Any] {
        ["cmd": "location"]
    }

    static func addReminder(_ reminder: Reminder) -> [String: Any] {
        [
            "cmd": "reminder",
            "id": reminder.id.uuidString,
            "title": reminder.title,
            "date": reminder.date.timeIntervalSince1970
        ]
    }

    static func removeReminder(_ id: UUID) -> [String: Any] {
        ["cmd": "removeReminder", "id": id.uuidString]
    }

    /// Sets a task's completion state on the watch.
    ///
    /// Separate from `addReminder` on purpose. `addReminder` must never change
    /// `isDone`, or a re-delivery would undo a confirmation the wearer just made
    /// on the wrist. This command changes it deliberately, and is only sent when
    /// the caregiver changes the state on the phone.
    static func setDone(_ id: UUID, isDone: Bool) -> [String: Any] {
        ["cmd": "setReminderDone", "id": id.uuidString, "done": isDone]
    }

    static func greeting(_ patientName: String) -> [String: Any] {
        ["cmd": "greeting", "name": patientName]
    }
}

/// Events sent from the watch to the iPhone.
nonisolated enum WatchEvent: Sendable {
    case location(LocationSample)
    /// A completion state decided on the wrist. `done` is `false` when the
    /// wearer un-ticked a task, which the phone has to honour or it will keep
    /// reporting a task as done that the wearer has just reopened.
    case reminderCompleted(id: UUID, at: Date, done: Bool)
    case wearReported(onWrist: Bool, reason: String)
}

nonisolated enum WatchEventDecoder {

    static func event(from message: [String: Any]) -> WatchEvent? {
        switch message["evt"] as? String {

        case "location":
            guard let sequence = message["seq"] as? Int,
                  let latitude = message["lat"] as? Double,
                  let longitude = message["lon"] as? Double,
                  let timestamp = message["ts"] as? Double else { return nil }

            let point = GeoPoint(latitude: latitude, longitude: longitude)
            guard point.isValid else { return nil }

            return .location(
                LocationSample(
                    sequence: sequence,
                    point: point,
                    timestamp: Date(timeIntervalSince1970: timestamp),
                    horizontalAccuracy: message["acc"] as? Double ?? -1,
                    batteryLevel: message["battery"] as? Double,
                    isCharging: message["charging"] as? Bool
                )
            )

        case "reminderDone":
            guard let raw = message["id"] as? String,
                  let id = UUID(uuidString: raw),
                  let timestamp = message["at"] as? Double else { return nil }
            // An absent `done` means a confirmation, because that is the only
            // thing a payload without the field could have meant. The watch app
            // ships inside the iPhone app so the two are always the same build,
            // but the default keeps this decoding honest on its own terms.
            let done = message["done"] as? Bool ?? true
            return .reminderCompleted(id: id,
                                      at: Date(timeIntervalSince1970: timestamp),
                                      done: done)

        case "wear":
            guard let onWrist = message["onWrist"] as? Bool else { return nil }
            return .wearReported(onWrist: onWrist, reason: message["reason"] as? String ?? "")

        default:
            return nil
        }
    }
}

// MARK: - Session

@MainActor
final class WatchSession: NSObject {

    private(set) var link: WatchLink = .unavailable

    var onLocation: ((LocationSample) -> Void)?
    var onReminderCompleted: ((UUID, Date, Bool) -> Void)?
    var onWearReport: ((Bool, String) -> Void)?
    var onLinkChange: ((WatchLink) -> Void)?

    func activate() {
        guard WCSession.isSupported() else {
            update(to: .unavailable)
            return
        }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    /// Asks the watch for a fresh position. Safe to call at any time.
    func requestLocation() {
        send(WatchCommand.requestLocation())
    }

    /// Pushes a reminder to the watch so it can alert on the wrist too.
    func push(_ reminder: Reminder) {
        send(WatchCommand.addReminder(reminder))
    }

    func remove(_ reminderID: UUID) {
        send(WatchCommand.removeReminder(reminderID))
    }

    /// Sets a task's completion state on the watch.
    ///
    /// Used when the caregiver changes it on the phone, so the wrist does not
    /// keep showing a task as done that has just been reopened.
    func setDone(_ reminderID: UUID, isDone: Bool) {
        send(WatchCommand.setDone(reminderID, isDone: isDone))
    }

    func sendGreeting(_ patientName: String) {
        send(WatchCommand.greeting(patientName))
    }

    // MARK: Sending

    /// Delivers instantly when the watch app is open, otherwise queues.
    ///
    /// The reachability check and the send are not atomic, so a failed instant
    /// send falls through to the queue rather than being dropped.
    private func send(_ payload: [String: Any]) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }

        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil) { _ in
                Self.enqueue(payload)
            }
        } else {
            Self.enqueue(payload)
        }
    }

    /// `transferUserInfo` is FIFO and survives suspension, which is exactly what
    /// a request needs. The outstanding queue is bounded, so duplicates are
    /// dropped rather than allowed to pile up.
    private nonisolated static func enqueue(_ payload: [String: Any]) {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        guard session.outstandingUserInfoTransfers.count < 20 else { return }
        session.transferUserInfo(payload)
    }

    // MARK: Receiving

    private func handle(_ event: WatchEvent) {
        switch event {
        case .location(let sample):
            onLocation?(sample)
        case .reminderCompleted(let id, let date, let done):
            onReminderCompleted?(id, date, done)
        case .wearReported(let onWrist, let reason):
            onWearReport?(onWrist, reason)
        }
    }

    private func update(to newLink: WatchLink) {
        guard newLink != link else { return }
        link = newLink
        onLinkChange?(newLink)
    }
}

// MARK: - WCSessionDelegate

extension WatchSession: WCSessionDelegate {

    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        let state = LinkSnapshot(reachable: session.isReachable,
                                 installed: session.isWatchAppInstalled,
                                 paired: session.isPaired)
        Task { @MainActor in self.apply(state) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let state = LinkSnapshot(reachable: session.isReachable,
                                 installed: session.isWatchAppInstalled,
                                 paired: session.isPaired)
        Task { @MainActor in self.apply(state) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let event = WatchEventDecoder.event(from: message) else { return }
        Task { @MainActor in self.handle(event) }
    }

    /// Queued transfers are the normal path when the watch app is asleep.
    nonisolated func session(_ session: WCSession,
                             didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let event = WatchEventDecoder.event(from: userInfo) else { return }
        Task { @MainActor in self.handle(event) }
    }

    private struct LinkSnapshot: Sendable {
        let reachable: Bool
        let installed: Bool
        let paired: Bool
    }

    private func apply(_ snapshot: LinkSnapshot) {
        if !snapshot.paired {
            update(to: .unavailable)
        } else if !snapshot.installed {
            update(to: .appNotInstalled)
        } else if snapshot.reachable {
            update(to: .reachable)
        } else {
            update(to: .backgroundOnly)
        }
    }

    #if os(iOS)
    // WatchConnectivity requires the session to be reactivated when the watch
    // switches to a different iPhone and then comes back.
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
    #endif
}
