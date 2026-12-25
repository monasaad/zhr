//
//  ZHRTests.swift
//  ZHRTests
//
//  Created by Mona on 08/10/2025.
//

import Foundation
import Testing
@testable import ZHR

struct ZHRTests {

    @MainActor @Test func reminderKeepsSeconds() {
        let date = Date(timeIntervalSince1970: 1_800_000_042)
        let components = NotificationService.reminderComponents(for: date)
        #expect(Calendar.current.date(from: components) == date)
    }
}
