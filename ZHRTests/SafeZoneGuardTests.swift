//
//  SafeZoneGuardTests.swift
//  ZHRTests
//
//  "She has left the safe zone" is the alert a family acts on immediately, so
//  most of this file is about the alerts that must *not* happen. A false alarm
//  frightens people and teaches them to ignore the one that matters, which makes
//  silence-under-uncertainty a feature rather than a limitation.
//
//  The three defences are tested in the order they matter:
//
//    1. An invalid fix (CoreLocation's negative accuracy) or a poor one is
//       ignored outright.
//    2. A fix that could be either side of the boundary leaves the verdict
//       alone instead of guessing.
//    3. Being outside has to persist across fixes before it is reported.
//
//  `invalidFixCannotRaiseTheAlarm` and `aSingleWildFixDoesNotConfirm` are the
//  guards for the two ways this feature could embarrass itself.
//

import Foundation
import Testing
@testable import ZHR

@Suite("SafeZoneGuard")
struct SafeZoneGuardTests {

    /// A fixed clock, so nothing depends on when the suite runs.
    private static let start = Date(timeIntervalSinceReferenceDate: 700_000_000)

    private static let home = GeoPoint(latitude: 24.7136, longitude: 46.6753)

    private static let zoneRadius: Double = 300

    /// A point `metres` due north of `origin`.
    ///
    /// Latitude is a clean linear scale — a degree is roughly 111 km everywhere —
    /// so this places a fix at a known distance without pulling in a projection.
    /// The divisor is a mean, not the exact figure for this latitude, so the real
    /// distance comes out within about 0.5%. Every threshold below therefore
    /// leaves at least 20 m of headroom, which is well clear of that error.
    private static func north(of origin: GeoPoint, metres: Double) -> GeoPoint {
        GeoPoint(latitude: origin.latitude + metres / 111_320, longitude: origin.longitude)
    }

    private static func fix(at point: GeoPoint,
                            accuracy: Double = 10,
                            after seconds: TimeInterval = 0,
                            sequence: Int = 1) -> LocationSample {
        LocationSample(sequence: sequence,
                       point: point,
                       timestamp: start.addingTimeInterval(seconds),
                       horizontalAccuracy: accuracy,
                       batteryLevel: nil,
                       isCharging: nil)
    }

    private static var homeZone: SafeZone {
        SafeZone(name: "Home", centre: home, radiusMeters: zoneRadius)
    }

    private static let away = north(of: home, metres: 800)

    // MARK: - Nothing configured

    @Test("with no zones configured the guard never claims the patient is out")
    func noZonesNeverAlarms() {
        var guardUnderTest = SafeZoneGuard()
        // A fix a long way from the only place we know about.
        let verdict = guardUnderTest.assess(Self.fix(at: Self.away), zones: [])

        // `unknown`, not `inside`: the app must not imply a safety net that was
        // never set up.
        #expect(verdict == .unknown)
        #expect(guardUnderTest.outsideSince == nil)
    }

    // MARK: - Defence 1: untrustworthy fixes

    @Test("an invalid fix cannot raise the alarm")
    func invalidFixCannotRaiseTheAlarm() {
        var guardUnderTest = SafeZoneGuard()

        // Establish that the patient is home first, so there is a verdict to lose.
        guardUnderTest.assess(Self.fix(at: Self.home), zones: [Self.homeZone])
        #expect(guardUnderTest.verdict == .inside)

        // CoreLocation's "I could not place this device" is a negative accuracy.
        // The coordinate is far away, so believing it would fire the alarm.
        var last = SafeZoneGuard.Verdict.unknown
        for seconds in stride(from: 0.0, through: 3_600, by: 300) {
            last = guardUnderTest.assess(
                Self.fix(at: Self.away, accuracy: -1, after: seconds, sequence: Int(seconds)),
                zones: [Self.homeZone]
            )
        }

        #expect(last == .inside, "an unplaceable fix must not move the verdict")
        #expect(guardUnderTest.outsideSince == nil)
    }

    @Test("a poor fix cannot raise the alarm")
    func poorFixCannotRaiseTheAlarm() {
        var guardUnderTest = SafeZoneGuard()
        guardUnderTest.assess(Self.fix(at: Self.home), zones: [Self.homeZone])

        var last = SafeZoneGuard.Verdict.unknown
        for seconds in stride(from: 0.0, through: 3_600, by: 300) {
            last = guardUnderTest.assess(
                Self.fix(at: Self.away,
                         accuracy: SafeZoneGuard.trustedAccuracy + 1,
                         after: seconds,
                         sequence: Int(seconds)),
                zones: [Self.homeZone]
            )
        }

        #expect(last == .inside, "a fix worse than the trusted accuracy decides nothing")
    }

