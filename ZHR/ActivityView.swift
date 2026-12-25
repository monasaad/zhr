//
//  ActivityView.swift
//  ZHR
//
//  Something to do together.
//
//  A caregiver's hardest hour is often the quiet one. This is a small,
//  deliberately finite list of things that suit someone living with memory
//  loss — no feed, no endless scroll, one suggestion at a time.
//
//  The list is the caregiver's own; the app only picks from it.
//

import SwiftUI

struct ActivityView: View {

    @State private var suggestion: String?
    @State private var face = 1

    var body: some View {
        ScrollView {
            VStack(spacing: Metrics.stack) {
                SuggestionCard(suggestion: suggestion, face: face)

                VStack(spacing: Metrics.tight) {
                    PrimaryButton(title: suggestion == nil ? "Suggest something" : "Something else",
                                  icon: suggestion == nil ? "sparkles" : "die.face.\(face)") {
                        suggest()
                    }

                    if let suggestion {
                        ShareLink(item: "Something to do together: \(suggestion)") {
                            Label("Share this idea", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: Metrics.minTapTarget)
                        }
                        .buttonStyle(.bordered)
                        .tint(Palette.accent)
                    }
                }

                Card {
                    Text("Ideas for memory and engagement. They are suggestions, not a "
                         + "prescription — choose what suits the person and the day.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Metrics.gutter)
        }
        .background(Palette.page.ignoresSafeArea())
        .navigationTitle("Together")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func suggest() {
        // Avoid repeating the current suggestion, which reads as a broken button.
        let pool = Self.activities.filter { $0 != suggestion }
        withAnimation(.easeInOut(duration: 0.25)) {
            suggestion = pool.randomElement() ?? Self.activities[0]
            face = Int.random(in: 1...6)
        }
    }

    /// Kept deliberately short and concrete. Every entry is something a person
    /// can start without equipment or planning.
    private static let activities = [
        "Walk for 15 minutes",
        "Go to the park",
        "Listen to stories",
        "Watch a film together",
        "Learn a new skill",
        "Visit friends or family",
        "Go to a familiar place",
        "Arrange family photos",
        "Listen to a podcast",
        "Plant or water flowers",
        "Draw or colour pictures",
        "Solve a simple puzzle",
        "Listen to The Qur'an",
        "Fold clothes together",
        "Do light stretching",
        "Read a short story",
        "Watch a favourite programme",
        "Prepare a snack together",
        "Write a simple list",
        "Walk in the garden",
        "Play a memory game",
        "Talk about childhood memories",
        "Listen to nature sounds",
        "Sort buttons by colour",
        "Bake something simple",
        "Watch animal videos",
        "Make a simple craft",
        "Do hand-clapping games"
    ]
}

// MARK: - Card

private struct SuggestionCard: View {

    let suggestion: String?
    let face: Int

    var body: some View {
        Card {
            VStack(spacing: 18) {
                Image(systemName: "die.face.\(face)")
                    .font(.system(size: 60, weight: .light))
                    .foregroundStyle(Palette.accent)
                    .accessibilityHidden(true)

                Text(suggestion ?? "Tap below for an idea")
                    .font(.title3.weight(.medium))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(suggestion == nil ? Color.secondary : Color.primary)
                    .frame(maxWidth: .infinity)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 12)
            .animation(.easeInOut(duration: 0.25), value: suggestion)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(suggestion ?? "No suggestion yet")
        }
    }
}
