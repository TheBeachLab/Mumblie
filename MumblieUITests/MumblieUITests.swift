import XCTest

final class MumblieUITests: XCTestCase {
    @MainActor
    func testRadioSettingsAndCancel() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 8))
        app.buttons["settings"].tap()
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.secureTextFields["password"].exists)
        XCTAssertTrue(app.textFields["host"].exists)
        XCTAssertTrue(app.textFields["port"].exists)
        app.buttons["closePanel"].tap()
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 3))
    }

    #if targetEnvironment(simulator)
    @MainActor
    func testConnectMoveAndPowerOff() throws {
        let env = ProcessInfo.processInfo.environment
        guard let port = env["MUMBLIE_INTEROP_PORT"], let pin = env["MUMBLIE_INTEROP_PIN"] else {
            throw XCTSkip("Set up the local echo server on a dedicated simulator for this test.")
        }
        let app = XCUIApplication()
        app.launch()
        continueAfterFailure = false
        XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 8))
        app.buttons["settings"].tap()
        XCTAssertTrue(app.textFields["host"].waitForExistence(timeout: 4))
        func replace(_ id: String, with text: String) {
            let field = app.textFields[id]
            // Select the whole line, including a previous station or the default port.
            // Command-A can be ignored with the simulator's software keyboard.
            field.tap(withNumberOfTaps: 3, numberOfTouches: 1)
            field.typeText(text)
            XCTAssertEqual(field.value as? String, text)
        }
        replace("username", with: "Prueba")
        replace("host", with: "127.0.0.1")
        replace("port", with: port)
        app.buttons["connect"].tap()
        let trust = app.buttons["trustCertificate"]
        if trust.waitForExistence(timeout: 2) {
            XCTAssertTrue(app.alerts.firstMatch.staticTexts.allElementsBoundByIndex.contains { $0.label.contains(pin) })
            trust.tap()
        }
        XCTAssertTrue(app.buttons["ptt"].waitForExistence(timeout: 6), app.debugDescription)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Radio conectada"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["channels"].tap()
        XCTAssertTrue(app.buttons["Taller"].waitForExistence(timeout: 4))
        app.buttons["Taller"].tap()
        let display = app.buttons["display"]
        let moved = expectation(for: NSPredicate(format: "label CONTAINS 'Taller'"), evaluatedWith: display)
        wait(for: [moved], timeout: 5)
        app.buttons["power"].tap()
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 3))
    }
    #endif
}
