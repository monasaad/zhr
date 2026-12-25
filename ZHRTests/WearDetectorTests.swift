//
//  WearDetectorTests.swift
//  ZHRTests
//
//  "Is the watch actually on her wrist?" is the question this whole feature
//  answers, and a wrong "no" is expensive: `AppState.evaluateAlerts` raises
//  `.watchOff` from `state == .likelyOff`, and `NotificationService.post` sends
//  that immediately, with sound. So a false positive is not a tinted label —
//  it is an audible alarm on a caregiver's phone.
//
//  These tests exist because of a real defect. The step-count branch could only
//  be reached *after* the heart-rate branch had already established that the
//  heart rate was fresh — that is, that the watch was demonstrably on a wrist.
//  It then returned `likelyOff` anyway, contradicting the evidence that had just
//  let it run. Two everyday situations tripped it:
//
//    • resting in a chair for 90 minutes with the watch on, and
//    • the morning, before the first steps of the day.
//
//  Both reported "Probably not being worn".
//
//  `restingWithACurrentHeartRateIsNotAnAlarm` and
//  `theMorningBeforeTheFirstStepsIsNotAnAlarm` are the guards for that mistake.
//

import Foundation
import Testing
@testable import ZHR

@Suite("WearDetector")
struct WearDetectorTests {

    private let detector = WearDetector()

