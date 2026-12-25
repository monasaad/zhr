//
//  ReportBuilder.swift
//  ZHR
//
//  The 24-hour summary a neurologist or GP can read in a minute.
//
//  Drawn with `UIGraphicsPDFRenderer` rather than a web view or a third-party
//  library: it works offline, has no dependency, and renders identically on
//  every device. The report states plainly what it does and does not know —
//  "No reading" is printed where HealthKit had no sample, never a guess.
//

import Foundation
import UIKit

nonisolated enum ReportBuilder {

    struct Input {
        var patientName: String
        var period: DateInterval
        var health: HealthSnapshot
        var trail: [LocationSample]
        var reminders: [Reminder]
        var alerts: [CareAlert]
        var battery: BatteryForecast?
        var wear: WearAssessment
    }

    private static let pageSize = CGSize(width: 595, height: 842)   // A4 at 72 dpi
    private static let margin: CGFloat = 48
    private static let contentWidth = pageSize.width - margin * 2

    private static let ink = UIColor.label
    private static let muted = UIColor.secondaryLabel
    private static let hairline = UIColor.separator
    private static let accent = UIColor(red: 0.42, green: 0.35, blue: 0.67, alpha: 1)

    // MARK: - Entry point

    static func makePDF(_ input: Input) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize))

        return renderer.pdfData { pdf in
            var y: CGFloat = 0

            func beginPage() {
                pdf.beginPage()
                y = margin
            }

            func ensure(_ height: CGFloat) {
                if y + height > pageSize.height - margin { beginPage() }
            }

            @discardableResult
            func text(_ string: String,
                      font: UIFont,
                      color: UIColor = ink,
                      spacingAfter: CGFloat = 6,
                      indent: CGFloat = 0) -> CGFloat {
                let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
                let width = contentWidth - indent
                let bounding = (string as NSString).boundingRect(
                    with: CGSize(width: width, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attributes,
                    context: nil
                )
                let height = ceil(bounding.height)
                ensure(height + spacingAfter)
                (string as NSString).draw(
                    with: CGRect(x: margin + indent, y: y, width: width, height: height),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attributes,
                    context: nil
                )
                y += height + spacingAfter
                return height
            }

            func section(_ title: String) {
                y += 12
                ensure(26)
                (title.uppercased() as NSString).draw(
                    at: CGPoint(x: margin, y: y),
                    withAttributes: [
                        .font: UIFont.systemFont(ofSize: 10, weight: .bold),
                        .foregroundColor: accent
                    ]
                )
                y += 16
                hairline.setStroke()
                let path = UIBezierPath()
                path.move(to: CGPoint(x: margin, y: y))
                path.addLine(to: CGPoint(x: margin + contentWidth, y: y))
                path.lineWidth = 0.5
                path.stroke()
                y += 8
            }

            /// A key on the left, its value flush right.
            func row(_ label: String, _ value: String) {
                ensure(19)
                (label as NSString).draw(
                    at: CGPoint(x: margin, y: y),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: muted]
                )
                let valueAttributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 11, weight: .medium),
                    .foregroundColor: ink
                ]
                let size = (value as NSString).size(withAttributes: valueAttributes)
                (value as NSString).draw(
                    at: CGPoint(x: margin + contentWidth - size.width, y: y),
                    withAttributes: valueAttributes
                )
                y += 19
            }

            func value(_ optional: Double?, format: String, suffix: String) -> String {
                guard let optional else { return "No reading" }
                return String(format: format, optional) + suffix
            }

            // ---------------------------------------------------------------
            beginPage()

            // Header
            text("ZHR — Care Summary", font: .systemFont(ofSize: 22, weight: .bold), spacingAfter: 4)
            text("A 24-hour record for a clinical appointment.",
                 font: .systemFont(ofSize: 11), color: muted, spacingAfter: 14)

            let patient = input.patientName.isEmpty ? "Not named" : input.patientName
            row("Person", patient)
            row("Period", "\(Fmt.dayAndTime(input.period.start)) → \(Fmt.dayAndTime(input.period.end))")
            row("Generated", Fmt.dayAndTime(Date()))
            row("Position fixes recorded", "\(input.trail.count)")

            // Activity
            section("Activity")
            row("Steps", value(input.health.steps.map(Double.init), format: "%.0f", suffix: ""))
            if let meters = input.health.distanceMeters {
                row("Walking and running distance", Fmt.distance(meters: meters))
            } else {
                row("Walking and running distance", "No reading")
            }
            row("Sleep", value(input.health.sleepHours, format: "%.1f", suffix: " h"))

            // Heart
            section("Heart")
            if let rate = input.health.heartRate {
                let when = input.health.heartRateRecordedAt.map { " (last recorded \(Fmt.time($0)))" } ?? ""
                row("Latest heart rate", String(format: "%.0f bpm", rate) + when)
            } else {
                row("Latest heart rate", "No reading")
            }
            row("Resting heart rate (7-day average)",
                value(input.health.restingHeartRate, format: "%.0f", suffix: " bpm"))
            row("Heart-rate variability (7-day average)",
                value(input.health.heartRateVariability, format: "%.0f", suffix: " ms"))
            row("Blood oxygen (24-hour average)",
                value(input.health.oxygenSaturation.map { $0 * 100 }, format: "%.0f", suffix: "%"))

            // Mobility
            section("Mobility")
            if let steadiness = input.health.walkingSteadiness {
                row("Walking steadiness", Fmt.percent(steadiness))
            } else {
                row("Walking steadiness", "No reading")
            }
            text("Walking steadiness is Apple's fall-risk estimate. Lower values indicate a higher risk.",
                 font: .systemFont(ofSize: 9), color: muted, spacingAfter: 4)

            // Watch
            section("Apple Watch")
            if let forecast = input.battery {
                row("Battery at last report", Fmt.percent(forecast.level))
                if forecast.isCharging {
                    row("Charging", "Yes")
                } else if let hours = forecast.hoursRemaining {
                    row("Estimated remaining", Fmt.duration(hours: hours))
                } else {
                    row("Estimated remaining", "Still learning the drain rate")
                }
            } else {
                row("Battery", "No report yet")
            }
            row("Worn", wearLabel(input.wear.state))
            text(input.wear.reason, font: .systemFont(ofSize: 9), color: muted, spacingAfter: 4)

            // Care tasks
            section("Care tasks")
            let scheduled = input.reminders.filter { $0.date >= input.period.start && $0.date <= input.period.end }
            let completed = scheduled.filter(\.isCompleted)
            row("Scheduled", "\(scheduled.count)")
            row("Confirmed done", "\(completed.count)")
            if !scheduled.isEmpty {
                let adherence = Double(completed.count) / Double(scheduled.count)
                row("Adherence", Fmt.percent(adherence))
            }
            let missed = scheduled.filter { !$0.isCompleted && $0.date < Date() }
            if !missed.isEmpty {
                y += 4
                text("Not confirmed", font: .systemFont(ofSize: 10, weight: .semibold), spacingAfter: 4)
                for reminder in missed.prefix(12) {
                    text("•  \(Fmt.dayAndTime(reminder.date)) — \(reminder.title)",
                         font: .systemFont(ofSize: 10), color: muted, spacingAfter: 2, indent: 8)
                }
            }

            // Position
            section("Position")
            if input.trail.isEmpty {
                text("No position reports were received in this period.",
                     font: .systemFont(ofSize: 11), color: muted, spacingAfter: 6)
            } else {
                let span = input.trail.last!.timestamp.timeIntervalSince(input.trail.first!.timestamp)
                row("Trail covers", Fmt.duration(hours: span / 3600))
                row("Most recent fix", Fmt.dayAndTime(input.trail.last!.timestamp))
                if let latest = input.trail.last {
                    row("Last position", coordinate(latest.point))
                }
                let mostAccurate = input.trail.min { $0.horizontalAccuracy < $1.horizontalAccuracy }
                if let mostAccurate, mostAccurate.horizontalAccuracy > 0 {
                    row("Best accuracy seen", String(format: "±%.0f m", mostAccurate.horizontalAccuracy))
                }
                y += 6
                text("Sampled trail", font: .systemFont(ofSize: 10, weight: .semibold), spacingAfter: 6)
                for sample in sampleEvenly(input.trail, limit: 24) {
                    row("\(Fmt.dayAndTime(sample.timestamp))", coordinate(sample.point))
                }
            }

            // Alerts
            //
            // Scoped to the period, like the care tasks above. `alerts` holds the
            // conditions that are active *now*, and one can stay active for days;
            // printing it unfiltered put a three-day-old date inside a document
            // titled "A 24-hour record". Nothing is lost by filtering, because
            // every alert kind already has its own row above — battery under
            // "Apple Watch", watch-off under "Worn", a stale position under
            // "Position", a missed task under "Care tasks".
            let raised = input.alerts.filter {
                $0.date >= input.period.start && $0.date <= input.period.end
            }
            if !raised.isEmpty {
                section("Alerts raised")
                for alert in raised.prefix(20) {
                    text("•  \(Fmt.dayAndTime(alert.date)) — \(alert.title): \(alert.message)",
                         font: .systemFont(ofSize: 10), color: muted, spacingAfter: 3, indent: 8)
                }
            }

            // Footer
            y += 16
            ensure(50)
            text("ZHR is a family care tool, not a medical device. Readings come from Apple Watch "
                 + "and HealthKit and are provided for information only. Bring this summary to your "
                 + "appointment; it is not a diagnosis and does not replace clinical assessment.",
                 font: .systemFont(ofSize: 9), color: muted, spacingAfter: 0)
        }
    }

    // MARK: - Helpers

    private static func coordinate(_ point: GeoPoint) -> String {
        String(format: "%.5f, %.5f", point.latitude, point.longitude)
    }

    private static func wearLabel(_ state: WearAssessment.State) -> String {
        switch state {
        case .worn:     return "Yes"
        case .likelyOff: return "Probably not"
        case .unknown:  return "Unknown"
        }
    }

    /// Picks at most `limit` samples, always keeping the first and the last.
    private static func sampleEvenly(_ samples: [LocationSample], limit: Int) -> [LocationSample] {
        guard samples.count > limit, limit > 1 else { return samples }
        let stride = Double(samples.count - 1) / Double(limit - 1)
        return (0..<limit).map { index in
            samples[Int((Double(index) * stride).rounded())]
        }
    }
}
