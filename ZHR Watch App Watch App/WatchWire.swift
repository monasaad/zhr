//
//  WatchWire.swift
//  ZHR Watch App
//
//  Everything that crosses the link between the watch and the iPhone, as plain
//  values: what the watch sends, what it accepts as a command, which readings it
//  will send at all, and how a payload gets delivered.
//
//  This lives apart from `WatchState` for the same reason `WatchTaskList` does.
//  `WatchState` owns a watch session, a location manager and a notification
//  centre, so it cannot be constructed in a test — and every rule inside it was
//  therefore held by nothing but the compiler. That is a poor place for the rules
//  that decide what the caregiver is told.
//
//  The seam matters more here than anywhere else in the app, because the two
//  halves of this format are written in two different targets. Nothing compares
//  them. A field renamed on one side and not the other is not a compile error —
//  it is a position that never reaches the trail, or a reminder that never
//  reaches the wrist, with no failure anywhere to say so. So each side states its
//  half of the format as a value that a test can call, and the tests pin the
//  field names.
//
//  Everything here is `nonisolated`, and deliberately so. This target defaults to
//  `MainActor` isolation, but these are pure values with no shared state — and
//  two of them are built from delegate callbacks (`CLLocationManager` and
//  `WCSession`) that are themselves nonisolated. Leaving them isolated would make
//  the rules unbuildable at the exact points they are needed, which is how the
//  compiler said so.
//

import Foundation
import CoreLocation

// MARK: - A fix worth sending

/// A position the watch is willing to put its name to.
///
/// The type exists to make the bad case unrepresentable. `report` used to take a
/// bare `CLLocation`, so the only thing standing between a stray reading and the
/// trail was a `guard` at the call site — and a `guard` is a thing a later edit
/// can delete without the compiler objecting. A `WatchFix` cannot be built from
/// a reading that is not trustworthy, so `report` cannot be handed one.
nonisolated struct WatchFix: Equatable {

    let latitude: Double
    let longitude: Double
    /// The moment the fix was taken, not the moment it was sent. A cached fix is
    /// still a real fix, and the trail should say when.
    let timestamp: Date
    let horizontalAccuracy: Double

    /// Builds a fix, or `nil` when the reading cannot be trusted.
    ///
    /// Three ways a reading is unusable, all of which CoreLocation really does
    /// produce:
    ///
    ///  - A *negative* horizontal accuracy means it could not place the fix at
    ///    all. It is a failure signal wearing the clothes of a measurement.
    ///  - Out-of-range coordinates are caught by `CLLocationCoordinate2DIsValid`.
    ///  - Exactly `(0, 0)` is the Gulf of Guinea, and is what an unset coordinate
    ///    looks like. Nobody this app is for is there, so it is a null value.
    ///
    /// Sending any of the three would put a position in the trail that is not
    /// where the wearer is, and the safe-zone check would read a stray fix as
    /// having left home — which is the one alarm the family must be able to
    /// trust. The iPhone rejects untrustworthy fixes too, but a wrong position
    /// should not be sent in the first place.
    init?(latitude: Double,
          longitude: Double,
          timestamp: Date,
          horizontalAccuracy: Double) {

        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard horizontalAccuracy > 0,
              CLLocationCoordinate2DIsValid(coordinate),
              latitude != 0 || longitude != 0
        else { return nil }

        self.latitude = latitude
        self.longitude = longitude
        self.timestamp = timestamp
        self.horizontalAccuracy = horizontalAccuracy
    }

    /// The same rule, applied to what CoreLocation hands the delegate.
    init?(_ location: CLLocation) {
        self.init(latitude: location.coordinate.latitude,
                  longitude: location.coordinate.longitude,
                  timestamp: location.timestamp,
                  horizontalAccuracy: location.horizontalAccuracy)
    }
}

// MARK: - What the watch sends