    @Test("a fix at exactly the trusted accuracy is still usable")
    func trustedAccuracyBoundaryIsInclusive() {
        var guardUnderTest = SafeZoneGuard()
        let sample = Self.fix(at: Self.away, accuracy: SafeZoneGuard.trustedAccuracy)

        guardUnderTest.assess(sample, zones: [Self.homeZone])

        // It was accepted, so the run has started.
        #expect(guardUnderTest.outsideSince == sample.timestamp)
    }

    // MARK: - Defence 2: ambiguity

    @Test("a fix that could be either side of the boundary does not alarm")
    func ambiguousFixDoesNotAlarm() {
        var guardUnderTest = SafeZoneGuard()

        // Just past the radius, but the accuracy is wide enough that the fix could
        // easily be inside. Standing in the garden must not raise an alert.
        let justOutside = Self.north(of: Self.home, metres: Self.zoneRadius + 20)

        var last = SafeZoneGuard.Verdict.unknown
        for seconds in stride(from: 0.0, through: 3_600, by: 300) {
            last = guardUnderTest.assess(
                Self.fix(at: justOutside, accuracy: 50, after: seconds, sequence: Int(seconds)),
                zones: [Self.homeZone]
            )
        }

        #expect(last == .inside)
    }

    @Test("the margin is required beyond the radius")
    func marginIsRequiredBeyondTheRadius() {
        var guardUnderTest = SafeZoneGuard()

        // Outside the radius by less than the margin, with a good fix. This is
        // the deliberate dead band around the boundary.
        let inTheMargin = Self.north(of: Self.home,
                                     metres: Self.zoneRadius + SafeZoneGuard.margin - 10)

        var last = SafeZoneGuard.Verdict.unknown
        for seconds in stride(from: 0.0, through: 3_600, by: 300) {
            last = guardUnderTest.assess(
                Self.fix(at: inTheMargin, after: seconds, sequence: Int(seconds)),
                zones: [Self.homeZone]
            )
        }

        #expect(last == .inside)
    }

    @Test("clearly outside the margin counts as outside")
    func clearlyOutsideTheMarginIsOutside() {
        var guardUnderTest = SafeZoneGuard()

        let beyond = Self.north(of: Self.home,
                                metres: Self.zoneRadius + SafeZoneGuard.margin + 100)

        guardUnderTest.assess(Self.fix(at: beyond), zones: [Self.homeZone])
        let verdict = guardUnderTest.assess(Self.fix(at: beyond,
                                                     after: SafeZoneGuard.confirmation,
                                                     sequence: 2),
                                            zones: [Self.homeZone])

        #expect(verdict == .outside)
    }

    // MARK: - Defence 3: persistence

    @Test("a single wild fix does not confirm")
    func aSingleWildFixDoesNotConfirm() {
        var guardUnderTest = SafeZoneGuard()

        // One fix, a long way out. Real GPS does this — a cold start, a reflection
        // off a building — and it must not raise an alert on its own.
        let verdict = guardUnderTest.assess(Self.fix(at: Self.away), zones: [Self.homeZone])

        #expect(verdict == .unknown, "one fix is not evidence; got \(verdict)")
        #expect(guardUnderTest.outsideSince != nil, "the run should have started")
    }

    @Test("a sustained exit confirms")
    func aSustainedExitConfirms() {
        var guardUnderTest = SafeZoneGuard()

        guardUnderTest.assess(Self.fix(at: Self.away), zones: [Self.homeZone])
        let verdict = guardUnderTest.assess(
            Self.fix(at: Self.away, after: SafeZoneGuard.confirmation, sequence: 2),
            zones: [Self.homeZone]
        )

        #expect(verdict == .outside)
    }

    @Test("the confirmation window has to actually elapse")
    func confirmationWindowMustElapse() {
        var guardUnderTest = SafeZoneGuard()

        guardUnderTest.assess(Self.fix(at: Self.away), zones: [Self.homeZone])
        let verdict = guardUnderTest.assess(
            Self.fix(at: Self.away, after: SafeZoneGuard.confirmation - 60, sequence: 2),
            zones: [Self.homeZone]
        )

        #expect(verdict == .unknown, "60 seconds short of the window is not a confirmation")
    }

