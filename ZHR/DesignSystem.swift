//
//  DesignSystem.swift
//  ZHR
//
//  One source of truth for colour, metrics and the controls shared across the
//  app. Every surface is semantic, so Dark Mode needs no special cases, and
//  every control scales with Dynamic Type.
//

import SwiftUI

// MARK: - Palette

/// Colour tokens. Rebranding the app means editing `accent` and nothing else.
enum Palette {

    /// Brand accent. Lightens in Dark Mode so it stays legible on dark surfaces.
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.72, green: 0.66, blue: 0.93, alpha: 1)
            : UIColor(red: 0.42, green: 0.35, blue: 0.67, alpha: 1)
    })

    /// Lighter partner used for gradients on the watch.
    static let accentLight = Color(red: 0.67, green: 0.59, blue: 0.85)

    /// Status colours. Never the only signal — always paired with an icon and text.
    static let ok = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.38, green: 0.84, blue: 0.60, alpha: 1)
            : UIColor(red: 0.13, green: 0.52, blue: 0.33, alpha: 1)
    })

    static let caution = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.98, green: 0.73, blue: 0.34, alpha: 1)
            : UIColor(red: 0.68, green: 0.42, blue: 0.02, alpha: 1)
    })

    static let critical = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.98, green: 0.51, blue: 0.44, alpha: 1)
            : UIColor(red: 0.72, green: 0.19, blue: 0.11, alpha: 1)
    })

    /// Page background and raised card background.
    static let page = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
}

// MARK: - Metrics

enum Metrics {
    static let cardRadius: CGFloat = 16
    static let controlRadius: CGFloat = 14
    static let gutter: CGFloat = 20
    static let stack: CGFloat = 16
    static let tight: CGFloat = 8
    static let controlHeight: CGFloat = 52
    static let minTapTarget: CGFloat = 44
}

// MARK: - Card

/// A raised container. Uses the system's grouped card colour so it adapts to
/// Dark Mode and to iOS 26's Liquid Glass without a single hardcoded surface.
struct Card<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(Metrics.stack)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Palette.card,
                in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
            )
    }
}

// MARK: - Section header

struct SectionHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.headline)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Status pill

/// Icon + text + tint, always together. Colour is never the only carrier of meaning.
struct StatusPill: View {
    let icon: String
    let text: String
    let tint: Color

    var body: some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tint.opacity(0.14), in: Capsule())
            .accessibilityElement(children: .combine)
    }
}

// MARK: - Metric card

struct MetricCard: View {
    let title: String
    let value: String
    let icon: String
    let tint: Color
    var caption: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.tight) {
            Image(systemName: icon)
                .font(.headline)
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.14), in: Circle())
                .accessibilityHidden(true)

            Spacer(minLength: Metrics.tight)

            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                if let caption {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 138, alignment: .leading)
        .padding(14)
        .background(
            Palette.card,
            in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(caption.map { "\(value), \($0)" } ?? value))
    }
}

// MARK: - Primary button

/// The one prominent action per screen. Adopts Liquid Glass on iOS 26 and falls
/// back to a solid accent fill everywhere else.
struct PrimaryButton: View {
    let title: String
    let icon: String
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                Button(action: action) { label }
                    .buttonStyle(.glassProminent)
                    .tint(Palette.accent)
            } else {
                Button(action: action) { label }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .background(
                        Palette.accent,
                        in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                    )
            }
        }
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityHint(isEnabled ? "" : "Unavailable right now")
    }

    private var label: some View {
        Label(title, systemImage: icon)
            .font(.headline)
            .frame(maxWidth: .infinity)
            .frame(minHeight: Metrics.controlHeight)
    }
}

// MARK: - Secondary button

struct SecondaryButton: View {
    let title: String
    let icon: String
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(minHeight: Metrics.minTapTarget)
        }
        .buttonStyle(.bordered)
        .tint(Palette.accent)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
    }
}

// MARK: - Empty state

struct EmptyState: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)

            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .tint(Palette.accent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Metrics.gutter)
        .padding(.vertical, 28)
    }
}

// MARK: - Labelled row

/// A key/value row for detail lists. Uses `.secondary` for the label so it
/// reads correctly in both appearances.
struct DetailRow: View {
    let label: String
    let value: String
    var icon: String?
    var tint: Color?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.tight) {
            if let icon {
                Image(systemName: icon)
                    .font(.footnote)
                    .foregroundStyle(tint ?? Palette.accent)
                    .frame(width: 18)
                    .accessibilityHidden(true)
            }
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: Metrics.tight)
            Text(value)
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Availability shims

extension View {

    /// Observes a value across the iOS 17 change.
    ///
    /// `onChange(of:perform:)` is deprecated from iOS 17, but the two-parameter
    /// replacement does not exist before it. The availability split lives here
    /// once, so no call site has to carry it.
    @ViewBuilder
    func onValueChange<V: Equatable>(of value: V,
                                     perform action: @escaping (V) -> Void) -> some View {
        if #available(iOS 17.0, *) {
            self.onChange(of: value) { _, newValue in action(newValue) }
        } else {
            self.onChange(of: value) { newValue in action(newValue) }
        }
    }

    /// A card-style list row background that matches `Card` in both appearances.
    func cardRowBackground() -> some View {
        listRowBackground(Palette.card)
    }
}
