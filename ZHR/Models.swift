//
//  Models.swift
//  ZHR
//
//  Value types shared between the app, the watch link and on-disk storage.
//  Everything here is `Codable` so it can be persisted or sent over
//  WatchConnectivity (which requires property-list-compatible payloads).
//

import Foundation
import CoreLocation

// MARK: - Reminder

/// A single care task. `completedAt` is what makes adherence reportable.
///
/// There is deliberately no "delivered to the watch" flag here. There used to be
/// one, documented as stopping a double push, but nothing ever read it and no
/// code path re-pushes a reminder — so it promised a guard that did not exist.
/// The link delivers each reminder exactly once, through `transferUserInfo`,
/// which is queued and retried by the system.
nonisolated struct Reminder: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var date: Date
    var isCompleted: Bool = false
    var completedAt: Date?
}

// MARK: - Location

/// A property-list-safe coordinate.
nonisolated struct GeoPoint: Codable, Hashable {
    var latitude: Double
    var longitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var isValid: Bool {
        CLLocationCoordinate2DIsValid(coordinate)
            && !(latitude == 0 && longitude == 0)
    }

    /// Great-circle distance in metres. The safe-zone test depends on this being
    /// real metres, so a 300 m radius means 300 m.
    func distance(to other: GeoPoint) -> Double {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }
}

/// One position report from the watch.
///
/// `sequence` is monotonic. Instant messages and queued background transfers can
/// arrive out of order, so the receiver always keeps the highest sequence it has
/// seen and discards anything older. That is what makes delivery safe to retry.
nonisolated struct LocationSample: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var sequence: Int
    var point: GeoPoint
    var timestamp: Date
    var horizontalAccuracy: Double
    var batteryLevel: Double?
    var isCharging: Bool?
}

// MARK: - Battery

/// A battery reading, used to learn the watch's drain rate.
nonisolated struct BatterySample: Codable, Hashable {
    var timestamp: Date
    var level: Double
    var isCharging: Bool
}

/// The guardian's verdict: how long the watch has left, and how confident we are.
nonisolated struct BatteryForecast: Equatable {
    enum Confidence: Equatable {
        case learning      // not enough history yet
        case estimating    // based on a short window
        case reliable      // based on several hours
    }

    var level: Double
    var isCharging: Bool
    var hoursRemaining: Double?
    var confidence: Confidence
    var updatedAt: Date
}

// MARK: - Health

/// The latest readings for the patient. Every field is optional because a watch
/// may not have produced that measurement yet — an absent value is shown as
/// "No reading", never as a number we made up.
nonisolated struct HealthSnapshot: Codable, Hashable, Equatable {
    /// When this snapshot was read from HealthKit.
    var updatedAt: Date
    var steps: Int?
    /// When HealthKit last recorded a step. Drives the wear assessment — the
    /// snapshot's own `updatedAt` is the moment of the query, not of the data.
    var stepsRecordedAt: Date?
    var distanceMeters: Double?
    var heartRate: Double?
    /// When HealthKit last recorded a heart rate. Drives the wear assessment.
    var heartRateRecordedAt: Date?
    var restingHeartRate: Double?
    var heartRateVariability: Double?
    var oxygenSaturation: Double?
    var sleepHours: Double?
    var walkingSteadiness: Double?

    static let empty = HealthSnapshot(updatedAt: .distantPast)

    /// True when nothing has been measured at all.
    var isEmpty: Bool {
        steps == nil && heartRate == nil && restingHeartRate == nil
            && heartRateVariability == nil && oxygenSaturation == nil
            && sleepHours == nil && walkingSteadiness == nil
    }

    /// The number of readings the app asks HealthKit for.
    static let readingCount = 8

    /// How many of them HealthKit actually returned. Used to describe the
    /// report honestly rather than implying it is complete.
    var readingsAvailable: Int {
        [steps.map(Double.init),
         distanceMeters,
         heartRate,
         restingHeartRate,
         heartRateVariability,
         oxygenSaturation,
         sleepHours,
         walkingSteadiness]
            .compactMap { $0 }
            .count
    }
}

// MARK: - Wear detection

