//
//  HealthReader.swift
//  ZHR
//
//  Real HealthKit queries.
//
//  Every field is optional by design: when HealthKit holds no sample, the UI
//  says "No reading". The previous build sent hardcoded constants here
//  (5000 steps, 72 bpm, 7.5 h sleep, 98% SpO2) and rendered them as the
//  patient's live vitals, which is the one thing a care app must never do.
//
//  HealthKit on the paired iPhone is the system of record — the watch writes
//  its measurements there automatically — so the watch does not ship health
//  values over WatchConnectivity at all. That removes an entire redundant path.
//

import Foundation
import HealthKit

@MainActor
final class HealthReader {

    private let store = HKHealthStore()

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    // MARK: - Authorisation

    private static var readTypes: Set<HKObjectType> {
        let quantities: [HKQuantityTypeIdentifier] = [
            .stepCount,
            .distanceWalkingRunning,
            .heartRate,
            .restingHeartRate,
            .heartRateVariabilitySDNN,
            .oxygenSaturation,
            .appleWalkingSteadiness
        ]
        var types: Set<HKObjectType> =
            Set(quantities.compactMap { HKObjectType.quantityType(forIdentifier: $0) })
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) {
            types.insert(sleep)
        }
        return types
    }

    func requestAuthorization() async -> Bool {
        guard isAvailable else { return false }
        do {
            try await store.requestAuthorization(toShare: [], read: Self.readTypes)
            return true
        } catch {
            return false
        }
    }

    /// Whether HealthKit's permission sheet has already been answered.
    ///
    /// This is the only honest way to know whether asking is still possible.
    /// `.unnecessary` means the sheet has been shown and HealthKit will not show
    /// it again, so a button offering to ask would be offering an action that
    /// cannot happen. `.shouldRequest` means the caregiver has never been asked;
    /// `.unknown` is treated the same way, so the app errs towards offering a
    /// way in rather than silently showing nothing.
    ///
    /// Note that "answered" does not mean "granted". HealthKit deliberately
    /// never reveals a read decision, which is why this cannot be turned into a
    /// granted/denied answer — only into "there is nothing left to ask".
    func accessHasBeenAnswered() async -> Bool {
        guard isAvailable else { return false }
        let status = await withCheckedContinuation { continuation in
            store.getRequestStatusForAuthorization(toShare: [], read: Self.readTypes) { status, _ in
                continuation.resume(returning: status)
            }
        }
        return status == .unnecessary
    }

    /// Reads everything the app displays. Call this on appear and after a sync request.
    func snapshot(now: Date = Date()) async -> HealthSnapshot {
        guard isAvailable else { return .empty }

        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: now)
        let today = HKQuery.predicateForSamples(withStart: startOfDay, end: now,
                                               options: .strictStartDate)
        let last24h = HKQuery.predicateForSamples(withStart: now.addingTimeInterval(-24 * 3600),
                                                  end: now, options: .strictStartDate)
        let last7d = HKQuery.predicateForSamples(withStart: now.addingTimeInterval(-7 * 24 * 3600),
                                                 end: now, options: .strictStartDate)

        let steps = await sum(.stepCount, today)
        // The sum has no date of its own, and the wear assessment needs to know
        // when movement last happened rather than when this query ran.
        let latestStep = await latestQuantity(.stepCount, last24h)
        let distance = await sum(.distanceWalkingRunning, today)
        let latestHeartRate = await latestQuantity(.heartRate, last24h)
        let restingHeartRate = await average(.restingHeartRate, last7d)
        let heartRateVariability = await average(.heartRateVariabilitySDNN, last7d)
        let oxygenSaturation = await average(.oxygenSaturation, last24h)
        let walkingSteadiness = await latestQuantity(.appleWalkingSteadiness, last7d)
        let sleepHours = await sleepDuration(last24h)

        return HealthSnapshot(
            updatedAt: now,
            steps: steps.map { Int($0.rounded()) },
            stepsRecordedAt: latestStep?.date,
            distanceMeters: distance,
            heartRate: latestHeartRate?.value,
            heartRateRecordedAt: latestHeartRate?.date,
            restingHeartRate: restingHeartRate,
            heartRateVariability: heartRateVariability,
            oxygenSaturation: oxygenSaturation,
            sleepHours: sleepHours,
            walkingSteadiness: walkingSteadiness?.value
        )
    }

    // MARK: - Query helpers

    /// Reads a single number from a statistics query, or `nil` when HealthKit
    /// has no samples in range. Returning `nil` rather than zero is deliberate:
    /// zero steps and "no step data" are different facts.
    private func sum(_ identifier: HKQuantityTypeIdentifier,
                     _ predicate: NSPredicate) async -> Double? {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return nil }
        guard let statistics = await statistics(type, options: .cumulativeSum, predicate: predicate),
              let quantity = statistics.sumQuantity() else { return nil }
        return quantity.doubleValue(for: Self.unit(for: identifier))
    }

    private func average(_ identifier: HKQuantityTypeIdentifier,
                         _ predicate: NSPredicate) async -> Double? {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return nil }
        guard let statistics = await statistics(type, options: .discreteAverage, predicate: predicate),
              let quantity = statistics.averageQuantity() else { return nil }
        return quantity.doubleValue(for: Self.unit(for: identifier))
    }

    private func latestQuantity(_ identifier: HKQuantityTypeIdentifier,
                                _ predicate: NSPredicate) async -> (value: Double, date: Date)? {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return nil }
        guard let sample = await latestSample(type, predicate: predicate) as? HKQuantitySample else {
            return nil
        }
        return (sample.quantity.doubleValue(for: Self.unit(for: identifier)), sample.endDate)
    }

    /// Total time asleep in range, from the sleep-analysis categories.
    private func sleepDuration(_ predicate: NSPredicate) async -> Double? {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return nil }
        let samples = await categorySamples(type, predicate: predicate)
        guard !samples.isEmpty else { return nil }

        let asleep: Set<Int> = [
            HKCategoryValueSleepAnalysis.asleepCore.rawValue,
            HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
            HKCategoryValueSleepAnalysis.asleepREM.rawValue,
            HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue
        ]

        var seconds: TimeInterval = 0
        var matched = false
        for sample in samples where asleep.contains(sample.value) {
            seconds += sample.endDate.timeIntervalSince(sample.startDate)
            matched = true
        }
        return matched ? seconds / 3600 : nil
    }

    // MARK: - Store wrappers

    private func statistics(_ type: HKQuantityType,
                            options: HKStatisticsOptions,
                            predicate: NSPredicate) async -> HKStatistics? {
        await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(quantityType: type,
                                          quantitySamplePredicate: predicate,
                                          options: options) { _, result, _ in
                continuation.resume(returning: result)
            }
            store.execute(query)
        }
    }

    private func latestSample(_ type: HKSampleType, predicate: NSPredicate) async -> HKSample? {
        await withCheckedContinuation { continuation in
            let sort = [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: 1,
                                      sortDescriptors: sort) { _, samples, _ in
                continuation.resume(returning: samples?.first)
            }
            store.execute(query)
        }
    }

    private func categorySamples(_ type: HKCategoryType,
                                 predicate: NSPredicate) async -> [HKCategorySample] {
        await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate,
                                      limit: HKObjectQueryNoLimit,
                                      sortDescriptors: nil) { _, samples, _ in
                continuation.resume(returning: samples as? [HKCategorySample] ?? [])
            }
            store.execute(query)
        }
    }

    // MARK: - Units

    private static func unit(for identifier: HKQuantityTypeIdentifier) -> HKUnit {
        switch identifier {
        case .stepCount:
            return .count()
        case .distanceWalkingRunning:
            return .meter()
        case .heartRate, .restingHeartRate:
            return HKUnit.count().unitDivided(by: .minute())
        case .heartRateVariabilitySDNN:
            return HKUnit.secondUnit(with: .milli)
        case .oxygenSaturation, .appleWalkingSteadiness:
            return .percent()
        default:
            return .count()
        }
    }
}
