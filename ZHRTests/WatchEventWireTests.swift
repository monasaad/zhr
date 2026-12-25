//
//  WatchEventWireTests.swift
//  ZHRTests
//
//  The iPhone's half of the watch link: what it makes of a position and a wear
//  report, and what the trail then does with the result.
//
//  This is the receiving end of the format whose sending end is pinned in the
//  watch target. The two halves are written in two different targets, so nothing
//  compares them — a field renamed on one side is not a compile error, it is a
//  position that never reaches the trail. Both sides therefore state the field
//  names as values a test can call.
//
//  `aPositionWithoutABatteryReadingStillDecodes` is the load-bearing test here.
//  The watch leaves the battery level out of a payload rather than inventing one,
//  because a made-up 100% would hide a flat battery — the one failure the battery
//  guardian exists to catch. That honesty only works if this side accepts a
//  position with no level. If the decoder required one, the watch's most careful
//  rule would silently drop every position instead, and the app would show an
//  empty trail with nothing anywhere reporting a fault.
//
//  `LocationHistory` is covered here because it had no tests at all, and it is
//  what decides which fixes are real. A duplicate or an out-of-order arrival has
//  to be refused, or the trail draws the wearer somewhere she has already left —
//  and the doctor report is built from that trail.
//

import Foundation
import Testing
@testable import ZHR

// MARK: - A position from the watch

@Suite("A position from the watch")
struct WatchLocationEventTests {

    private static let fixTaken = Date(timeIntervalSince1970: 1_700_000_000)

    /// Exactly the payload the watch's `WatchPayload.location` builds.
    private static func payload(sequence: Int = 7,
                                latitude: Double = 24.7136,
                                longitude: Double = 46.6753,
                                accuracy: Double? = 12,
                                battery: Double? = nil,
                                charging: Bool? = nil) -> [String: Any] {

        var message: [String: Any] = [
            "evt": "location",
            "seq": sequence,
            "lat": latitude,
            "lon": longitude,
            "ts": fixTaken.timeIntervalSince1970
        ]

        if let accuracy { message["acc"] = accuracy }
        if let battery {
            message["battery"] = battery
            if let charging { message["charging"] = charging }
        }

        return message
    }

    private func sample(_ message: [String: Any]) -> LocationSample? {
        guard case .location(let decoded)? = WatchEventDecoder.event(from: message) else { return nil }
        return decoded
    }

    @Test("A position decodes into a sample with every field")
    func aPositionDecodes() throws {
        let decoded = try #require(sample(Self.payload()))

        #expect(decoded.sequence == 7)
        #expect(decoded.point == GeoPoint(latitude: 24.7136, longitude: 46.6753))
        #expect(decoded.timestamp == Self.fixTaken,
                "the trail was stamped with the moment of arrival rather than the moment of the fix")
        #expect(decoded.horizontalAccuracy == 12)
    }

    /// The watch omits the level rather than inventing one, so this side has to
    /// accept a position without it. Requiring it would turn the watch's most
    /// careful rule into a silent loss of every position.
    @Test("A position with no battery reading still decodes")
    func aPositionWithoutABatteryReadingStillDecodes() throws {
        let decoded = try #require(sample(Self.payload(battery: nil)))

        #expect(decoded.point.isValid)
        #expect(decoded.batteryLevel == nil,
                "an absent battery level was read as a number, which would let a flat watch report a healthy one")
        #expect(decoded.isCharging == nil)
    }

    @Test("A position carries the battery reading when the watch sent one")
    func aPositionCarriesTheBatteryReading() throws {
        let decoded = try #require(sample(Self.payload(battery: 0.35, charging: true)))

        #expect(decoded.batteryLevel == 0.35)
        #expect(decoded.isCharging == true)
    }

    /// A missing accuracy is read as untrustworthy rather than as perfect: the
    /// safe reading of a measurement that was not taken is to distrust it, since
    /// the guard downstream is what stops a stray fix raising the safe-zone alarm.
    @Test("A position with no accuracy is read as untrustworthy")
    func aPositionWithNoAccuracyIsUntrusted() throws {
        let decoded = try #require(sample(Self.payload(accuracy: nil)))

        #expect(decoded.horizontalAccuracy < 0,
                "a missing accuracy was read as a good one, so an unmeasured fix could raise the safe-zone alarm")
    }

    @Test("The unset coordinate is refused")
    func theOriginIsRefused() {
        #expect(sample(Self.payload(latitude: 0, longitude: 0)) == nil)
    }

    @Test("An out-of-range coordinate is refused")
    func anOutOfRangeCoordinateIsRefused() {
        #expect(sample(Self.payload(latitude: 91)) == nil)
    }

    @Test("A position missing a field it needs is refused")
    func anIncompletePositionIsRefused() {
        for field in ["seq", "lat", "lon", "ts"] {
            var message = Self.payload()
            message.removeValue(forKey: field)

            #expect(sample(message) == nil, "a position with no `\(field)` was decoded")
        }
    }
}