/// The events the watch puts on the wire.
///
/// Each builder is the watch's half of a format the iPhone's `WatchEventDecoder`
/// reads. The field names are the contract; they are spelled out here once rather
/// than built inline at each call site, so a test can pin them and a rename
/// cannot happen quietly in one place.
nonisolated enum WatchPayload {

    /// A position, with the battery reading if there is one.
    ///
    /// `battery` is optional and the fields are *omitted* rather than defaulted
    /// when it is unknown. A made-up 100% would hide a flat battery, which is the
    /// one thing the battery guardian exists to catch — and the guardian is the
    /// feature that tells a family the watch is about to stop reporting.
    ///
    /// `isCharging` travels only alongside a real level, because a charging flag
    /// with no level beside it is a claim about a battery nobody measured.
    static func location(_ fix: WatchFix,
                         sequence: Int,
                         battery: Double?,
                         isCharging: Bool) -> [String: Any] {

        var payload: [String: Any] = [
            "evt": "location",
            "seq": sequence,
            "lat": fix.latitude,
            "lon": fix.longitude,
            "ts": fix.timestamp.timeIntervalSince1970,
            "acc": fix.horizontalAccuracy
        ]

        if let battery {
            payload["battery"] = battery
            payload["charging"] = isCharging
        }

        return payload
    }

    /// A change in whether the watch is on the wrist.
    ///
    /// Charging state is the watch's one piece of first-hand evidence about being
    /// worn — nobody wears a watch on its charger — so it is sent when it
    /// *changes*, which is a real event, rather than on a timer.
    static func wear(onWrist: Bool, reason: String) -> [String: Any] {
        ["evt": "wear", "onWrist": onWrist, "reason": reason]
    }

    /// The wear report that follows from a change in charging state.
    ///
    /// The negation lives here rather than at the call site so that the rule
    /// "nobody wears a watch on its charger" is stated once and can be tested.
    /// It is the only evidence the watch has about being worn, and the whole
    /// wear assessment on the iPhone is built from it.
    static func chargingChange(isCharging: Bool) -> [String: Any] {
        wear(onWrist: !isCharging, reason: chargingReason(isCharging: isCharging))
    }

    /// Why the wear state changed, in words the caregiver reads.
    ///
    /// A sentence rather than a code, because this is shown rather than parsed.
    /// It is here rather than at the call site so that a test can hold it to
    /// being non-empty: the caregiver would otherwise be shown an alert whose
    /// explanation is a blank line.
    static func chargingReason(isCharging: Bool) -> String {
        isCharging
            ? "The watch is on its charger."
            : "The watch came off its charger."
    }

    /// A completion state decided on the wrist.
    ///
    /// `done` is `false` when the wearer un-ticked a task, and that has to travel
    /// too. If only the confirmation were sent, the caregiver would keep being
    /// told a task was done that the wearer has just reopened — and a false
    /// confirmation is the one error that stops someone checking.
    static func reminderDone(id: UUID, at: Date, done: Bool) -> [String: Any] {
        [
            "evt": "reminderDone",
            "id": id.uuidString,
            "at": at.timeIntervalSince1970,
            "done": done
        ]
    }
}

// MARK: - What the watch receives

