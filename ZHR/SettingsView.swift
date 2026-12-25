//
//  SettingsView.swift
//  ZHR
//
//  Identity, permissions, stored data and the honest small print.
//
//  Permissions are shown as they actually are rather than as they were
//  requested. `requestAuthorization` reports the answer to the prompt, which
//  goes stale the moment someone changes the setting in the Settings app, so
//  this screen re-reads the current state every time it appears.
//

import SwiftUI
import UIKit

struct SettingsView: View {

    @EnvironmentObject private var app: AppState

    @State private var name = ""
    @State private var isConfirmingClear = false

    var body: some View {
        List {
            nameSection
            permissionsSection
            watchSection
            storageSection
            aboutSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Palette.page.ignoresSafeArea())
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = app.patientName }
        .task { await app.refreshNotificationStatus() }
        .confirmationDialog("Clear recorded history?",
                            isPresented: $isConfirmingClear,
                            titleVisibility: .visible) {
            Button("Clear history", role: .destructive) { app.clearRecordedHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the stored position trail and battery readings. Care tasks "
                 + "and the care circle are not affected.")
        }
    }

    // MARK: Name

    private var nameSection: some View {
        Section {
            HStack {
                TextField("Name of the person you care for", text: $name)
                    .textContentType(.name)
                    .textInputAutocapitalization(.words)
                    .onSubmit(save)

                if hasUnsavedName {
                    Button("Save", action: save)
                        .buttonStyle(.borderless)
                        .font(.subheadline.weight(.semibold))
                }
            }
        } header: {
            Text("Person")
        } footer: {
            Text("Used on the watch, in reminders and on the report.")
        }
    }

    private var hasUnsavedName: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != app.patientName
    }

    private func save() {
        app.setPatientName(name)
        name = app.patientName
    }

    // MARK: Permissions

    private var permissionsSection: some View {
        Section {
            HStack {
                Label("Health", systemImage: "heart.text.square")
                Spacer(minLength: Metrics.tight)
                Text(app.healthPermissionGranted ? "Allowed" : "Not allowed")
                    .font(.subheadline)
                    .foregroundStyle(app.healthPermissionGranted ? Palette.ok : Color.secondary)
            }

            HStack {
                Label("Alerts", systemImage: "bell.badge")
                Spacer(minLength: Metrics.tight)
                Text(app.alertsAuthorized ? "On" : "Off")
                    .font(.subheadline)
                    .foregroundStyle(app.alertsAuthorized ? Palette.ok : Color.secondary)
            }

            if !app.alertsAuthorized {
                Button("Turn on alerts") {
                    Task { await app.enableNotifications() }
                }
            }

            Button("Open iOS Settings") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            }
        } header: {
            Text("Permissions")
        } footer: {
            Text("Health access is granted in the Health app. If a reading shows as "
                 + "No reading, check that this app is allowed to read it.")
        }
    }

    // MARK: Watch

    private var watchSection: some View {
        Section {
            DetailRow(label: "Status", value: app.link.title, icon: app.link.icon)
            Text(app.link.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("Apple Watch")
        }
    }

    // MARK: Storage

    private var storageSection: some View {
        Section {
            DetailRow(label: "Position reports", value: "\(app.history.samples.count)")
            DetailRow(label: "Battery readings", value: "\(app.batterySamples.count)")
            DetailRow(label: "Care tasks", value: "\(app.reminders.count)")
            DetailRow(label: "People in the circle", value: "\(app.caregivers.count)")

            Button("Clear recorded history", role: .destructive) {
                isConfirmingClear = true
            }
            .disabled(app.history.samples.isEmpty && app.batterySamples.isEmpty)
        } header: {
            Text("Stored on this iPhone")
        } footer: {
            Text("Position reports are kept for 24 hours. Nothing is uploaded to a server; "
                 + "there is no account and no sign-in.")
        }
    }

    // MARK: About

    private var aboutSection: some View {
        Section {
            DetailRow(label: "Version", value: version)
            DetailRow(label: "Watch app", value: "ZHR for watchOS")
        } header: {
            Text("About")
        } footer: {
            Text("ZHR is a family care tool, not a medical device. It does not diagnose "
                 + "anything and does not replace clinical assessment. In an emergency, "
                 + "call your local emergency number.")
        }
    }

    private var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        switch (short, build) {
        case let (short?, build?): return "\(short) (\(build))"
        case let (short?, nil):    return short
        default:                   return "—"
        }
    }
}
