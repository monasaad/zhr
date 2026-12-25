//
//  WearDetector.swift
//  ZHR
//
//  Infers whether the watch is actually on a wrist.
//
//  There is no public "on-wrist" API, so this is an inference — and it always
//  reports the evidence it used, because a caregiver acting on "she may have
//  taken the watch off" deserves to know why we think so.
//
//  Three signals, strongest first:
//    1. Apple Watch only records heart rate while it is on a wrist. A long gap
//       in heart-rate samples is the most reliable indicator.
//    2. A watch sitting on its charger reports a charging battery state.
//    3. The watch's own motion coprocessor stops reporting steps when it is off
//       the wrist — but a resting wrist reports no steps either, so a flat step
//       count can describe stillness, never prove removal.
//

import Foundation

nonisolated struct WearDetector {

    /// Heart rate is sampled continuously while worn, so a gap this long is meaningful.
    static let heartRateGap: TimeInterval = 90 * 60

    /// How long a stretch without steps is worth mentioning. Deliberately not a
    /// threshold for removal — see `assess`.
    static let stillnessGap: TimeInterval = 90 * 60

    /// Outside these hours we do not treat stillness as suspicious.
    static let wakingStartHour = 7
    static let wakingEndHour = 22

    func assess(lastHeartRate: Date?,
                lastChargingState: Bool?,
                lastStepSample: Date?,
                now: Date = Date()) -> WearAssessment {

        // Charging is decisive: nobody wears a watch on its puck.
        if lastChargingState == true {
            return WearAssessment(state: .likelyOff,
                                  reason: "The watch is on its charger.",
                                  lastHeartRate: lastHeartRate)
        }

        guard let lastHeartRate else {
            return WearAssessment(state: .unknown,
                                  reason: "No heart-rate reading yet, so we cannot tell.",
                                  lastHeartRate: nil)
        }

        let gap = now.timeIntervalSince(lastHeartRate)
        if gap > Self.heartRateGap {
            return WearAssessment(state: .likelyOff,
                                  reason: "No heart rate for \(Fmt.duration(hours: gap / 3600)).",
                                  lastHeartRate: lastHeartRate)
        }

        // The heart rate is current, and Apple Watch records it only on a wrist,
        // so the watch is on. A flat step count cannot overturn that: an arm
        // resting in a chair produces no steps either, which is precisely why
        // the heart rate is still current. Reading stillness as removal raised a
        // false "Probably not being worn" alarm — with a notification — every
        // morning before the first steps of the day, and again after any quiet
        // afternoon. So stillness is reported here, never promoted to removal.
        if isWakingHours(now), let lastStepSample {
            let stepGap = now.timeIntervalSince(lastStepSample)
            if stepGap > Self.stillnessGap {
                return WearAssessment(state: .worn,
                                      reason: "On the wrist, but no movement for "
                                             + "\(Fmt.duration(hours: stepGap / 3600)).",
                                      lastHeartRate: lastHeartRate)
            }
        }

        return WearAssessment(state: .worn,
                              reason: "Heart rate and movement are current.",
                              lastHeartRate: lastHeartRate)
    }

    private func isWakingHours(_ date: Date) -> Bool {
        let hour = Calendar.current.component(.hour, from: date)
        return hour >= Self.wakingStartHour && hour < Self.wakingEndHour
    }
}
