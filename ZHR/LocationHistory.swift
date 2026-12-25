//
//  LocationHistory.swift
//  ZHR
//
//  The last 24 hours of position reports.
//
//  Keeping history — rather than only the newest fix — is what makes three
//  things possible: the staleness warning, the trail in the doctor report, and
//  safe re-delivery. A queued background transfer and an instant message can
//  arrive in either order, so every sample carries a monotonic sequence number
//  and anything older than what we already hold is discarded.
//

import Foundation

nonisolated struct LocationHistory {

    private(set) var samples: [LocationSample] = []
    private(set) var lastSequence: Int = 0

    /// One day of trail. Enough for the doctor report, small enough to persist cheaply.
    static let retention: TimeInterval = 24 * 60 * 60

    /// Hard cap so an offline stretch can never grow the store without bound.
    static let maximumCount = 2_000

    var latest: LocationSample? { samples.last }

    /// Records a sample. Returns `false` for duplicates and out-of-order arrivals,
    /// which are expected rather than exceptional.
    @discardableResult
    mutating func add(_ sample: LocationSample) -> Bool {
        guard sample.sequence > lastSequence else { return false }
        lastSequence = sample.sequence
        samples.append(sample)
        samples.sort { $0.timestamp < $1.timestamp }
        prune()
        return true
    }

    /// Seeds `lastSequence` from persisted state so a relaunch cannot replay old
    /// deliveries as if they were new.
    mutating func adopt(sequence: Int) {
        lastSequence = max(lastSequence, sequence)
    }

    mutating func prune(now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Self.retention)
        samples.removeAll { $0.timestamp < cutoff }
        if samples.count > Self.maximumCount {
            samples.removeFirst(samples.count - Self.maximumCount)
        }
    }

    /// How far back the trail actually reaches. Used to label the report honestly.
    var coveredSpan: TimeInterval {
        guard let first = samples.first, let last = samples.last else { return 0 }
        return last.timestamp.timeIntervalSince(first.timestamp)
    }
}
