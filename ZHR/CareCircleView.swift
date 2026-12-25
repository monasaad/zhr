//
//  CareCircleView.swift
//  ZHR
//
//  Who else needs to know, what has gone wrong, and what to hand over.
//
//  On the question of more than one supervisor: an Apple Watch pairs with
//  exactly one iPhone, and that pairing is managed by the system. No app can
//  change it. So the honest design is one iPhone as the watch's owner and
//  everyone else as subscribers — which needs a shared store, because there is
//  no server here. The CloudKit path below is what turns this from a list on
//  one phone into a circle that actually shares.
//

import SwiftUI

struct CareCircleView: View {

    @EnvironmentObject private var app: AppState
    @State private var isAddingCaregiver = false
    @State private var isAddingZone = false

    var body: some View {
        NavigationStack {
            List {
                familySection
                safeZonesSection
                handoffSection
                alertsSection
                reportSection
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Palette.page.ignoresSafeArea())
            .navigationTitle("Circle")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $isAddingCaregiver) { AddCaregiverSheet() }
            .sheet(isPresented: $isAddingZone) { AddSafeZoneSheet() }
        }
    }

    // MARK: Family

    private var familySection: some View {
        Section {
            if app.caregivers.isEmpty {
                Text("No one else is listed yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .cardRowBackground()
            } else {
                ForEach(app.caregivers) { caregiver in
                    CaregiverRow(caregiver: caregiver) { app.makePrimary(caregiver.id) }
                        .cardRowBackground()
                }
                .onDelete(perform: deleteCaregivers)
            }

            Button {
                isAddingCaregiver = true
            } label: {
                Label("Add someone", systemImage: "person.badge.plus")
            }
            .cardRowBackground()
        } header: {
            Text("Care circle")
        } footer: {
            Text("Tap a name to make that person the first point of contact. "
                 + "An Apple Watch pairs with one iPhone only, so a second iPhone cannot "
                 + "take over the watch — it joins as a subscriber instead, which needs the "
                 + "shared iCloud store described below.")
        }
    }

    private func deleteCaregivers(at offsets: IndexSet) {
        for index in offsets {
            app.deleteCaregiver(app.caregivers[index].id)
        }
    }

    // MARK: Safe zones

    private var safeZonesSection: some View {
        Section {
            if !app.safeZones.isEmpty {
                zoneStatusRow
            }

            if app.safeZones.isEmpty {
                Text("No safe zones yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .cardRowBackground()
            } else {
                ForEach(app.safeZones) { zone in
                    SafeZoneRow(zone: zone)
                        .cardRowBackground()
                }
                .onDelete(perform: deleteZones)
            }

            Button {
                isAddingZone = true
            } label: {
                Label("Add a safe zone", systemImage: "plus.circle")
            }
            .cardRowBackground()
        } header: {
            Text("Safe zones")
        } footer: {
            Text("ZHR warns you when the watch reports a position outside every zone for "
                 + "longer than \(Fmt.duration(hours: SafeZoneGuard.confirmation / 3600)). "
                 + "It needs a trustworthy fix to decide, so a weak signal never raises "
                 + "an alarm.")
        }
    }

    /// The one-line answer to "is she where she should be?".
    ///
    /// Shown even when all is well, so the caregiver can see the feature working
    /// instead of having to read the absence of an alert as a good sign.
    private var zoneStatusRow: some View {
        Label(statusText, systemImage: statusIcon)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(statusTint)
            .cardRowBackground()
    }

    private var statusText: String {
        switch app.zoneVerdict {
        case .inside:  return "Inside a safe zone"
        case .outside: return "Outside every safe zone"
        case .unknown: return "Waiting for a position fix"
        }
    }

    private var statusIcon: String {
        switch app.zoneVerdict {
        case .inside:  return "checkmark.circle.fill"
        case .outside: return "exclamationmark.triangle.fill"
        case .unknown: return "questionmark.circle.fill"
        }
    }

    private var statusTint: Color {
        switch app.zoneVerdict {
        case .inside:  return Palette.ok
        case .outside: return Palette.critical
        case .unknown: return .secondary
        }
    }

    private func deleteZones(at offsets: IndexSet) {
        for index in offsets {
            app.deleteSafeZone(app.safeZones[index].id)
        }
    }

    // MARK: Handoff

    private var handoffSection: some View {
        Section {
            ShareLink(item: app.handoffMessage()) {
                Label("Send an update to the family", systemImage: "square.and.arrow.up")
            }
            .cardRowBackground()
        } header: {
            Text("Hand over")
        } footer: {
            Text("Sends a plain-text summary — last position, battery, whether the watch "
                 + "is being worn, and anything unconfirmed — through any app on this iPhone.")
        }
    }

    // MARK: Alerts

    private var alertsSection: some View {
        Section {
            if app.alerts.isEmpty {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Nothing needs attention")
                            .font(.subheadline.weight(.medium))
                        Text("ZHR raises an alert here when the battery is nearly flat, the "
                             + "watch stops being worn, a position goes stale, or a task is "
                             + "not confirmed.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "checkmark.shield.fill")
                        .foregroundStyle(Palette.ok)
                }
                .cardRowBackground()
            } else {
                ForEach(app.alerts) { alert in
                    AlertRow(alert: alert)
                        .cardRowBackground()
                }
            }
        } header: {
            Text("Alerts")
        }
    }

    // MARK: Report

    private var reportSection: some View {
        Section {
            NavigationLink {
                ReportView()
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Doctor-ready 24-hour report")
                            .font(.subheadline.weight(.medium))
                        Text("A PDF of the last day: activity, heart, mobility, battery, "
                             + "position and care adherence.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "doc.text.fill")
                        .foregroundStyle(Palette.accent)
                }
            }
            .cardRowBackground()
        } header: {
            Text("Appointments")
        }
    }
}

// MARK: - Rows

private struct CaregiverRow: View {

    let caregiver: Caregiver
    let makePrimary: () -> Void

    var body: some View {
        Button(action: makePrimary) {
            HStack(spacing: 12) {
                Image(systemName: caregiver.isPrimary ? "star.fill" : "person.fill")
                    .font(.subheadline)
                    .foregroundStyle(caregiver.isPrimary ? Palette.caution : Color.secondary)
                    .frame(width: 26)

                VStack(alignment: .leading, spacing: 2) {
                    Text(caregiver.name)
                        .font(.body)
                        .foregroundStyle(.primary)

                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 0)

                if caregiver.isPrimary {
                    StatusPill(icon: "star.fill", text: "First call", tint: Palette.caution)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(caregiver.name)
        .accessibilityValue(caregiver.isPrimary ? "First point of contact" : "Not first point of contact")
    }

    private var subtitle: String {
        [caregiver.relation, caregiver.phone]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

private struct AlertRow: View {

    let alert: CareAlert

    private var icon: String {
        switch alert.kind {
        case .batteryLow:     return "battery.25percent"
        case .watchOff:       return "applewatch.slash"
        case .staleLocation:  return "clock.badge.exclamationmark"
        case .reminderMissed: return "checklist.unchecked"
        case .geofenceExit:   return "figure.walk.departure"
        }
    }

    private var tint: Color {
        switch alert.kind {
        case .batteryLow, .watchOff: return Palette.caution
        case .staleLocation, .reminderMissed, .geofenceExit: return Palette.critical
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(tint)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 2) {
                Text(alert.title)
                    .font(.subheadline.weight(.medium))
                Text(alert.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            Text(Fmt.ago(alert.date))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Add

private struct AddCaregiverSheet: View {

    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var relation = ""
    @State private var phone = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .textContentType(.name)
                        .textInputAutocapitalization(.words)
                    TextField("Relationship (optional)", text: $relation)
                        .textInputAutocapitalization(.words)
                    TextField("Phone (optional)", text: $phone)
                        .textContentType(.telephoneNumber)
                        .keyboardType(.phonePad)
                } footer: {
                    Text("Stored on this iPhone. Sending an update to the family goes through "
                         + "your own Messages or Mail — ZHR has no server and uploads nothing.")
                }
            }
            .navigationTitle("Add someone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        app.addCaregiver(name: name, relation: relation, phone: phone)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - Safe zone rows

private struct SafeZoneRow: View {

    let zone: SafeZone

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "mappin.and.ellipse")
                .font(.subheadline)
                .foregroundStyle(Palette.accent)
                .frame(width: 26)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(zone.name)
                    .font(.body)
                Text("Radius \(Fmt.distance(meters: zone.radiusMeters))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AddSafeZoneSheet: View {

    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var name = "Home"
    @State private var radius: Double = 300

    private static let radii: [Double] = [100, 300, 500, 1_000]

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var latest: LocationSample? { app.history.latest }

    /// A fix can only centre a zone if it actually placed the device.
    /// CoreLocation reports a negative accuracy when it could not, and the watch
    /// forwards that value unchanged.
    private var usableCentre: LocationSample? {
        guard let latest, latest.horizontalAccuracy > 0, latest.point.isValid else { return nil }
        return latest
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .textInputAutocapitalization(.words)

                    Picker("Radius", selection: $radius) {
                        ForEach(Self.radii, id: \.self) { value in
                            Text(Fmt.distance(meters: value)).tag(value)
                        }
                    }
                } header: {
                    Text("Zone")
                } footer: {
                    Text("One circle per place the person should stay. A radius that covers "
                         + "the garden is more useful than a tight one, because an alert that "
                         + "fires in the garden is an alert you will learn to ignore.")
                }

                Section {
                    if let centre = usableCentre {
                        DetailRow(label: "Centre",
                                  value: String(format: "%.5f, %.5f",
                                                centre.point.latitude, centre.point.longitude))
                        DetailRow(label: "From a fix", value: Fmt.ago(centre.timestamp))

                        if centre.horizontalAccuracy > SafeZoneGuard.trustedAccuracy {
                            Text("That fix was \(Fmt.distance(meters: centre.horizontalAccuracy)) "
                                 + "out, so the centre may be off by about that much.")
                                .font(.footnote)
                                .foregroundStyle(Palette.caution)
                        }
                    } else {
                        Text("No usable position yet. A zone is centred on the watch's most "
                             + "recent fix, so ask for a position first.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Centre")
                } footer: {
                    Text("A new zone is centred on the watch's most recent position.")
                }
            }
            .navigationTitle("Add a zone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        guard let centre = usableCentre else { return }
                        app.addSafeZone(name: trimmedName,
                                        centre: centre.point,
                                        radiusMeters: radius)
                        dismiss()
                    }
                    .disabled(trimmedName.isEmpty || usableCentre == nil)
                }
            }
        }
    }
}