    /// A local wall-clock instant, so `isWakingHours` behaves the same whatever
    /// time zone the suite runs in.
    private static func at(hour: Int, minute: Int = 0, daysAgo: Int = 0) -> Date {
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year, .month, .day], from: Date())
        components.day = (components.day ?? 1) - daysAgo
        components.hour = hour
        components.minute = minute
        components.second = 0
        return calendar.date(from: components)!
    }

    /// Mid-afternoon, comfortably inside waking hours.
    private static let afternoon = at(hour: 14)

    // MARK: - The defect: stillness must not be read as removal

    @Test("resting with a current heart rate is not an alarm")
    func restingWithACurrentHeartRateIsNotAnAlarm() {
        // Sitting still for two and a half hours. The watch never left the
        // wrist — which is precisely why the heart rate is three minutes old.
        let assessment = detector.assess(
            lastHeartRate: Self.afternoon.addingTimeInterval(-3 * 60),
            lastChargingState: false,
            lastStepSample: Self.afternoon.addingTimeInterval(-150 * 60),
            now: Self.afternoon
        )

        #expect(assessment.state == .worn,
                "a three-minute-old heart rate proves the watch is on; got \(assessment.state) — \(assessment.reason)")
    }

    @Test("the morning before the first steps is not an alarm")
    func theMorningBeforeTheFirstStepsIsNotAnAlarm() {
        // 07:35, watch put back on after the night. Heart rate resumed with the
        // wrist; the last step of the day is still last night's.
        let morning = Self.at(hour: 7, minute: 35)

        let assessment = detector.assess(
            lastHeartRate: morning.addingTimeInterval(-5 * 60),
            lastChargingState: false,
            lastStepSample: Self.at(hour: 23, daysAgo: 1),
            now: morning
        )

        #expect(assessment.state == .worn,
                "the first steps of the day cannot have happened yet; got \(assessment.state) — \(assessment.reason)")
    }

    @Test("stillness is still reported, just not as removal")
    func stillnessIsStillReported() {
        // The observation is worth keeping — it is only the conclusion that was
        // wrong. Dropping the step signal entirely would lose real information.
        let assessment = detector.assess(
            lastHeartRate: Self.afternoon.addingTimeInterval(-3 * 60),
            lastChargingState: false,
            lastStepSample: Self.afternoon.addingTimeInterval(-150 * 60),
            now: Self.afternoon
        )

        #expect(assessment.state == .worn)
        #expect(assessment.reason.lowercased().contains("no movement"),
                "the reason should name the stillness it noticed, not just say all is well; got \(assessment.reason)")
    }

    @Test("overnight stillness is not suspicious")
    func overnightStillnessIsIgnored() {
        // 02:00. Asleep, so no steps for six hours — and that is normal.
        let night = Self.at(hour: 2)

        let assessment = detector.assess(
            lastHeartRate: night.addingTimeInterval(-5 * 60),
            lastChargingState: false,
            lastStepSample: night.addingTimeInterval(-6 * 3600),
            now: night
        )

        #expect(assessment.state == .worn)
    }

    // MARK: - The genuine detections, which must keep working

    @Test("a watch on its charger is off the wrist")
    func chargingIsDecisive() {
        // Charging outranks everything, even a heart rate from a minute ago.
        let assessment = detector.assess(
            lastHeartRate: Self.afternoon.addingTimeInterval(-60),
            lastChargingState: true,
            lastStepSample: Self.afternoon.addingTimeInterval(-60),
            now: Self.afternoon
        )

        #expect(assessment.state == .likelyOff)
    }

    @Test("a heart-rate gap longer than the threshold means off the wrist")
    func staleHeartRateMeansOff() {
        let assessment = detector.assess(
            lastHeartRate: Self.afternoon.addingTimeInterval(-(WearDetector.heartRateGap + 60)),
            lastChargingState: false,
            lastStepSample: Self.afternoon.addingTimeInterval(-60),
            now: Self.afternoon
        )

        #expect(assessment.state == .likelyOff)
    }

    @Test("a heart rate inside the threshold is still worn")
    func freshHeartRateIsWorn() {
        let assessment = detector.assess(
            lastHeartRate: Self.afternoon.addingTimeInterval(-(WearDetector.heartRateGap - 60)),
            lastChargingState: false,
            lastStepSample: Self.afternoon.addingTimeInterval(-60),
            now: Self.afternoon
        )

        #expect(assessment.state == .worn)
    }

    @Test("with no heart rate at all the honest answer is unknown")
    func noHeartRateIsUnknown() {
        // Not `likelyOff`: a missing heart rate is equally consistent with the
        // caregiver never having granted Health access. Claiming the watch is
        // off would be a guess, and this app does not guess.
        let assessment = detector.assess(
            lastHeartRate: nil,
            lastChargingState: false,
            lastStepSample: Self.afternoon.addingTimeInterval(-4 * 3600),
            now: Self.afternoon
        )

        #expect(assessment.state == .unknown)
    }

    @Test("a stale charging flag is ignored")
    func staleChargingFlagIsIgnored() {
        // `AppState` only passes the charging flag through while it is current,
        // so `false` here must not be read as "definitely not charging" — the
        // heart rate still decides.
        let assessment = detector.assess(
            lastHeartRate: Self.afternoon.addingTimeInterval(-3 * 60),
            lastChargingState: false,
            lastStepSample: nil,
            now: Self.afternoon
        )

        #expect(assessment.state == .worn)
    }

    @Test("a missing step sample does not change the answer")
    func missingStepSampleIsHarmless() {
        let assessment = detector.assess(
            lastHeartRate: Self.afternoon.addingTimeInterval(-3 * 60),
            lastChargingState: nil,
            lastStepSample: nil,
            now: Self.afternoon
        )

        #expect(assessment.state == .worn)
    }

    @Test("the assessment always carries the heart rate it used")
    func assessmentCarriesItsEvidence() {
        let last = Self.afternoon.addingTimeInterval(-3 * 60)
        let assessment = detector.assess(
            lastHeartRate: last,
            lastChargingState: false,
            lastStepSample: nil,
            now: Self.afternoon
        )

        #expect(assessment.lastHeartRate == last)
    }

    // MARK: - Waking hours

    @Test("the waking window is 07:00 up to but not including 22:00")
    func wakingWindowBoundaries() {
        func state(at date: Date) -> WearAssessment.State {
            detector.assess(lastHeartRate: date.addingTimeInterval(-3 * 60),
                            lastChargingState: false,
                            lastStepSample: date.addingTimeInterval(-5 * 3600),
                            now: date).state
        }

        // 06:59 is outside the window, so long stillness is not read as removal.
        #expect(state(at: Self.at(hour: 6, minute: 59)) == .worn)
        // 07:00 is inside it — and still worn, because the heart rate is fresh.
        #expect(state(at: Self.at(hour: 7)) == .worn)
        // 21:59 inside, 22:00 outside.
        #expect(state(at: Self.at(hour: 21, minute: 59)) == .worn)
        #expect(state(at: Self.at(hour: 22)) == .worn)
    }
}
