//
//  ReportView.swift
//  ZHR
//
//  The 24-hour summary, previewed before it is handed over.
//
//  A caregiver should be able to see exactly what the doctor will see, so the
//  PDF is rendered on screen rather than described. The file is written to the
//  temporary directory and handed to the share sheet; nothing leaves the
//  device until the caregiver chooses where it goes.
//

import SwiftUI
import PDFKit

struct ReportView: View {

    @EnvironmentObject private var app: AppState

    @State private var pdf: Data?
    @State private var fileURL: URL?

    var body: some View {
        VStack(spacing: 0) {
            preview

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                contents
                shareButton
                disclaimer
            }
            .padding(Metrics.gutter)
            .background(.regularMaterial)
        }
        .background(Palette.page.ignoresSafeArea())
        .navigationTitle("Doctor report")
        .navigationBarTitleDisplayMode(.inline)
        .task { render() }
    }

    // MARK: Preview

    @ViewBuilder
    private var preview: some View {
        if let pdf {
            PDFPreview(data: pdf)
                .accessibilityLabel("Preview of the 24-hour care summary")
        } else {
            VStack(spacing: 12) {
                ProgressView()
                Text("Building the report…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Contents

    private var contents: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Covers the last 24 hours")
                .font(.subheadline.weight(.semibold))

            DetailRow(label: "Position reports",
                      value: "\(app.history.samples.count)",
                      icon: "mappin.and.ellipse",
                      tint: Palette.accent)

            DetailRow(label: "Readings available",
                      value: "\(app.health.readingsAvailable) of \(HealthSnapshot.readingCount)",
                      icon: "heart.text.square",
                      tint: Palette.accent)

            DetailRow(label: "Care tasks in period",
                      value: "\(tasksInPeriod)",
                      icon: "checklist",
                      tint: Palette.accent)

            if !app.alerts.isEmpty {
                DetailRow(label: "Alerts raised",
                          value: "\(app.alerts.count)",
                          icon: "exclamationmark.triangle",
                          tint: Palette.caution)
            }
        }
    }

    private var tasksInPeriod: Int {
        let now = Date()
        let start = now.addingTimeInterval(-24 * 3600)
        return app.reminders.filter { $0.date >= start && $0.date <= now }.count
    }

    // MARK: Share

    @ViewBuilder
    private var shareButton: some View {
        if let fileURL {
            ShareLink(item: fileURL) {
                Label("Share with the doctor", systemImage: "square.and.arrow.up")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: Metrics.controlHeight)
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.accent)
        } else {
            PrimaryButton(title: "Share with the doctor",
                          icon: "square.and.arrow.up",
                          isEnabled: false) {}
        }
    }

    private var disclaimer: some View {
        Text("ZHR is a family care tool, not a medical device. The readings come from Apple "
             + "Watch and HealthKit and are provided for information only.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Rendering

    private func render() {
        let data = app.makeReportPDF()
        pdf = data

        // A filename-safe stamp. The localised date format contains slashes,
        // which cannot appear in a file name.
        let stamp = Date().formatted(.iso8601.year().month().day())
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZHR Care Summary \(stamp).pdf")

        do {
            try data.write(to: url, options: .atomic)
            fileURL = url
        } catch {
            fileURL = nil
        }
    }
}

// MARK: - PDF preview

/// Wraps `PDFView` so the caregiver sees the real pages, not a mock-up.
private struct PDFPreview: UIViewRepresentable {

    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .secondarySystemGroupedBackground
        view.document = PDFDocument(data: data)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        guard view.document == nil else { return }
        view.document = PDFDocument(data: data)
    }
}
