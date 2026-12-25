//
//  BatteryGuardianTests.swift
//  ZHRTests
//
//  BatteryGuardian's numbers are the whole point of the feature: a caregiver
//  reads "3 hours left" and decides whether to go back for the charger. So the
//  arithmetic is pinned here rather than left to inspection.
//
//  These tests exist because of a real defect. `BatterySample.level` is a 0…1
//  fraction, but `drainPerHour()` was documented as returning percentage points
//  per hour and returned the raw fraction instead; `forecast()` then divided by
//  100 a second time. A watch at 35% reported **338 hours** — fourteen days —
//  and because every consumer compared that against a threshold in hours, the
//  low-battery alert could never fire. It compiled and type-checked perfectly.
//
//  `testForecastIsHoursNotDays` is the one that catches that specific mistake.
//

import Foundation
import Testing
@testable import ZHR

@Suite("BatteryGuardian")
struct BatteryGuardianTests {

    /// A fixed clock, so nothing depends on when the suite runs.
    private static let start = Date(timeIntervalSinceReferenceDate: 700_000_000)

    private static let interval: TimeInterval = 15 * 60

    /// Records a straight-line discharge and returns the guardian plus the
    /// instant of the final reading.
    private static func discharging(from: Double,
                                    to: Double,
                                    count: Int) -> (guardian: BatteryGuardian, now: Date) {
        var g = BatteryGuardian()
        let step = (from - to) / Double(count - 1)
        var t = start
        for i in 0..<count {
            g.record(level: from - Double(i) * step, isCharging: false, at: t)
            if i < count - 1 { t = t.addingTimeInterval(interval) }
        }
        return (g, t)
    }

    /// 24 readings 15 minutes apart, 0.95 → 0.352.
    ///   span  = 23 × 900 s = 20 700 s
    ///   drop  = 0.598 of a battery = 59.8 percentage points
    ///   rate  = 59.8 ÷ (20 700 ÷ 3600) = 10.4 percentage points per hour
    ///   hours = 35.2 ÷ 10.4 = 3.3846
    private static func typical() -> (guardian: BatteryGuardian, now: Date) {
        discharging(from: 0.95, to: 0.352, count: 24)
    }

    // MARK: - Units

    @Test("drain rate is percentage points per hour, not a 0…1 fraction")
    func drainRateIsPercentagePointsPerHour() throws {
        let (g, _) = Self.typical()
        let rate = try #require(g.drainPerHour())

        #expect(abs(rate - 10.4) < 0.001,
                "expected 10.4 percentage points per hour, got \(rate)")

