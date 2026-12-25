//
//  OnboardingView.swift
//  ZHR
//
//  Three screens: who you are caring for, what ZHR watches, and the two
//  permissions it needs. Nothing else — an app for a stressed caregiver should
//  not open with a tour.
//

import SwiftUI

struct OnboardingView: View {

    @EnvironmentObject private var app: AppState

    @FocusState private var editingName: Bool
    @State private var page = 0
    @State private var name = ""

    private static let lastPage = 2

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                WelcomePage(name: $name, editingName: $editingName, advance: advance)
                    .tag(0)
                CapabilityPage()
                    .tag(1)
                PermissionPage()
                    .tag(2)
            }
            .onChange(of: page) { next in
                // A swipe must follow the same rules as the Continue button.
                if next != 0 {
                    editingName = false
                    if trimmedName.isEmpty { page = 0 }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            footer
        }
    }

    private var footer: some View {
        VStack(spacing: Metrics.tight) {
            PrimaryButton(title: page == Self.lastPage ? "Start using ZHR" : "Continue",
                          icon: page == Self.lastPage ? "checkmark" : "arrow.right",
                          isEnabled: canAdvance) {
                if page == Self.lastPage {
                    finish()
                } else {
                    advance()
                }
            }

            if page > 0 {
                Button("Back") {
                    withAnimation { page -= 1 }
                }
                .font(.subheadline)
            }
        }
        .padding(Metrics.gutter)
    }

    private var canAdvance: Bool {
        !trimmedName.isEmpty
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func advance() {
        guard canAdvance else { return }
        if page == 0 {
            app.setPatientName(name)
        }
        withAnimation { page = min(page + 1, Self.lastPage) }
    }

    private func finish() {
        if !trimmedName.isEmpty {
            app.setPatientName(name)
        }
        app.completeOnboarding()
    }
}

// MARK: - Page 1

private struct WelcomePage: View {

    @Binding var name: String
    @FocusState.Binding var editingName: Bool
    let advance: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 40)

                Image(systemName: "heart.text.square.fill")
                    .font(.system(size: 56, weight: .light))
                    .foregroundStyle(Palette.accent)
                    .accessibilityHidden(true)

                VStack(spacing: 10) {
                    Text("ZHR")
                        .font(.largeTitle.weight(.bold))
                    Text("A quiet link between you and the person you care for.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Who are you caring for?")
                        .font(.subheadline.weight(.semibold))
                    TextField("Their name", text: $name)
                        .focused($editingName)
                        .textContentType(.name)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.next)
                        .onSubmit(advance)
                        .padding(14)
                        .background(Palette.card,
                                    in: RoundedRectangle(cornerRadius: Metrics.controlRadius,
                                                         style: .continuous))
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Spacer(minLength: 40)
            }
            .padding(.horizontal, Metrics.gutter)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

// MARK: - Page 2

private struct CapabilityPage: View {

    private static let items: [(icon: String, title: String, detail: String)] = [
        ("location.fill",
         "Where they are",
         "Position reports from the Apple Watch, with the trail behind them and how old "
         + "each one is."),
        ("heart.fill",
         "How they are",
         "Steps, heart rate, sleep and Apple's walking-steadiness estimate, read from Health."),
        ("battery.100percent",
         "Whether the watch will last",
         "ZHR learns the watch's drain rate and warns while there is still time to charge it."),
        ("checklist",
         "What still needs doing",
         "Care tasks that can be confirmed from the wrist, so a missed one is visible.")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Spacer(minLength: 32)

                Text("What ZHR watches")
                    .font(.title.weight(.semibold))

                VStack(alignment: .leading, spacing: 20) {
                    ForEach(Self.items, id: \.title) { item in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: item.icon)
                                .font(.headline)
                                .foregroundStyle(Palette.accent)
                                .frame(width: 34, height: 34)
                                .background(Palette.accent.opacity(0.14), in: Circle())
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                Text(item.detail)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }

                Text("ZHR reads these from the Apple Watch you pair with this iPhone. "
                     + "An Apple Watch pairs with one iPhone at a time.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 32)
            }
            .padding(.horizontal, Metrics.gutter)
        }
    }
}

// MARK: - Page 3

private struct PermissionPage: View {

    @EnvironmentObject private var app: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Spacer(minLength: 32)

                Text("Two permissions")
                    .font(.title.weight(.semibold))

                Text("Choose which features to enable. You can change "
                     + "either one in the Settings app.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                PermissionRow(title: "Health",
                              detail: "Reads steps, heart rate, sleep and walking steadiness.",
                              isGranted: app.healthPermissionGranted,
                              actionTitle: "Allow",
                              action: { Task { await app.requestHealthAccess() } })

                PermissionRow(title: "Alerts",
                              detail: "Notifies you when the battery is low, the watch stops "
                                    + "being worn, or a care task is not confirmed.",
                              isGranted: app.alertsAuthorized,
                              actionTitle: "Turn on",
                              action: { Task { await app.enableNotifications() } })

                Text("ZHR does not create an account, does not upload your data, and has no "
                     + "server. Health information stays in Health.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 32)
            }
            .padding(.horizontal, Metrics.gutter)
        }
    }
}

private struct PermissionRow: View {

    let title: String
    let detail: String
    let isGranted: Bool
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title)
                        .font(.headline)
                    Spacer(minLength: Metrics.tight)
                    StatusPill(icon: isGranted ? "checkmark.circle.fill" : "circle.dashed",
                               text: isGranted ? "Granted" : "Not yet",
                               tint: isGranted ? Palette.ok : Palette.caution)
                }

                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !isGranted {
                    SecondaryButton(title: actionTitle,
                                    icon: "checkmark",
                                    action: action)
                }
            }
        }
    }
}
