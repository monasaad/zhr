//
//  ZHR_Watch_App_Watch_AppUITestsLaunchTests.swift
//  ZHR Watch App Watch AppUITests
//
//  The launch screen, in both appearances.
//
//  `runsForEachTargetApplicationUIConfiguration` runs this once per UI
//  configuration, so the attached screenshots cover light and dark without extra
//  work. The template version asserted nothing, so it would have passed against
//  an app that crashed on launch; it now checks the wearer's screen actually
//  arrived before the screenshot is taken. A screenshot of a blank screen is not
//  evidence of anything.
//

import XCTest

final class ZHR_Watch_App_Watch_AppUITestsLaunchTests: XCTestCase {

    override class var runsForEachTargetApplicationUIConfiguration: Bool {
        true
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunch() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(
            app.staticTexts["Your family can see where you are"].waitForExistence(timeout: 15),
            "the watch app did not reach the wearer's screen on launch"
        )

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Launch Screen"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
