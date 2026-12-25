//
//  ReportBuilderTests.swift
//  ZHRTests
//
//  The report is the artefact that leaves the phone — it is printed, handed to
//  a neurologist and read as fact. So it is tested by rendering a real PDF and
//  reading the text back out, rather than by inspecting the drawing code.
//
//  `PDFDocument.string` is what makes this possible: the assertions below are on
//  what a reader would actually see on the page.
//
//  `alertsOutsideThePeriodAreExcluded` pins a real defect. `AppState.alerts`
//  holds the conditions active *now*, and one can stay active for days, so the
//  section could print a three-day-old date inside a document titled
//  "A 24-hour record". Care tasks were already scoped to the period; alerts
//  were not.
//

import Foundation
import PDFKit
import Testing
@testable import ZHR

@Suite("ReportBuilder")
struct ReportBuilderTests {

    private static let now = Date(timeIntervalSinceReferenceDate: 700_000_000)

    private static let period = DateInterval(start: now.addingTimeInterval(-24 * 3600),
                                             end: now)

    private static func input(alerts: [CareAlert] = [],
                              trail: [LocationSample] = [],
                              reminders: [Reminder] = [],
                              health: HealthSnapshot = .empty) -> ReportBuilder.Input {
        ReportBuilder.Input(
            patientName: "Test Patient",
            period: period,
            health: health,
            trail: trail,
            reminders: reminders,
            alerts: alerts,
            battery: nil,
            wear: WearAssessment(state: .worn,
                                 reason: "Heart rate and movement are current.",
                                 lastHeartRate: now)
        )
    }

    /// Renders the report and returns the text a reader would see.
    private static func reportText(_ input: ReportBuilder.Input) throws -> String {
        let data = ReportBuilder.makePDF(input)
        #expect(data.starts(with: Array("%PDF".utf8)), "the renderer must emit a PDF")
        let document = try #require(PDFDocument(data: data), "PDFKit must be able to open it")
        #expect(document.pageCount >= 1)
        return try #require(document.string)
    }

    private static func sample(sequence: Int, at date: Date) -> LocationSample {
        LocationSample(sequence: sequence,
                       point: GeoPoint(latitude: 26.4207, longitude: 50.0888),
                       timestamp: date,
                       horizontalAccuracy: 12,
                       batteryLevel: 0.8,
                       isCharging: false)
    }

    // MARK: - It renders

    @Test("a report with nothing recorded still renders")
    func emptyReportRenders() throws {
        // The likeliest crash in a drawing routine is the empty case, and this
        // is the state a brand-new install is in.
        let text = try Self.reportText(Self.input())

        #expect(text.contains("ZHR"))
        #expect(text.contains("Test Patient"))
        #expect(text.contains("No reading"))
        #expect(text.contains("No position reports were received"))
    }

    @Test("a report with a full day of data renders")
    func populatedReportRenders() throws {
        let trail = (0..<60).map {
            Self.sample(sequence: $0, at: Self.now.addingTimeInterval(-Double($0) * 20 * 60))
        }
        let health = HealthSnapshot(updatedAt: Self.now,
                                    steps: 4200,
                                    stepsRecordedAt: Self.now.addingTimeInterval(-600),
                                    distanceMeters: 3100,
                                    heartRate: 71,
                                    heartRateRecordedAt: Self.now.addingTimeInterval(-300),
                                    restingHeartRate: 64,
                                    heartRateVariability: 38,
                                    oxygenSaturation: 0.97,
                                    sleepHours: 6.5,
                                    walkingSteadiness: 0.82)
        let reminders = [
            Reminder(title: "Morning medication",
                     date: Self.now.addingTimeInterval(-6 * 3600),
                     isCompleted: true),
            Reminder(title: "Afternoon medication",
                     date: Self.now.addingTimeInterval(-2 * 3600))
        ]

        let text = try Self.reportText(Self.input(trail: trail, reminders: reminders, health: health))

        #expect(text.contains("4200"))
        #expect(text.contains("97%"), "the oxygen fraction must be shown as a percentage")
        #expect(text.contains("82%"), "walking steadiness is a fraction too")

        // Completed tasks are counted, not listed: the report names only what was
        // *not* confirmed, because that is what a doctor needs to ask about.
        #expect(text.contains("Afternoon medication"))
        #expect(!text.contains("Morning medication"))
    }

    @Test("a long trail is sampled rather than printed in full")
    func longTrailIsSampled() throws {
        let trail = (0..<600).map {
            Self.sample(sequence: $0, at: Self.now.addingTimeInterval(-Double($0) * 2 * 60))
        }

        let text = try Self.reportText(Self.input(trail: trail))

        // 600 fixes must not become 600 rows. The limit is 24, plus the
        // separate "Last position" row, which also prints a coordinate.
        #expect(text.contains("600"), "the count of fixes is still reported")
        let rows = text.components(separatedBy: "26.42070").count - 1
        #expect(rows <= 25, "the sampled trail should hold at most 24 rows, found \(rows)")
        #expect(rows >= 20, "the sampled trail should not be over-trimmed, found \(rows)")
    }

    // MARK: - The period

    @Test("an alert raised outside the period is excluded from the 24-hour record")
    func alertsOutsideThePeriodAreExcluded() throws {
        let inside = CareAlert(kind: .batteryLow,
                               date: Self.now.addingTimeInterval(-2 * 3600),
                               message: "INPERIOD")
        let outside = CareAlert(kind: .watchOff,
                                date: Self.now.addingTimeInterval(-3 * 24 * 3600),
                                message: "OUTPERIOD")

        let text = try Self.reportText(Self.input(alerts: [inside, outside]))

        #expect(text.contains("INPERIOD"), "an alert inside the window belongs in the record")
        #expect(!text.contains("OUTPERIOD"), "an alert from three days ago does not")
    }

    @Test("no alerts in the period means no alerts section")
    func emptyAlertsSectionIsOmitted() throws {
        let outside = CareAlert(kind: .watchOff,
                                date: Self.now.addingTimeInterval(-3 * 24 * 3600),
                                message: "OUTPERIOD")

        let text = try Self.reportText(Self.input(alerts: [outside]))

        #expect(!text.contains("OUTPERIOD"))
        #expect(!text.contains("ALERTS RAISED"), "an empty section must not be drawn")
    }

    @Test("care tasks outside the period are excluded too")
    func remindersOutsideThePeriodAreExcluded() throws {
        let reminders = [
            Reminder(title: "INPERIOD", date: Self.now.addingTimeInterval(-3 * 3600)),
            Reminder(title: "OUTPERIOD", date: Self.now.addingTimeInterval(-3 * 24 * 3600))
        ]

        let text = try Self.reportText(Self.input(reminders: reminders))

        #expect(text.contains("INPERIOD"))
        #expect(!text.contains("OUTPERIOD"))
    }

    // MARK: - The clinical footer

    @Test("the report always states that it is not a diagnosis")
    func disclaimerIsAlwaysPresent() throws {
        // A care app's report must never read as a clinical finding.
        let text = try Self.reportText(Self.input())

        #expect(text.contains("not a medical device"))
        #expect(text.contains("not a diagnosis"))
    }
}
