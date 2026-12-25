//
//  NotificationService.swift
//  ZHR
//
//  Local notifications only.
//
//  The app has no server, so nothing registers for remote push — which is why
//  the `remote-notification` background mode was removed from both Info.plists.
//

import Foundation
import UserNotifications

@MainActor
final class NotificationService {

    private let center = UNUserNotificationCenter.current()
    private(set) var isAuthorized = false

    func requestAuthorization() async {
        do {
            isAuthorized = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            isAuthorized = false
        }
    }

    /// Re-reads the system's answer. `requestAuthorization` only reports the
    /// result of the prompt; this is what tells the truth after the user has
    /// changed the setting in the Settings app.
    @discardableResult
    func refreshAuthorization() async -> Bool {
        let settings = await center.notificationSettings()
        isAuthorized = settings.authorizationStatus == .authorized
        return isAuthorized
    }

    // MARK: Reminders

    /// Schedules a reminder for its own date and time. Past reminders are
    /// skipped — a calendar trigger in the past would never fire anyway.
    func schedule(_ reminder: Reminder, patientName: String) {
        guard !reminder.isCompleted, reminder.date > Date() else { return }

        let content = UNMutableNotificationContent()
        content.title = patientName.isEmpty ? "Reminder" : "Reminder for \(patientName)"
        content.body = reminder.title
        content.sound = .default
        content.userInfo = ["reminderID": reminder.id.uuidString]

        let components = Self.reminderComponents(for: reminder.date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(identifier: reminder.id.uuidString,
                                           content: content,
                                           trigger: trigger)
        center.add(request)
    }

    // Dropping seconds can move a reminder later this minute into the past.
    static func reminderComponents(for date: Date) -> DateComponents {
        Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    }

    func cancel(_ reminderID: UUID) {
        center.removePendingNotificationRequests(withIdentifiers: [reminderID.uuidString])
    }

    // MARK: Caregiver alerts

    /// One notification per alert kind, so a condition that stays true updates
    /// in place instead of stacking up.
    func post(_ alert: CareAlert) {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.message
        content.sound = .default
        content.userInfo = ["alertKind": alert.kind.rawValue]

        let request = UNNotificationRequest(identifier: alert.kind.rawValue,
                                           content: content,
                                           trigger: nil)
        center.add(request)
    }

    func clear(_ kind: CareAlert.Kind) {
        center.removeDeliveredNotifications(withIdentifiers: [kind.rawValue])
        center.removePendingNotificationRequests(withIdentifiers: [kind.rawValue])
    }
}
