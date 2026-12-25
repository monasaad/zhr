//
//  BatteryGuardian.swift
//  ZHR
//
//  Learns how fast the watch battery drains and predicts when it will go dark.
//
//  The point is to warn while there is still time to act. A caregiver needs
//  "about two hours left" — not "18%" as the watch disappears from the network.
//

import Foundation

nonisolated struct BatteryGuardian {

    private(set) var samples: [BatterySample] = []

    /// A full day of readings is plenty and keeps the persisted blob small.
    static let retention: TimeInterval = 24 * 60 * 60

    /// Below this much history a drain rate is guesswork, so we say so.
    static let minimumSpan: TimeInterval = 45 * 60

    /// Above this much history the estimate is steady enough to trust.
    static let reliableSpan: TimeInterval = 3 * 60 * 60

    /// Warn while there is still time to find a charger.
    static let warningHours: Double = 2.0

    /// Battery percentage points per hour are considered "fast" above this.
    static let fastDrainPerHour: Double = 8.0

    // MARK: Recording

    mutating func record(level: Double, isCharging: Bool, at date: Date) {
        let clamped = min(max(level, 0), 1)

        // Skip readings that have barely moved. Without this, a long idle stretch
        // fills the window with identical values and flattens the drain rate.
        if let last = samples.last,
           abs(last.level - clamped) < 0.005,
           last.isCharging == isCharging,
           date.timeIntervalSince(last.timestamp) < 10 * 60 {
            return
        }

        // Keep the timeline sorted even if a queued sample arrives late.
        if let last = samples.last, date < last.timestamp {
            let index = samples.firstIndex { $0.timestamp > date } ?? samples.count
            samples.insert(BatterySample(timestamp: date, level: clamped, isCharging: isCharging),
                           at: index)
        } else {
            samples.append(BatterySample(timestamp: date, level: clamped, isCharging: isCharging))
        }

        prune(now: date)
    }

    mutating func prune(now: Date = Date()) {
        samples.removeAll { $0.timestamp < now.addingTimeInterval(-Self.retention) }
    }

    // MARK: Analysis

    /// The current unplugged run — everything after the most recent charging sample.
    /// Drain must be measured within one run, or plugging in would look like a recovery.
    private var dischargeRun: [BatterySample] {
        if let lastCharge = samples.lastIndex(where: { $0.isCharging }) {
            let start = samples.index(after: lastCharge)
            guard start < samples.endIndex else { return [] }
            return Array(samples[start...])
        }
        return samples
    }

    /// Percentage points lost per hour, or `nil` when there is not enough history.
    ///
    /// `BatterySample.level` is a 0…1 fraction, so the drop is a fraction too.
    /// It is scaled to percentage points here so that this function, the
    /// `fastDrainPerHour` threshold and the forecast all speak the same unit.
    /// Dividing by 100 again downstream would report a two-week battery.
    func drainPerHour() -> Double? {
        let run = dischargeRun
        guard let first = run.first, let last = run.last else { return nil }
        let span = last.timestamp.timeIntervalSince(first.timestamp)
        guard span >= Self.minimumSpan else { return nil }
        let drop = first.level - last.level          // a 0…1 fraction
        guard drop > 0.01 else { return nil }
        return drop / span * 3600 * 100              // percentage points per hour
    }

    func forecast(now: Date = Date()) -> BatteryForecast? {
        guard let last = samples.last else { return nil }

        guard !last.isCharging else {
            return BatteryForecast(level: last.level, isCharging: true,
                                   hoursRemaining: nil, confidence: .reliable,
                                   updatedAt: last.timestamp)
        }

        let run = dischargeRun
        let span: TimeInterval
        if let first = run.first, let end = run.last {
            span = end.timestamp.timeIntervalSince(first.timestamp)
        } else {
            span = 0
        }

        guard let drain = drainPerHour(), drain > 0.01 else {
            return BatteryForecast(level: last.level, isCharging: false,
                                   hoursRemaining: nil, confidence: .learning,
                                   updatedAt: last.timestamp)
        }

        // `drain` is percentage points per hour; `last.level` is a 0…1 fraction.
        // Convert the level to percentage points so the units match.
        let hours = (last.level * 100) / drain
        return BatteryForecast(level: last.level, isCharging: false,
                               hoursRemaining: hours,
                               confidence: span >= Self.reliableSpan ? .reliable : .estimating,
                               updatedAt: last.timestamp)
    }
}