// MARK: - A wear report from the watch

@Suite("A wear report from the watch")
struct WatchWearEventTests {

    private func report(_ message: [String: Any]) -> (onWrist: Bool, reason: String)? {
        guard case .wearReported(let onWrist, let reason)? = WatchEventDecoder.event(from: message) else {
            return nil
        }
        return (onWrist, reason)
    }

    @Test("A wear report decodes")
    func aWearReportDecodes() throws {
        let decoded = try #require(report(["evt": "wear",
                                           "onWrist": true,
                                           "reason": "The watch came off its charger."]))

        #expect(decoded.onWrist)
        #expect(decoded.reason == "The watch came off its charger.")
    }

    /// The watch's charging state is its one piece of first-hand evidence about
    /// being worn — nobody wears a watch on its charger — so the inverted reading
    /// has to survive the wire intact.
    @Test("A watch on its charger is read as off the wrist")
    func chargingReadsAsOffTheWrist() throws {
        let decoded = try #require(report(["evt": "wear",
                                           "onWrist": false,
                                           "reason": "The watch is on its charger."]))

        #expect(decoded.onWrist == false,
                "a watch on its charger was read as being worn")
    }

    @Test("A wear report with no reason still decodes")
    func aWearReportWithoutAReasonDecodes() throws {
        let decoded = try #require(report(["evt": "wear", "onWrist": false]))

        #expect(decoded.onWrist == false)
        #expect(decoded.reason.isEmpty)
    }

    /// The wear state is the entire content of the report, so one without it says
    /// nothing and must not be guessed at.
    @Test("A wear report with no state is refused")
    func aWearReportWithoutAStateIsRefused() {
        #expect(report(["evt": "wear", "reason": "Something happened."]) == nil)
    }
}

// MARK: - The trail

@Suite("The trail")
struct LocationHistoryTests {

    /// `LocationHistory` prunes against the real clock, so these fixtures have to
    /// be relative to it rather than to a fixed date. The offsets are what the
    /// assertions are written against, so the suite does not depend on when it
    /// runs — only on how far apart the samples are.
    private static let start = Date()

    private static func sample(_ sequence: Int,
                               at offset: TimeInterval = 0,
                               latitude: Double = 24.7136) -> LocationSample {
        LocationSample(sequence: sequence,
                       point: GeoPoint(latitude: latitude, longitude: 46.6753),
                       timestamp: start.addingTimeInterval(offset),
                       horizontalAccuracy: 10,
                       batteryLevel: nil,
                       isCharging: nil)
    }

    @Test("A position is recorded")
    func aPositionIsRecorded() {
        var history = LocationHistory()

        // Hoisted out of `#expect`: the macro rewrites its expression, and a
        // `mutating` call inside it will not compile.
        let accepted = history.add(Self.sample(1))

        #expect(accepted)
        #expect(history.samples.count == 1)
        #expect(history.lastSequence == 1)
    }

