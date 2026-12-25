//
//  HealthView.swift
//  ZHR
//
//  The readings, the battery forecast, and whether the watch is on a wrist.
//
//  Every value here comes from HealthKit on the paired iPhone — the watch
//  writes its measurements into that store automatically, so nothing is fetched
//  over the watch link. A measurement HealthKit does not hold is shown as
//  "No reading" and never as a zero.
//

import SwiftUI
import Charts

struct HealthView: View {

    @EnvironmentObject private var app: AppState

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Metrics.stack) {
                    if app.healthAccessNeedsRequest {
                        PermissionCard()
                    } else {
                        ReadingsSection()
                    }

                    WearCard()
                    BatteryCard()
                }
                .padding(Metrics.gutter)
            }
            .background(Palette.page.ignoresSafeArea())
            .navigationTitle("Health")
            .refreshable { await app.loadHealth() }
            .task { await app.loadHealth() }
        }
    }
}

// MARK: - Permission

private struct PermissionCard: View {

    @EnvironmentObject private var app: AppState

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Metrics.stack) {
                SectionHeader(title: "Health access",
                              subtitle: "ZHR reads steps, heart rate, sleep and walking "
                                      + "steadiness from Health. It never writes.")

                // This card is only built while HealthKit still has a sheet to
                // show, so the button always has something to do. Once the
                // sheet has been answered — granted or declined — HealthKit
                // will not raise it again, and a button offering to ask would
                // be promising an action that cannot happen.
                PrimaryButton(title: "Allow Health access",
                              icon: "heart.text.square",
                              isEnabled: !app.isRefreshingHealth) {
                    Task { await app.requestHealthAccess() }
                }

                Text("If the prompt does not appear, open the Settings app, find Health, "
                     + "then Data Access & Devices.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Readings

private struct ReadingsSection: View {

    @EnvironmentObject private var app: AppState

    private var readings: [Reading] {
        let health = app.health
        return [
            Reading(title: "Steps",
                    value: health.steps.map { String($0) } ?? "No reading",
                    icon: "figure.walk",
                    tint: Palette.accent,
                    caption: "Today"),

            Reading(title: "Distance",
                    value: health.distanceMeters.map { Fmt.distance(meters: $0) } ?? "No reading",
                    icon: "point.topleft.down.to.point.bottomright.curvepath",
                    tint: Palette.accent,
                    caption: "Today"),

            Reading(title: "Heart rate",
                    value: health.heartRate.map { String(format: "%.0f bpm", $0) } ?? "No reading",
                    icon: "heart.fill",
                    tint: Palette.critical,
                    caption: health.heartRateRecordedAt.map { "Last recorded \(Fmt.ago($0))" }),

            Reading(title: "Resting heart rate",
                    value: health.restingHeartRate.map { String(format: "%.0f bpm", $0) } ?? "No reading",
                    icon: "heart.circle",
                    tint: Palette.critical,
                    caption: "7-day average"),

            Reading(title: "Heart-rate variability",
                    value: health.heartRateVariability.map { String(format: "%.0f ms", $0) } ?? "No reading",
                    icon: "waveform.path.ecg",
                    tint: Palette.accent,
                    caption: "7-day average"),

            Reading(title: "Blood oxygen",
                    value: health.oxygenSaturation.map { Fmt.percent($0) } ?? "No reading",
                    icon: "drop.fill",
                    tint: Palette.accent,
                    caption: "24-hour average"),

            Reading(title: "Sleep",
                    value: health.sleepHours.map { Fmt.duration(hours: $0) } ?? "No reading",
                    icon: "bed.double.fill",
                    tint: Palette.accent,
                    caption: "Last 24 hours"),

            Reading(title: "Walking steadiness",
                    value: health.walkingSteadiness.map { Fmt.percent($0) } ?? "No reading",
                    icon: "figure.walk.motion",
                    tint: Palette.caution,
                    caption: "Apple's fall-risk estimate")
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.stack) {
            SectionHeader(title: "Readings",
                          subtitle: app.health.isEmpty
                              ? "Nothing has been recorded yet."
                              : "Updated \(Fmt.ago(app.health.updatedAt)).")

            LazyVGrid(columns: [GridItem(.flexible(), spacing: Metrics.stack),
                                GridItem(.flexible(), spacing: Metrics.stack)],
                      spacing: Metrics.stack) {
                ForEach(readings) { reading in
                    MetricCard(title: reading.title,
                               value: reading.value,
                               icon: reading.icon,
                               tint: reading.tint,
                               caption: reading.caption)
                }
            }
        }
    }

    private struct Reading: Identifiable {
        var id: String { title }
        let title: String
        let value: String
        let icon: String
        let tint: Color
        let caption: String?
    }
}

// MARK: - Wear

/// The answer to "is the watch actually on her wrist?", with the evidence.
private struct WearCard: View {

    @EnvironmentObject private var app: AppState

    private var tint: Color {
        switch app.wear.state {
        case .worn:      return Palette.ok
        case .likelyOff: return Palette.caution
        case .unknown:   return .secondary
        }
    }

    private var headline: String {
        switch app.wear.state {
        case .worn:      return "On the wrist"
        case .likelyOff: return "Probably not being worn"
        case .unknown:   return "Not enough data yet"
        }
    }

    private var icon: String {
        switch app.wear.state {
        case .worn:      return "checkmark.circle.fill"
        case .likelyOff: return "exclamationmark.triangle.fill"
        case .unknown:   return "questionmark.circle.fill"
        }
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Watch on wrist")

                Label(headline, systemImage: icon)
                    .font(.headline)
                    .foregroundStyle(tint)

                Text(app.wear.reason)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Apple Watch records heart rate and movement only while it is being "
                     + "worn, so ZHR infers this from how fresh those readings are. There is "
                     + "no direct on-wrist sensor reading available to apps.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Battery guardian

private struct BatteryCard: View {

    @EnvironmentObject private var app: AppState

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Battery guardian",
                              subtitle: "Learns how fast the watch drains and says when it "
                                      + "will go dark, while there is still time to charge it.")

                if let forecast = app.forecast {
                    ForecastSummary(forecast: forecast)

                    if app.batterySamples.count > 1 {
                        BatteryChart(samples: app.batterySamples)
                            .frame(height: 120)
                            .padding(.top, 4)
                    }

                    if let rate = drainRate {
                        DetailRow(label: "Drain rate",
                                  value: String(format: "%.1f%% per hour", rate),
                                  icon: "arrow.down.right",
                                  tint: rate >= BatteryGuardian.fastDrainPerHour
                                      ? Palette.caution : Palette.ok)
                    }
                } else {
                    Text("No battery reading has arrived yet. ZHR receives one with every "
                         + "position report from the watch.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var drainRate: Double? {
        guard let forecast = app.forecast, !forecast.isCharging else { return nil }
        guard let hours = forecast.hoursRemaining, hours > 0 else { return nil }
        return forecast.level * 100 / hours
    }
}

private struct ForecastSummary: View {

    let forecast: BatteryForecast

    private var tint: Color {
        if forecast.isCharging { return Palette.ok }
        guard let hours = forecast.hoursRemaining else { return .secondary }
        return hours <= BatteryGuardian.warningHours ? Palette.critical : Palette.ok
    }

    private var headline: String {
        if forecast.isCharging { return "Charging" }
        guard let hours = forecast.hoursRemaining else { return "Measuring the drain rate" }
        return "About \(Fmt.duration(hours: hours)) left"
    }

    private var detail: String {
        switch forecast.confidence {
        case .learning:
            return "Still learning. A forecast needs about 45 minutes of readings."
        case .estimating:
            return "Based on a short window, so treat it as approximate."
        case .reliable:
            return "Based on several hours of readings."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.percent(forecast.level))
                    .font(.largeTitle.weight(.semibold))
                    .monospacedDigit()
                Spacer(minLength: Metrics.tight)
                StatusPill(icon: "bolt.fill", text: headline, tint: tint)
            }

            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)

            Text("Last reading \(Fmt.ago(forecast.updatedAt)).")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct BatteryChart: View {

    let samples: [BatterySample]

    var body: some View {
        Chart(samples, id: \.timestamp) { sample in
            AreaMark(x: .value("Time", sample.timestamp),
                     y: .value("Battery", sample.level * 100))
                .foregroundStyle(Palette.accent.opacity(0.15))

            LineMark(x: .value("Time", sample.timestamp),
                     y: .value("Battery", sample.level * 100))
                .foregroundStyle(Palette.accent)
                .interpolationMethod(.monotone)
        }
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(values: [0, 50, 100]) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let percent = value.as(Int.self) {
                        Text("\(percent)%")
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.hour())
            }
        }
        .accessibilityLabel("Watch battery over the last 24 hours")
    }
}