    @Test("returning inside ends the run and clears the verdict")
    func returningInsideClearsTheVerdict() {
        var guardUnderTest = SafeZoneGuard()

        guardUnderTest.assess(Self.fix(at: Self.away), zones: [Self.homeZone])
        #expect(guardUnderTest.assess(
            Self.fix(at: Self.away, after: SafeZoneGuard.confirmation, sequence: 2),
            zones: [Self.homeZone]) == .outside)

        // Home again.
        let verdict = guardUnderTest.assess(
            Self.fix(at: Self.home, after: SafeZoneGuard.confirmation + 300, sequence: 3),
            zones: [Self.homeZone]
        )

        #expect(verdict == .inside)
        #expect(guardUnderTest.outsideSince == nil)
    }

    @Test("an interruption restarts the run rather than continuing it")
    func interruptionRestartsTheRun() {
        var guardUnderTest = SafeZoneGuard()

        // Out, briefly home, then out again. The two spells outside must not be
        // added together — otherwise a patient who keeps coming back would
        // eventually trip the alarm while standing in the kitchen.
        guardUnderTest.assess(Self.fix(at: Self.away), zones: [Self.homeZone])
        guardUnderTest.assess(Self.fix(at: Self.home, after: 60, sequence: 2), zones: [Self.homeZone])
        guardUnderTest.assess(Self.fix(at: Self.away, after: 120, sequence: 3), zones: [Self.homeZone])

        let verdict = guardUnderTest.assess(
            Self.fix(at: Self.away, after: 120 + SafeZoneGuard.confirmation - 30, sequence: 4),
            zones: [Self.homeZone]
        )

        // Still not an alarm: 270 seconds of this departure have passed, not 300.
        #expect(verdict != .outside, "the clock restarted at the second departure")
        // And the run's clock is anchored to the second departure, not the first.
        // The verdict stays `.inside` rather than `.unknown` on purpose — the last
        // trustworthy fix really was inside, and an unconfirmed departure must not
        // overturn that.
        #expect(guardUnderTest.outsideSince == Self.start.addingTimeInterval(120))
    }

    // MARK: - Several zones

    @Test("the patient is only outside when outside every zone")
    func outsideMeansOutsideEveryZone() {
        var guardUnderTest = SafeZoneGuard()

        let dayCentre = SafeZone(name: "Day centre", centre: Self.away, radiusMeters: 200)

        // At the day centre, which is 800 m from home and outside its 300 m
        // radius — but squarely inside the second zone.
        guardUnderTest.assess(Self.fix(at: Self.away), zones: [Self.homeZone, dayCentre])
        let verdict = guardUnderTest.assess(
            Self.fix(at: Self.away, after: SafeZoneGuard.confirmation, sequence: 2),
            zones: [Self.homeZone, dayCentre]
        )

        #expect(verdict == .inside)
    }

    @Test("nearest names the zone the alert should mention")
    func nearestPicksTheClosestZone() {
        let dayCentre = SafeZone(name: "Day centre", centre: Self.away, radiusMeters: 200)

        let nearest = SafeZoneGuard.nearest(to: Self.away, in: [Self.homeZone, dayCentre])

        #expect(nearest?.name == "Day centre")
    }

    @Test("nearest is nil with no zones")
    func nearestIsNilWithNoZones() {
        #expect(SafeZoneGuard.nearest(to: Self.home, in: []) == nil)
    }

    // MARK: - Forget

    @Test("forgetting clears the run and the verdict")
    func forgettingClearsEverything() {
        var guardUnderTest = SafeZoneGuard()

        guardUnderTest.assess(Self.fix(at: Self.away), zones: [Self.homeZone])
        guardUnderTest.assess(Self.fix(at: Self.away, after: SafeZoneGuard.confirmation, sequence: 2),
                              zones: [Self.homeZone])
        #expect(guardUnderTest.verdict == .outside)

        guardUnderTest.forget()

        // A zone edited while the patient happens to be away must not inherit the
        // old run's evidence.
        #expect(guardUnderTest.verdict == .unknown)
        #expect(guardUnderTest.outsideSince == nil)
    }

    @Test("a run cannot be confirmed by a fix that predates it")
    func outOfOrderFixesCannotConfirm() {
        var guardUnderTest = SafeZoneGuard()

        guardUnderTest.assess(Self.fix(at: Self.away, after: 3_600), zones: [Self.homeZone])
        // An older fix arriving late must not satisfy the window by arithmetic.
        let verdict = guardUnderTest.assess(Self.fix(at: Self.away, after: 0, sequence: 2),
                                           zones: [Self.homeZone])

        #expect(verdict == .unknown)
    }
}
