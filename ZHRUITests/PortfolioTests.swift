import XCTest

final class PortfolioTests: XCTestCase {
    @MainActor func testFlow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-didOnboard", "NO"]
        app.launch()
        func capture(_ title: String) {
            // Allow navigation animations to settle before saving the screen.
            Thread.sleep(forTimeInterval: 1)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = title
            shot.lifetime = .keepAlways
            add(shot)
        }
        if app.textFields.firstMatch.waitForExistence(timeout: 4) {
            capture("ZHR")
            app.textFields.firstMatch.tap()
            app.textFields.firstMatch.typeText("Noor")
            app.buttons["Continue"].tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            capture("ZHR-Overview")
            app.buttons["Continue"].tap()
            capture("ZHR-Permissions")
            app.buttons["Start using ZHR"].tap()
        }
        let care = app.tabBars.buttons["Care"]
        XCTAssertTrue(care.waitForExistence(timeout: 8))
        care.tap()
        capture("ZHR-Care")
        app.tabBars.buttons["Circle"].tap()
        capture("ZHR-Circle")
    }
}
