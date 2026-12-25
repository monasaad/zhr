//
//  ZHRApp.swift
//  ZHR
//
//  Entry point and the four-tab shell.
//
//  The shell has exactly four destinations, one per question a caregiver asks:
//    Location — where is she?
//    Health   — how is she?
//    Care     — what needs doing?
//    Circle   — who else needs to know?
//
//  Anything that does not answer one of those lives inside a screen, not in a
//  tab of its own.
//

import SwiftUI
import Foundation
import Combine
import UIKit

@main
struct ZHRApp: App {

    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .tint(Palette.accent)
        }
    }
}

// MARK: - Root

/// Chooses between onboarding and the shell, and owns the one piece of chrome
/// that outlives every screen: the confirmation banner.
struct RootView: View {

    @EnvironmentObject private var app: AppState

    var body: some View {
        ZStack {
            Palette.page.ignoresSafeArea()

            if app.hasOnboarded {
                MainTabView()
            } else {
                OnboardingView()
            }
        }
        .overlay(alignment: .bottom) { ActionNote() }
        .animation(.easeInOut(duration: 0.25), value: app.hasOnboarded)
        .animation(.easeInOut(duration: 0.2), value: app.actionNote)
        // Neither of these asks the system for anything — they read what has
        // already been decided. Doing it at launch means the Health tab and
        // Settings show the truth on open rather than only after a first visit.
        .task {
            await app.refreshNotificationStatus()
            await app.refreshHealthAccessStatus()
        }
        // Time passes while the app is in the background: a position goes stale, a
        // battery drains, a reminder falls due, the patient leaves a safe zone.
        // Re-deciding on the way back in stops the screens describing the moment
        // the app was last left. `AppState.init` already evaluates once, so this
        // is what covers every return after that.
        //
        // `onReceive` rather than `onChange(of: scenePhase)`: the two-parameter
        // form of `onChange` is iOS 17+ and the one-parameter form is deprecated,
        // so neither can be written at the 16.0 floor without a warning.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            app.reassess()
        }
    }
}

// MARK: - Tabs

struct MainTabView: View {

    @EnvironmentObject private var app: AppState

    var body: some View {
        TabView {
            LocationView()
                .tabItem { Label("Location", systemImage: "location.fill") }

            HealthView()
                .tabItem { Label("Health", systemImage: "heart.text.square.fill") }

            ReminderView()
                .tabItem { Label("Care", systemImage: "checklist") }
                .badge(pendingBadge)

            CareCircleView()
                .tabItem { Label("Circle", systemImage: "person.2.fill") }
        }
    }

    /// `nil` rather than `0`, so the tab is unmarked when nothing is pending.
    private var pendingBadge: Text? {
        app.pendingReminderCount == 0 ? nil : Text(app.pendingReminderCount, format: .number)
    }
}

// MARK: - Action note

/// Confirms what an action just did, then leaves on its own.
///
/// Every control in this app produces either a visible change or one of these,
/// so nothing ever feels like it failed to register.
private struct ActionNote: View {

    @EnvironmentObject private var app: AppState

    var body: some View {
        if let note = app.actionNote {
            Label(note, systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Palette.accent.opacity(0.25)))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                .padding(.horizontal, Metrics.gutter)
                .padding(.bottom, Metrics.tight)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: note) {
                    // Only clear once the full delay has elapsed. If a newer note
                    // arrives the sleep is cancelled, and the newer note gets its
                    // own full delay rather than inheriting a part-used one.
                    do {
                        try await Task.sleep(nanoseconds: 3_500_000_000)
                        app.clearNote()
                    } catch {
                        return
                    }
                }
        }
    }
}
