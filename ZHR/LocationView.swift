//
//  LocationView.swift
//  ZHR
//
//  Where the patient is, how fresh that answer is, and the trail behind it.
//
//  The freshness of the reading is treated as part of the reading. A position
//  from six hours ago shown next to a green "connected" badge is worse than no
//  position at all, so age is always on screen and an old fix is tinted.
//

import SwiftUI
import MapKit

struct LocationView: View {

    @EnvironmentObject private var app: AppState

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Metrics.stack) {
                    StatusCard()
                    TrailSection()
                }
                .padding(Metrics.gutter)
            }
            .background(Palette.page.ignoresSafeArea())
            .navigationTitle("Location")
        }
    }
}

// MARK: - Status

/// The at-a-glance answer, plus the one action this screen exists for.
private struct StatusCard: View {

    @EnvironmentObject private var app: AppState

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Metrics.stack) {

                VStack(alignment: .leading, spacing: 6) {
                    Text(app.patientName.isEmpty ? "Not named yet" : app.patientName)
                        .font(.title2.weight(.semibold))

                    StatusPill(icon: app.link.icon,
                               text: app.link.title,
                               tint: app.link.canSend ? Palette.ok : Palette.caution)
                }

                Divider()

                VStack(spacing: 12) {
                    DetailRow(label: "Last position",
                              value: lastPositionValue,
                              icon: "mappin.and.ellipse",
                              tint: lastPositionTint)

                    DetailRow(label: "Watch on wrist",
                              value: wearValue,
                              icon: "applewatch",
                              tint: wearTint)

                    DetailRow(label: "Watch battery",
                              value: batteryValue,
                              icon: "battery.100percent",
                              tint: batteryTint)
                }

                Text(app.link.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                PrimaryButton(title: "Ask the watch",
                              icon: "location.circle",
                              isEnabled: app.link.canSend) {
                    app.refreshLocation()
                }

                if !app.link.canSend {
                    Text("Pair an Apple Watch and install ZHR on it to use this.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var lastPositionValue: String {
        guard let latest = app.history.latest else { return "None yet" }
        return Fmt.ago(latest.timestamp)
    }

    private var lastPositionTint: Color {
        guard let latest = app.history.latest else { return .secondary }
        return Date().timeIntervalSince(latest.timestamp) > 2 * 3600 ? Palette.critical : Palette.accent
    }

    private var wearValue: String {
        switch app.wear.state {
        case .worn:      return "Yes"
        case .likelyOff: return "Probably not"
        case .unknown:   return "Unknown"
        }
    }

    private var wearTint: Color {
        switch app.wear.state {
        case .worn:      return Palette.ok
        case .likelyOff: return Palette.caution
        case .unknown:   return .secondary
        }
    }

    private var batteryValue: String {
        guard let forecast = app.forecast else { return "No reading" }
        if forecast.isCharging { return "\(Fmt.percent(forecast.level)) · charging" }
        guard let hours = forecast.hoursRemaining else { return Fmt.percent(forecast.level) }
        return "\(Fmt.percent(forecast.level)) · \(Fmt.duration(hours: hours)) left"
    }

    private var batteryTint: Color {
        guard let forecast = app.forecast, !forecast.isCharging else { return .secondary }
        if let hours = forecast.hoursRemaining, hours <= BatteryGuardian.warningHours {
            return Palette.critical
        }
        return Palette.ok
    }
}

// MARK: - Trail

private struct TrailSection: View {

    @EnvironmentObject private var app: AppState

    var body: some View {
        if app.history.samples.isEmpty {
            Card {
                EmptyState(icon: "map",
                           title: "No position yet",
                           message: "ZHR has not received a position report. Open ZHR on the "
                                  + "watch and tap Ask the watch, or wait for the next one.")
            }
        } else {
            VStack(spacing: Metrics.stack) {
                TrailCard()
                RecentFixesCard()
            }
        }
    }
}

private struct TrailCard: View {

    @EnvironmentObject private var app: AppState

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Trail",
                              subtitle: "The last 24 hours of position reports.")

                TrailMap(samples: app.history.samples)
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                DetailRow(label: "Reports",
                          value: "\(app.history.samples.count)")
                DetailRow(label: "Trail covers",
                          value: Fmt.duration(hours: app.history.coveredSpan / 3600))

                if let best = app.history.samples.min(by: {
                    $0.horizontalAccuracy < $1.horizontalAccuracy
                }), best.horizontalAccuracy > 0 {
                    DetailRow(label: "Best accuracy",
                              value: String(format: "±%.0f m", best.horizontalAccuracy))
                }
            }
        }
    }
}

private struct RecentFixesCard: View {

