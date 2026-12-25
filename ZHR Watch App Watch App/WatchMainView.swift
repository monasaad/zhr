//
//  WatchMainView.swift
//  ZHR Watch App
//
//  Written for the person wearing the watch, not for the person configuring it.
//
//  Two things matter here. First, reassurance: the wearer should be able to see
//  at a glance that someone can find them, and be able to send their position
//  themselves in one tap if they feel lost. Second, the care tasks, because
//  confirming one from the wrist is easier than walking to a phone.
//
//  Everything technical — signal, sequence numbers, delivery state — is kept
//  out of the way at the bottom, because none of it is the wearer's problem.
//

import SwiftUI
import WatchKit

// MARK: - Colour

/// watchOS has no `UIColor(dynamicProvider:)`, so the appearance split cannot be
/// done in code the way the iPhone app does it. It lives in the asset catalog
/// instead: `AccentColor` carries the light and dark variants of the brand
/// purple, and `Color.accentColor` picks the right one.
private enum WatchPalette {

    static let accent = Color.accentColor

    /// System status colours, which already adapt to the watch's appearance.
    static let ok = Color.green
    static let caution = Color.orange
}

// MARK: - Main

struct WatchMainView: View {

    @EnvironmentObject private var state: WatchState
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            reassuranceSection

            if state.isLocationDenied {
                locationOffSection
            }

            sendSection
            tasksSection
            statusSection
        }
        .task { state.resume() }
        .onValueChange(of: scenePhase) { phase in
            // Becoming active is the one moment the watch reliably has to
            // re-assert background location, because the system may have ended
            // the session while the app was suspended.
            if phase == .active { state.resume() }
        }
        .onValueChange(of: state.note) { note in
            guard note != nil else { return }
            Task {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                state.note = nil
            }
        }
    }

    // MARK: Reassurance

    private var reassuranceSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label("Your family can see where you are",
                      systemImage: "location.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(WatchPalette.accent)

                Text(lastSentLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if let note = state.note {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(WatchPalette.ok)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var lastSentLine: String {
        guard let sent = state.lastSentAt else { return "Position not sent yet" }
        let seconds = Int(Date().timeIntervalSince(sent))
        if seconds < 60 { return "Sent just now" }
        let minutes = seconds / 60
        if minutes < 60 { return "Sent \(minutes) min ago" }
        return "Sent \(minutes / 60) h ago"
    }

    // MARK: Location off

    private var locationOffSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label("Location is off", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(WatchPalette.caution)

                Text("Your family cannot see where you are until it is turned back on "
                     + "in Settings.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Send

    private var sendSection: some View {
        Section {
            Button {
                WKInterfaceDevice.current().play(.click)
                state.sendLocationNow()
            } label: {
                Label("Send my location", systemImage: "location.fill")
                    .font(.headline)
            }
            .buttonStyle(.borderedProminent)
            .tint(WatchPalette.accent)
        }
    }

    // MARK: Tasks

    private var tasksSection: some View {
        Section("Today") {
            if state.visibleTasks.isEmpty {
                Text("Nothing to do today.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(state.visibleTasks) { task in
                    Button {
                        state.markDone(task.id)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: task.isDone
                                  ? "checkmark.circle.fill" : "circle")
                                .font(.footnote)
                                .foregroundStyle(task.isDone
                                                 ? WatchPalette.ok : Color.secondary)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(task.title)
                                    .font(.footnote)
                                    .strikethrough(task.isDone)
                                    .foregroundStyle(task.isDone
                                                     ? Color.secondary : Color.primary)
                                    .lineLimit(2)

                                Text(task.date, style: .time)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer(minLength: 0)
                        }
                    }
                    .accessibilityLabel(task.title)
                    .accessibilityValue(task.isDone ? "Done" : "Not done")
                }
            }
        }
    }

    // MARK: Status

    private var statusSection: some View {
        Section {
            HStack {
                Label(batteryText, systemImage: batteryIcon)
                Spacer(minLength: 4)
                Image(systemName: state.link.icon)
                    .accessibilityLabel(state.link.title)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private var batteryText: String {
        guard let battery = state.battery else { return "Battery —" }
        if state.isCharging { return "Charging" }
        return "\(Int((battery * 100).rounded()))%"
    }

    private var batteryIcon: String {
        guard let battery = state.battery else { return "battery.0percent" }
        if state.isCharging { return "battery.100percent.bolt" }
        switch battery {
        case ..<0.1:  return "battery.0percent"
        case ..<0.35: return "battery.25percent"
        case ..<0.65: return "battery.50percent"
        case ..<0.9:  return "battery.75percent"
        default:      return "battery.100percent"
        }
    }
}
