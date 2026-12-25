//
//  ZHR_Watch_App_Watch_AppUITests.swift
//  ZHR Watch App Watch AppUITests
//
//  What the person wearing the watch sees.
//
//  This is the one screen written for the wearer rather than the caregiver, so
//  the tests are about the two things that matter to them: being reassured that
//  someone can find them, and being able to say where they are in one tap.
//
//  These replace the template stubs. `testExample` launched the app and asserted
//  nothing — a green tick for a test that could not fail — and
//  `testLaunchPerformance` measured launch time with no baseline recorded, so it
//  could not fail either. Both are worse than no test, because they report
//  coverage that does not exist.
//
//  No helper dismisses a system dialog. If one ever covers this screen the tests
//  should fail, not work around it: a wearer who cannot see the screen cannot
//  press "Send my location" either.
//

import XCTest

final class ZHR_Watch_App_Watch_AppUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchWatch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        return app
    }

    // MARK: - Reassurance

    /// The reason the app exists on the wrist at all: the wearer can see that
    /// someone knows where they are.
    @MainActor
    func testTheWearerIsToldSomeoneCanFindThem() throws {
        let app = launchWatch()

        XCTAssertTrue(
            app.staticTexts["Your family can see where you are"].waitForExistence(timeout: 15),
            "the wearer is not told that someone can find them, which is the point of the watch app"
        )
        XCTAssertTrue(
            app.staticTexts["Position not sent yet"].exists,
            "the screen does not say whether a position has been sent"
        )
    }

    // MARK: - Sending a position

    /// One tap, because the wearer may be lost, anxious or unable to work
    /// through a menu.
    @MainActor
    func testTheWearerCanSendTheirPosition() throws {
        let app = launchWatch()

        let send = app.buttons["Send my location"]
        XCTAssertTrue(send.waitForExistence(timeout: 15),
                      "there is no way for the wearer to send their position")
        XCTAssertTrue(send.isHittable,
                      "the button to send a position is on screen but cannot be tapped")
    }

    // MARK: - Care tasks

    /// The watch gets its tasks from the paired iPhone, and a UI test has no
    /// phone, so the list is empty by construction — which makes the empty state
    /// the honest thing to assert. What matters is that the section is there and
    /// says so, rather than being silently absent.
    @MainActor
    func testTheWearerIsToldWhenThereIsNothingToDo() throws {
        let app = launchWatch()

        XCTAssertTrue(app.staticTexts["Today"].waitForExistence(timeout: 15),
                      "the care tasks have no section on the wrist")
        XCTAssertTrue(app.staticTexts["Nothing to do today."].exists,
                      "an empty task list says nothing, so the wearer cannot tell 'nothing to do' from 'not loaded'")
    }
}