    /// An instant message and a queued background transfer can deliver the same
    /// position twice. Recording it twice would put the wearer in two places.
    @Test("The same position delivered twice is recorded once")
    func aDuplicateIsRefused() {
        var history = LocationHistory()
        _ = history.add(Self.sample(1))

        let accepted = history.add(Self.sample(1, at: 1))

        #expect(accepted == false, "a re-delivered position was recorded a second time")
        #expect(history.samples.count == 1)
    }

    /// The reason every sample carries a sequence number at all. Delivery order
    /// is not arrival order, so the sequence — not the clock — decides what is
    /// new.
    @Test("A position with a lower sequence is refused even when it looks newer")
    func anOlderSequenceIsRefusedEvenWhenItLooksNewer() {
        var history = LocationHistory()
        _ = history.add(Self.sample(5, at: 0))

        let accepted = history.add(Self.sample(4, at: 600))

        #expect(accepted == false,
                "a lower sequence was accepted, so a re-delivered position could move the wearer")
        #expect(history.samples.count == 1)
        #expect(history.lastSequence == 5,
                "an older arrival lowered the sequence, so everything older would be accepted again")
    }

    /// A cached fix is taken earlier and sent later, so it carries a higher
    /// sequence than its own timestamp suggests. It is still new information, and
    /// the trail is ordered by when the wearer was there rather than by when the
    /// message turned up.
    @Test("A cached fix is inserted where it belongs in time")
    func aCachedFixIsInsertedInTimeOrder() {
        var history = LocationHistory()
        _ = history.add(Self.sample(1, at: 600))
        _ = history.add(Self.sample(2, at: 60))

        let times = history.samples.map(\.timestamp)
        #expect(times == times.sorted(), "the trail is not in time order")
        #expect(history.samples.count == 2)
    }

    /// A relaunch must not replay old deliveries as though they were new.
    @Test("A restored sequence stops old deliveries being replayed")
    func anAdoptedSequenceStopsReplay() {
        var history = LocationHistory()
        history.adopt(sequence: 42)

        let accepted = history.add(Self.sample(42))

        #expect(accepted == false, "a position already recorded before the relaunch was replayed as new")
    }

    @Test("The newest position is the last one")
    func theLatestIsTheNewest() {
        var history = LocationHistory()
        _ = history.add(Self.sample(1, at: 0))
        _ = history.add(Self.sample(2, at: 60))

        #expect(history.latest?.sequence == 2)
    }

    /// One day of trail is what the doctor report is built from, so a position
    /// from outside that window must not be counted as part of it.
    @Test("A position older than the retention window is dropped")
    func oldPositionsArePruned() {
        var history = LocationHistory()
        _ = history.add(Self.sample(1, at: 0))
        _ = history.add(Self.sample(2, at: LocationHistory.retention + 60))

        history.prune(now: Self.start.addingTimeInterval(LocationHistory.retention + 60))

        #expect(history.samples.count == 1, "the trail kept a position from outside the retention window")
        #expect(history.latest?.sequence == 2)
    }

    /// An offline stretch must not be able to grow the store without bound.
    @Test("The trail is capped however much arrives")
    func theTrailIsCapped() {
        var history = LocationHistory()
        for sequence in 1...(LocationHistory.maximumCount + 50) {
            _ = history.add(Self.sample(sequence, at: TimeInterval(sequence)))
        }

        #expect(history.samples.count == LocationHistory.maximumCount,
                "the trail grew past its cap, so an offline stretch could grow the store without limit")
    }

    /// The report states how far back the trail reaches, so this has to measure
    /// the data rather than assume a full day was covered.
    @Test("The covered span measures the data, not the window")
    func theCoveredSpanMeasuresTheData() {
        var history = LocationHistory()
        _ = history.add(Self.sample(1, at: 0))
        _ = history.add(Self.sample(2, at: 3600))

        #expect(history.coveredSpan == 3600)
    }

    @Test("An empty trail covers no time")
    func anEmptyTrailCoversNothing() {
        #expect(LocationHistory().coveredSpan == 0)
    }
}
