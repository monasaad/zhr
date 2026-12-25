//
//  ZHRUITests.swift
//  ZHRUITests
//
//  The flows a caregiver actually walks through.
//
//  These replace the Xcode template stubs, which launched the app and asserted
//  nothing — a green tick for a test that could not fail. A stub test target is
//  worse than none, because it reports coverage that does not exist.
//
//  Two things shape how these are written.
//
//  **The app is driven into the shell with launch arguments, not by walking
//  onboarding.** Arguments of the form `-key value` land in `UserDefaults`'
//  argument domain, which takes precedence over the persisted values that
//  `Store` reads. So the tests can set `didOnboard` and the patient's name
//  without any production code having to know that tests exist.
//
//  **The tests never assume an empty store.** The app persists its reminders in
//  the real container, which is shared across runs, so a task added by one run
//  is still there for the next. Titles are therefore made unique rather than
//  reused, and queries are narrowed with `firstMatch`.
//

import XCTest

final class ZHRUITests: XCTestCase {

    override func setUpWithError() throws {
        // A UI test that carries on after a failure reports a cascade of
        // consequences instead of the one cause.
        continueAfterFailure = false
    }

    /// Launches straight into the four-tab shell, skipping onboarding.
    private func launchShell() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-didOnboard", "YES", "-patientName", "Amina"]
        app.launch()
        return app
    }

    /// A title nothing else in the store can collide with.
    private func uniqueTitle(_ stem: String) -> String {
        "\(stem) \(Int(Date().timeIntervalSince1970))"
    }

    /// Finds a row that may be below the fold.
    ///
    /// A SwiftUI `List` builds its rows lazily, so a row further down is not in
    /// the accessibility tree at all — `waitForExistence` cannot find what has
    /// never been built, and no amount of waiting changes that. A caregiver
    /// scrolls to reach it; so does this. Both element types are tried, because
    /// whether a `NavigationLink` row is exposed as a button or as a cell is
    /// not something worth asserting on.
    @MainActor
    private func scrollToRow(_ app: XCUIApplication,
                             labelContains text: String,
                             swipes: Int = 8) -> XCUIElement? {
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        for _ in 0..<swipes {
            let asButton = app.buttons.matching(predicate).firstMatch
            if asButton.exists { return asButton }
            let asCell = app.cells.matching(predicate).firstMatch
            if asCell.exists { return asCell }
            app.swipeUp()
        }
        return nil
    }

    // MARK: - Shell

    @MainActor
    func testLaunchesIntoTheFourTabShell() throws {
        let app = launchShell()

        for tab in ["Location", "Health", "Care", "Circle"] {
            XCTAssertTrue(app.tabBars.buttons[tab].waitForExistence(timeout: 10),
                          "the \(tab) tab is missing from the shell")
        }
    }

    /// Every tab has to reach its own screen. This is the cheapest possible
    /// check that no tab is a dead end and that nothing crashes on the way in.
    ///
    /// It also guards a defect this test found: the Health tab used to request
    /// HealthKit access as it appeared, and the system sheet that raised covers
    /// the tab bar, so every later tab tap was swallowed. A tab that cannot be
    /// left is not navigable, and re-introducing an on-appear request fails
    /// here rather than in someone's hands.
    @MainActor
    func testEveryTabOpensAndShowsItsOwnScreen() throws {
        let app = launchShell()

        for tab in ["Location", "Health", "Care", "Circle"] {
            app.tabBars.buttons[tab].tap()
            XCTAssertTrue(app.navigationBars[tab].waitForExistence(timeout: 10),
                          "the \(tab) tab did not show its own screen")
        }
    }

    // MARK: - Onboarding

    /// The first page asks who is being cared for, and will not move on until it
    /// is answered. That gate is the whole point of the page.
    @MainActor
    func testOnboardingWillNotContinueWithoutAName() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-didOnboard", "NO"]
        app.launch()

        let continueButton = app.buttons["Continue"]
        XCTAssertTrue(continueButton.waitForExistence(timeout: 10),
                      "onboarding did not appear on a fresh launch")

        XCTAssertFalse(continueButton.isEnabled,
                       "Continue was tappable before the caregiver said who they are caring for.")

        let nameField = app.textFields["Their name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 10),
                      "the name field is missing from the first onboarding page")
        nameField.tap()
        nameField.typeText("Amina")

        XCTAssertTrue(continueButton.isEnabled,
                      "Continue stayed disabled after a name was entered, so onboarding cannot be completed.")
    }

    // MARK: - Care tasks

    /// The app's core loop: describe a task, add it, confirm it from the list.
    @MainActor
    func testACareTaskCanBeAddedAndThenConfirmed() throws {
        let app = launchShell()
        app.tabBars.buttons["Care"].tap()

        app.buttons["Add a care task"].tap()

        let field = app.textFields["What needs doing?"]
        XCTAssertTrue(field.waitForExistence(timeout: 10),
                      "the new-task sheet did not appear")

        let addButton = app.buttons["Add"]
        XCTAssertFalse(addButton.isEnabled,
                       "Add was tappable with no task described.")

        let title = uniqueTitle("Take the morning medication")
        field.tap()
        field.typeText(title)

        XCTAssertTrue(addButton.isEnabled,
                      "Add stayed disabled after a task was described.")
        addButton.tap()

        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10),
                      "the task was added but never appeared in the list")

        // The row's control carries its state in the accessibility value, so the
        // assertion is about the state rather than about a colour or an icon.
        let markDone = app.buttons["Mark as done"].firstMatch
        XCTAssertTrue(markDone.waitForExistence(timeout: 10),
                      "the task has no control to confirm it")
        markDone.tap()

        XCTAssertTrue(app.buttons["Mark as not done"].waitForExistence(timeout: 10),
                      "confirming the task changed nothing — the button had no effect.")
    }

    // MARK: - Safe zones

    /// A zone is centred on a fix that actually placed the device. With no
    /// position reports there is nothing to centre on, so the sheet must refuse
    /// rather than quietly create a zone around nowhere — which would then
    /// "warn" the family about a patient who had never left it.
    @MainActor
    func testASafeZoneCannotBeCreatedWithoutAFix() throws {
        let app = launchShell()
        app.tabBars.buttons["Circle"].tap()

        app.buttons["Add a safe zone"].tap()

        let nameField = app.textFields["Name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 10),
                      "the add-a-zone sheet did not appear")
        nameField.tap()
        nameField.typeText("Home")

        XCTAssertFalse(app.buttons["Add"].isEnabled,
                       "a safe zone could be created with no position to centre it on.")
    }

    // MARK: - Navigation out of the Circle tab

    @MainActor
    func testSettingsOpensFromTheCircleTab() throws {
        let app = launchShell()
        app.tabBars.buttons["Circle"].tap()

        let settings = app.navigationBars.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10),
                      "there is no way into Settings from the Circle tab")
        settings.tap()

        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10),
                      "Settings did not open")
    }

    /// The doctor report is the app's headline artefact, so the route to it is
    /// worth a test of its own.
    @MainActor
    func testTheDoctorReportOpens() throws {
        let app = launchShell()
        app.tabBars.buttons["Circle"].tap()

        guard let link = scrollToRow(app, labelContains: "Doctor-ready") else {
            XCTFail("there is no route to the doctor report from the Circle tab")
            return
        }
        link.tap()

        XCTAssertTrue(app.navigationBars["Doctor report"].waitForExistence(timeout: 10),
                      "the doctor report did not open")
    }
}
