//
//  ZHRUITestsLaunchTests.swift
//  ZHRUITests
//
//  The launch screen in both appearances.
//
//  `runsForEachTargetApplicationUIConfiguration` runs this once per UI
//  configuration, so the attached screenshots cover light and dark without any
//  extra work. That is worth keeping for an app whose whole design argument is
//  that it stays legible.
//
//  The template version of this file asserted nothing, so it would have passed
//  against an app that crashed on launch. It now checks that the shell actually
//  arrived before the screenshot is taken — a screenshot of a blank screen is
//  not evidence of anything.
//

import XCTest

final class ZHRUITestsLaunchTests: XCTestCase {

    override class var runsForEachTargetApplicationUIConfiguration: Bool {
        true
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunch() throws {
        let app = XCUIApplication()
        // Into the shell rather than onboarding, so the screenshot shows the
        // app's real screen and not the first page a caregiver sees once.
        app.launchArguments = ["-didOnboard", "YES", "-patientName", "Amina"]
        app.launch()

        XCTAssertTrue(app.tabBars.buttons["Location"].waitForExistence(timeout: 10),
                      "the app did not reach its shell on launch")

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Launch Screen"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