/// Whether the watch is actually on a wrist. There is no public "on-wrist" API,
/// so this is an inference and it always carries the reason it reached.
nonisolated struct WearAssessment: Equatable {
    enum State: Equatable {
        case worn
        case likelyOff
        case unknown
    }

    var state: State
    var reason: String
    var lastHeartRate: Date?

    static let unknown = WearAssessment(
        state: .unknown,
        reason: "No readings yet",
        lastHeartRate: nil
    )
}

// MARK: - Watch link

/// What the iPhone currently knows about the watch. `backgroundOnly` is the
/// normal state and still allows queued delivery — it is not an error.
nonisolated enum WatchLink: Equatable {
    case unavailable          // WCSession not supported, or no watch paired
    case appNotInstalled
    case reachable            // watch app is in the foreground right now
    case backgroundOnly       // paired and installed, watch app asleep

    var title: String {
        switch self {
        case .unavailable:    return "No watch"
        case .appNotInstalled: return "Not installed"
        case .reachable:      return "Live"
        case .backgroundOnly: return "Queued"
        }
    }

    var detail: String {
        switch self {
        case .unavailable:    return "No Apple Watch is paired with this iPhone."
        case .appNotInstalled: return "Install ZHR on the watch from the Watch app."
        case .reachable:      return "The watch app is open. Requests are instant."
        case .backgroundOnly: return "The watch is asleep. Requests are delivered the next time it wakes."
        }
    }

    var icon: String {
        switch self {
        case .unavailable:    return "applewatch.slash"
        case .appNotInstalled: return "arrow.down.circle"
        case .reachable:      return "applewatch.radiowaves.left.and.right"
        case .backgroundOnly: return "clock.arrow.circlepath"
        }
    }

    /// Delivery still works in both of these, so the UI must not disable actions.
    var canSend: Bool {
        self == .reachable || self == .backgroundOnly
    }
}

// MARK: - Care circle

/// A family member who can receive an alert. Stored on device in this version;
/// the CloudKit path in `CareCircleView` is what makes it shared.
nonisolated struct Caregiver: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var relation: String
    var phone: String
    var isPrimary: Bool = false
}

// MARK: - Safe zone

/// A circle the patient is expected to stay inside.
///
/// A circle rather than a drawn shape because it needs one number a caregiver can
/// reason about — "about 300 metres from the house" — and because the test is
/// exact and cheap, so it runs on every position report with no map and no
/// network. More than one is allowed: home and the day centre, for example.
nonisolated struct SafeZone: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var centre: GeoPoint
    var radiusMeters: Double

    /// The furthest a fix can be from the centre and still count as inside.
    func contains(_ point: GeoPoint) -> Bool {
        centre.distance(to: point) <= radiusMeters
    }
}

// MARK: - Alert

/// Something the caregiver should know about. Kept small so it can be logged
/// and summarised in the doctor report.
nonisolated struct CareAlert: Identifiable, Codable, Hashable {
    enum Kind: String, Codable {
        case batteryLow
        case watchOff
        case staleLocation
        case reminderMissed
        case geofenceExit
    }

    var id: UUID = UUID()
    var kind: Kind
    var date: Date
    var message: String

    var title: String {
        switch kind {
        case .batteryLow:      return "Watch battery low"
        case .watchOff:        return "Watch may be off the wrist"
        case .staleLocation:   return "Location is out of date"
        case .reminderMissed:  return "Reminder not confirmed"
        case .geofenceExit:    return "Left a safe zone"
        }
    }
}

// MARK: - Formatting

nonisolated enum Fmt {

    /// "14:05"
    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// "17 Sep 2026 at 14:05"
    static func dayAndTime(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    /// "just now", "12 min ago", "3 h ago", "2 d ago".
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) min ago" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours) h ago" }
        return "\(hours / 24) d ago"
    }

    /// "3 h 20 min", "45 min", "less than a minute".
    static func duration(hours: Double) -> String {
        let totalMinutes = Int((hours * 60).rounded())
        if totalMinutes < 1 { return "less than a minute" }
        if totalMinutes < 60 { return "\(totalMinutes) min" }
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    static func distance(meters: Double) -> String {
        let formatter = MeasurementFormatter()
        formatter.unitOptions = .providedUnit
        formatter.numberFormatter.maximumFractionDigits = 1
        let measurement = Measurement(value: meters, unit: UnitLength.meters)
        return formatter.string(from: measurement)
    }
}
