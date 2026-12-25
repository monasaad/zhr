//
//  SafeZoneGuard.swift
//  ZHR
//
//  Decides whether the patient has left the places they are expected to stay.
//
//  This is the highest-stakes judgement in the app. "She has left the safe zone"
//  is the alert a family acts on immediately, so a false one is worse than a
//  missed one: it frightens people, and it teaches them to ignore the alert that
//  matters. Everything here is therefore biased towards staying silent.
//
//  Three defences, in the order they usually matter:
//
//    1. **Only trustworthy fixes count.** CoreLocation reports a *negative*
//       `horizontalAccuracy` for a fix it could not place, and the watch passes
//       that straight through. A poor fix can be a kilometre out. Neither is
//       allowed to change the verdict.
//    2. **The accuracy is treated as real uncertainty.** The patient counts as
//       outside only when even the most favourable reading of the fix puts them
//       outside. A fix that could be either side of the boundary leaves the
//       verdict alone rather than guessing.
//    3. **One fix is never enough.** Being outside has to persist across fixes
//       for a sustained period before it is reported.
//
//  The cost of that bias is real and worth stating plainly: a patient who walks
//  out and keeps walking is reported after `confirmation`, not instantly. The
//  delay is deliberate.
//

import Foundation

nonisolated struct SafeZoneGuard {

    /// A fix worse than this cannot decide anything. Wide enough to accept the
    /// urban and indoor fixes a watch normally produces, narrow enough to reject
    /// the ones that would place the patient in the next town.
    static let trustedAccuracy: Double = 100

    /// Extra distance beyond the radius required before the patient counts as
    /// out. Absorbs the ordinary wobble of a fix near the boundary, so standing
    /// in the garden does not raise an alert.
    static let margin: Double = 50

    /// How long the patient must stay outside before it is reported.
    static let confirmation: TimeInterval = 5 * 60

    enum Verdict: Equatable {
        /// Inside, or too close to call. Never raises an alert.
        case inside
        /// Outside every zone, continuously, for longer than `confirmation`.
        case outside
        /// Not enough trustworthy information: no zones configured, or no usable
        /// fix yet. Never raises an alert, and never clears one either.
        case unknown
    }

    /// When the current unbroken run of "outside" fixes began, if there is one.
    private(set) var outsideSince: Date?

    /// What the last trustworthy fix established.
    private(set) var verdict: Verdict = .unknown

    /// Feeds one position report and returns the current verdict.
    ///
    /// An untrustworthy fix returns the previous verdict unchanged rather than a
    /// new one: the guard has learned nothing, so it says nothing.
    @discardableResult
    mutating func assess(_ sample: LocationSample, zones: [SafeZone]) -> Verdict {
        // With nothing configured there is nothing to be outside of. `unknown`
        // rather than `inside` matters: it stops the app implying a safety net
        // the caregiver never set up.
        guard !zones.isEmpty else {
            forget()
            return verdict
        }

        // An invalid or too-poor fix teaches nothing. `<= 0` is the invalid case.
        let accuracy = sample.horizontalAccuracy
        guard accuracy > 0, accuracy <= Self.trustedAccuracy else {
            return verdict
        }

        let isOutside = zones.allSatisfy { zone -> Bool in
            // Out only if the fix is beyond the radius *after giving back the
            // whole accuracy*. Anything less than that is ambiguous.
            let distance = zone.centre.distance(to: sample.point)
            return distance - accuracy > zone.radiusMeters + Self.margin
        }

        guard isOutside else {
            // A trustworthy fix inside — or too close to call. Either way the
            // patient is not demonstrably out, so any run of being outside ends.
            outsideSince = nil
            verdict = .inside
            return verdict
        }

        // Outside. Start or continue the run, and report only once it has lasted.
        let start = outsideSince ?? sample.timestamp
        outsideSince = start
        if sample.timestamp.timeIntervalSince(start) >= Self.confirmation {
            verdict = .outside
        }
        return verdict
    }

    /// Forgets everything, including the current run.
    ///
    /// Called when the zones change: a zone edited while the patient happens to
    /// be away must not inherit the evidence of the old run, and the new zone
    /// has not been checked against anything yet.
    mutating func forget() {
        outsideSince = nil
        verdict = .unknown
    }

    /// The zone the patient is nearest to, used to name the alert.
    ///
    /// Nearest rather than first, because "outside Home" is the useful sentence
    /// and the nearest zone is the one they were most likely supposed to be in.
    static func nearest(to point: GeoPoint, in zones: [SafeZone]) -> SafeZone? {
        zones.min { $0.centre.distance(to: point) < $1.centre.distance(to: point) }
    }
}