/// A command from the iPhone, decoded.
///
/// Decoding to a value rather than acting on the dictionary directly is what
/// makes "an unknown or malformed command does nothing" a property a test can
/// state. Every command here can arrive twice, out of order, or not at all: the
/// link is a queue the system owns, not a function call.
nonisolated enum WatchCommand: Equatable {

    case askForLocation
    case upsertReminder(WatchTask)
    case setReminderDone(id: UUID, done: Bool)
    case removeReminder(id: UUID)
    case greeting(name: String)

    /// Decodes a command, or `nil` if it is not one this build understands.
    ///
    /// `nil` is the answer for an unknown name, a missing field, a field of the
    /// wrong kind, and an id that is not a UUID. The two apps ship together so
    /// none of those should happen, which is exactly why they must not be
    /// guessed at: a command that cannot be understood has to do nothing, since
    /// every alternative is inventing an instruction the caregiver did not give.
    init?(_ message: [String: Any]) {
        switch message["cmd"] as? String {

        case "location":
            self = .askForLocation

        case "reminder":
            guard let id = Self.uuid(message["id"]),
                  let title = message["title"] as? String,
                  let interval = Self.number(message["date"])
            else { return nil }
            self = .upsertReminder(
                WatchTask(id: id, title: title, date: Date(timeIntervalSince1970: interval))
            )

        case "setReminderDone":
            guard let id = Self.uuid(message["id"]),
                  let done = Self.bool(message["done"])
            else { return nil }
            self = .setReminderDone(id: id, done: done)

        case "removeReminder":
            guard let id = Self.uuid(message["id"]) else { return nil }
            self = .removeReminder(id: id)

        case "greeting":
            // An empty name would be shown in place of the patient's name
            // everywhere the watch greets the wearer, so it is refused rather
            // than stored.
            guard let name = message["name"] as? String, !name.isEmpty else { return nil }
            self = .greeting(name: name)

        default:
            return nil
        }
    }

    // MARK: Reading a field

    /// Reads a number without caring which of Swift's numeric types it arrived
    /// as.
    ///
    /// This is not defensive padding. The watch uses two transports —
    /// `sendMessage` while the iPhone app is open, `transferUserInfo` when it is
    /// not — and both round-trip the dictionary through a property list. What
    /// comes back is therefore a property-list type, not the Swift type that was
    /// written: a `Double` the iPhone sent can arrive as an `NSNumber`, and an
    /// integer-shaped value can arrive as an `Int`.
    ///
    /// Reading only `as? TimeInterval` works for the form that happens to be
    /// produced today and silently drops the command for any other. On the wrist
    /// a dropped `reminder` is indistinguishable from a reminder that was never
    /// sent, and nothing anywhere reports it.
    private static func number(_ value: Any?) -> Double? {
        switch value {
        case let double as Double:   return double
        case let int as Int:         return Double(int)
        case let number as NSNumber: return number.doubleValue
        default:                     return nil
        }
    }

    /// Reads a flag, for the same reason `number` exists.
    private static func bool(_ value: Any?) -> Bool? {
        switch value {
        case let bool as Bool:       return bool
        case let number as NSNumber: return number.boolValue
        default:                     return nil
        }
    }

    /// Reads an id, refusing anything that is not a UUID.
    ///
    /// A malformed id cannot be defaulted: there is no task it could refer to,
    /// so the only honest reading is that the command was not understood.
    private static func uuid(_ value: Any?) -> UUID? {
        guard let raw = value as? String else { return nil }
        return UUID(uuidString: raw)
    }
}

// MARK: - Whether a payload can be delivered

/// What to do with a payload, given the state of the link.
///
/// The rule is that `isReachable` is only true while the watch app is in the
/// FOREGROUND. That is the exception, not the norm, so the queue is the normal
/// path and the instant send is the shortcut.
nonisolated enum WatchDelivery: Equatable {

    /// The link is up and the iPhone app is in front. Try the instant send.
    case immediate
    /// Nothing to send to right now, or the instant send failed. Queue it.
    case queued
    /// The session is not active, so neither path exists.
    case undeliverable

    static func decide(isActivated: Bool, isReachable: Bool) -> WatchDelivery {
        guard isActivated else { return .undeliverable }
        return isReachable ? .immediate : .queued
    }

    /// What to do when the chosen path does not work.
    ///
    /// The reachability check and the send are not atomic — the link can drop
    /// between them — so a failed instant send falls through to the queue rather
    /// than being dropped. That is the whole reason the error handler exists:
    /// losing a position because it was sent at the wrong moment is exactly the
    /// failure the trail cannot afford.
    var fallback: WatchDelivery {
        self == .immediate ? .queued : .undeliverable
    }

    /// How many transfers may be waiting before new ones are dropped.
    ///
    /// Bounded because a watch app can be suspended for a long time, and a queue
    /// that grows without limit is a queue nobody notices is broken.
    ///
    /// Note what this bound does *not* do: when it is reached the **newest**
    /// payload is dropped and the oldest are kept. For a missing-person app that
    /// is arguably the wrong way round — the caregiver most wants the most recent
    /// position. The fix is a priority per event rather than a count, which is
    /// more design than this bound deserves; it is recorded as an open question
    /// rather than papered over with a rule that would drop a wear report to make
    /// room for a position.
    static let queueLimit = 20

    static func canQueue(outstanding: Int) -> Bool {
        outstanding < queueLimit
    }
}