        // The bug returned 0.104. Anything under 1 is a fraction, not a rate.
        #expect(rate > 1.0, "a rate below 1 means the level was never scaled to percentage points")
    }

    @Test("forecast hours follow from the level and the rate")
    func forecastMatchesLevelOverRate() throws {
        let (g, now) = Self.typical()
        let forecast = try #require(g.forecast(now: now))

        #expect(abs(forecast.level - 0.352) < 0.0001)
        let hours = try #require(forecast.hoursRemaining)
        #expect(abs(hours - 3.3846) < 0.01, "expected about 3.38 h, got \(hours)")
    }

    /// The regression guard. A watch battery is measured in hours, never days;
    /// the defect reported 338 h here.
    @Test("a 35% battery is hours away, not days")
    func testForecastIsHoursNotDays() throws {
        let (g, now) = Self.typical()
        let forecast = try #require(g.forecast(now: now))
        let hours = try #require(forecast.hoursRemaining)

        #expect(hours < 12,
                "a watch at 35% draining 10.4 pp/h cannot have \(hours) h left — check the units")
        #expect(hours > 0.5)
    }

    @Test("forecast is self-consistent with level and rate")
    func forecastIsSelfConsistent() throws {
        let (g, now) = Self.typical()
        let forecast = try #require(g.forecast(now: now))
        let rate = try #require(g.drainPerHour())
        let hours = try #require(forecast.hoursRemaining)

        // hours == level-in-percentage-points / rate, to within rounding.
        #expect(abs(hours - (forecast.level * 100 / rate)) < 0.001)
    }

    // MARK: - Thresholds the rest of the app depends on

    @Test("a fast drain clears the caution threshold")
    func fastDrainClearsTheCautionThreshold() throws {
        let (g, _) = Self.typical()
        let rate = try #require(g.drainPerHour())

        // HealthView tints the drain rate with this comparison. When the units
        // were wrong this was 0.104 >= 8.0, which is false, so a fast drain was
        // shown in the calm colour.
        #expect(rate >= BatteryGuardian.fastDrainPerHour)
    }

    @Test("a low battery falls inside the warning window")
    func lowBatteryFallsInsideTheWarningWindow() throws {
        let (g, now) = Self.discharging(from: 0.95, to: 0.20, count: 30)
        let forecast = try #require(g.forecast(now: now))
        let hours = try #require(forecast.hoursRemaining)

        // AppState raises the low-battery alert on this comparison. With the
        // units wrong it compared 338 h against 2 h and never fired.
        #expect(hours <= BatteryGuardian.warningHours,
                "at 20% the alert should be due, got \(hours) h")
    }

    // MARK: - States

    @Test("too little history says so instead of guessing")
    func insufficientHistoryReportsLearning() throws {
        // 3 readings 15 minutes apart = 30 minutes, under the 45-minute minimum.
        let (g, now) = Self.discharging(from: 0.95, to: 0.90, count: 3)
        let forecast = try #require(g.forecast(now: now))

        #expect(g.drainPerHour() == nil)
        #expect(forecast.confidence == .learning)
        #expect(forecast.hoursRemaining == nil)
    }

    @Test("confidence firms up once the window is long enough")
    func confidenceBecomesReliable() throws {
        let (g, now) = Self.typical()          // 5.75 h, past the 3 h mark
        let forecast = try #require(g.forecast(now: now))
        #expect(forecast.confidence == .reliable)
    }

    @Test("charging reports no countdown")
    func chargingReportsNoForecast() throws {
        var g = BatteryGuardian()
        g.record(level: 0.4, isCharging: true, at: Self.start)

        let forecast = try #require(g.forecast(now: Self.start))
        #expect(forecast.isCharging)
        #expect(forecast.hoursRemaining == nil)
    }

    @Test("drain is measured after the last charge, not across it")
    func chargingResetsTheDischargeRun() throws {
        var g = BatteryGuardian()
        var t = Self.start

        // a slow drain
        for i in 0..<10 {
            g.record(level: 0.9 - Double(i) * 0.01, isCharging: false, at: t)
            t = t.addingTimeInterval(Self.interval)
        }
        // plugged in
        g.record(level: 1.0, isCharging: true, at: t)
        t = t.addingTimeInterval(Self.interval)

        // then a fast drain: 0.03 per 15 min = 12 percentage points per hour
        for i in 0..<10 {
            g.record(level: 1.0 - Double(i) * 0.03, isCharging: false, at: t)
            t = t.addingTimeInterval(Self.interval)
        }

        let rate = try #require(g.drainPerHour())
        #expect(abs(rate - 12.0) < 0.001,
                "the pre-charge slow drain leaked into the rate: got \(rate)")
    }

    // MARK: - Ingestion

    @Test("readings that have not moved are dropped")
    func unchangedReadingsAreDropped() throws {
        let (g, now) = Self.discharging(from: 0.80, to: 0.62, count: 10)
        var g2 = g
        let before = g2.samples.count

        // five readings a minute apart at the same level
        for i in 1...5 {
            g2.record(level: 0.62, isCharging: false,
                      at: now.addingTimeInterval(60 * Double(i)))
        }

        #expect(g2.samples.count == before,
                "identical readings within 10 minutes should not be stored")
    }

    @Test("a late reading is inserted in order, not appended")
    func outOfOrderArrivalKeepsTheTimelineSorted() throws {
        var g = BatteryGuardian()
        g.record(level: 0.90, isCharging: false, at: Self.start)
        g.record(level: 0.80, isCharging: false, at: Self.start.addingTimeInterval(1800))
        // belongs between the two
        g.record(level: 0.85, isCharging: false, at: Self.start.addingTimeInterval(900))

        let stamps = g.samples.map(\.timestamp)
        #expect(stamps == stamps.sorted())
        #expect(g.samples.map(\.level) == [0.90, 0.85, 0.80])
    }

    @Test("a level outside 0…1 is clamped")
    func levelIsClamped() throws {
        var g = BatteryGuardian()
        g.record(level: 1.4, isCharging: false, at: Self.start)
        g.record(level: -0.3, isCharging: false, at: Self.start.addingTimeInterval(1800))

        #expect(g.samples.map(\.level) == [1.0, 0.0])
    }
}