    @EnvironmentObject private var app: AppState

    /// The trail in words. Five is enough to see a direction of travel without
    /// turning the screen into a log file.
    private static let limit = 5

    private var recent: [LocationSample] {
        Array(app.history.samples.suffix(Self.limit).reversed())
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Most recent",
                              subtitle: "Newest first.")

                ForEach(recent) { sample in
                    HStack(alignment: .firstTextBaseline, spacing: Metrics.tight) {
                        Text(Fmt.time(sample.timestamp))
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                        Spacer(minLength: Metrics.tight)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(String(format: "%.5f, %.5f",
                                        sample.point.latitude, sample.point.longitude))
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if sample.horizontalAccuracy > 0 {
                                Text(String(format: "±%.0f m", sample.horizontalAccuracy))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)

                    if sample.id != recent.last?.id {
                        Divider()
                    }
                }
            }
        }
    }
}

// MARK: - Map

/// The map split across the iOS 17 redesign.
///
/// iOS 17 replaced the whole `Map` initialiser family. Both paths draw the same
/// thing: a trail line and the latest position. The old path uses marker
/// annotations, so it is handed a decimated trail rather than one marker per
/// fix — a thousand markers is a hang, not a map.
///
/// The legacy branch is written inline rather than as a type of its own on
/// purpose: Swift only silences a deprecation warning when the call site is
/// lexically inside an `#available` branch that excludes the deprecating
/// version. A separate `LegacyTrailMap` type would warn on every build against
/// the current SDK, which is exactly the noise this app is meant to avoid.
private struct TrailMap: View {

    let samples: [LocationSample]

    var body: some View {
        if #available(iOS 17.0, *) {
            ModernTrailMap(samples: samples)
        } else {
            Map(coordinateRegion: .constant(TrailRegion.fitting(samples)),
                interactionModes: [.pan, .zoom],
                annotationItems: TrailRegion.markers(from: samples)) { sample in
                MapMarker(coordinate: sample.point.coordinate, tint: Palette.accent)
            }
        }
    }
}

@available(iOS 17.0, *)
private struct ModernTrailMap: View {

    let samples: [LocationSample]

    @State private var camera: MapCameraPosition = .automatic

    var body: some View {
        Map(position: $camera) {
            if samples.count > 1 {
                MapPolyline(coordinates: samples.map(\.point.coordinate))
                    .stroke(Palette.accent,
                            style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }

            if let latest = samples.last {
                Annotation("Latest position", coordinate: latest.point.coordinate) {
                    Circle()
                        .fill(Palette.accent)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                        .shadow(radius: 2)
                }
            }
        }
        .mapControls { MapCompass() }
        .onAppear { camera = .region(TrailRegion.fitting(samples)) }
    }
}

/// Frames a set of fixes with a little breathing room.
enum TrailRegion {

    /// At most this many markers, always including the newest fix.
    private static let markerLimit = 30

    /// Used only when there is nothing to frame; never shown as a real position.
    static let empty = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 24.7136, longitude: 46.6753),
        span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
    )

    static func fitting(_ samples: [LocationSample]) -> MKCoordinateRegion {
        guard let first = samples.first else { return empty }

        var minLatitude = first.point.latitude
        var maxLatitude = minLatitude
        var minLongitude = first.point.longitude
        var maxLongitude = minLongitude

        for sample in samples {
            minLatitude = min(minLatitude, sample.point.latitude)
            maxLatitude = max(maxLatitude, sample.point.latitude)
            minLongitude = min(minLongitude, sample.point.longitude)
            maxLongitude = max(maxLongitude, sample.point.longitude)
        }

        // A single fix has zero span, which renders as maximum zoom. The floor
        // keeps a lone report readable.
        let latitudeDelta = max((maxLatitude - minLatitude) * 1.6, 0.008)
        let longitudeDelta = max((maxLongitude - minLongitude) * 1.6, 0.008)

        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLatitude + maxLatitude) / 2,
                                           longitude: (minLongitude + maxLongitude) / 2),
            span: MKCoordinateSpan(latitudeDelta: latitudeDelta,
                                   longitudeDelta: longitudeDelta)
        )
    }

    /// The trail thinned to at most `markerLimit` fixes, newest always kept.
    static func markers(from samples: [LocationSample]) -> [LocationSample] {
        guard samples.count > markerLimit else { return samples }

        let stride = Double(samples.count - 1) / Double(markerLimit - 1)
        var picked = (0..<markerLimit).map { samples[Int((Double($0) * stride).rounded())] }

        if let latest = samples.last, picked.last?.id != latest.id {
            picked[picked.count - 1] = latest
        }
        return picked
    }
}
