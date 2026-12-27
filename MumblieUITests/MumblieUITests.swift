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

    @MainActor
    func testPublicRoomsAreOptionalAndDoNotChangeMyAccount() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        continueAfterFailure = false
        XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 10))
        app.buttons["settings"].tap()
        XCTAssertTrue(app.buttons["publicServers"].waitForExistence(timeout: 5))
        let original = app.textFields["host"].value as? String
        let username = app.textFields["username"].value as? String
        app.buttons["publicServers"].tap()
        let connect = app.buttons["guestConnect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        XCTAssertFalse(connect.isEnabled)
        XCTAssertTrue((app.textFields["guestAlias"].value as? String)?.hasPrefix("Radio") == true)
        let first = app.buttons["publicRoom.Talk 1"]
        let second = app.buttons["publicRoom.El Nido"]
        first.tap()
        XCTAssertTrue(first.isSelected)
        XCTAssertTrue(connect.isEnabled)
        second.tap()
        XCTAssertTrue(second.isSelected)
        XCTAssertFalse(first.isSelected)
        let item = XCTAttachment(screenshot: app.screenshot())
        item.name = "Mumblie-Public"
        item.lifetime = .keepAlways
        add(item)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.textFields["host"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.textFields["host"].value as? String, original)
        XCTAssertEqual(app.textFields["username"].value as? String, username)
        app.buttons["closePanel"].tap()
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testMorsePracticeAndPreview() {
        let app = XCUIApplication()
        app.launch()
        continueAfterFailure = false
        func snapshot(_ name: String) {
            let item = XCTAttachment(screenshot: app.screenshot())
            item.name = name
            item.lifetime = .keepAlways
            add(item)
        }
        XCTAssertTrue(app.buttons["morse"].waitForExistence(timeout: 10))
        snapshot("Mumblie-Main")
        app.buttons["morse"].tap()
        XCTAssertTrue(app.buttons["morseMode3"].isSelected)
        app.buttons["morseDash"].tap()
        let display = app.staticTexts["morseText"]
        XCTAssertTrue(display.waitForExistence(timeout: 3))
        XCTAssertTrue(display.wait(for: \.label, toEqual: "T", timeout: 3))
        snapshot("Mumblie-Training")
        app.buttons["morseMode1"].tap()
        let draft = app.textViews["morseDraft"].firstMatch
        let input = draft.exists ? draft : app.textFields["morseDraft"].firstMatch
        input.tap()
        input.typeText("SOS 73")
        snapshot("Mumblie-Write")
        app.buttons["morseKeyboard"].tap()
        XCTAssertFalse(app.buttons["morseSend"].isEnabled)
        snapshot("Mumblie-Encode")
        app.buttons["morsePreview"].tap()
        XCTAssertTrue(app.buttons["morseStop"].waitForExistence(timeout: 3))
        app.buttons["morseStop"].tap()
        app.buttons["morseMode2"].tap()
        snapshot("Mumblie-Receive")
        app.buttons["morseBack"].tap()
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
            // A dedicated simulator may already have the exact station saved.
            // Avoid retyping it when the software keyboard has not selected the line.
            if field.value as? String == text { return }
            if field.value as? String == field.placeholderValue && id != "port" {
                field.tap()
            } else {
                field.tap(withNumberOfTaps: 3, numberOfTouches: 1)
            }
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
        app.buttons["morse"].tap()
        XCTAssertTrue(app.buttons["morseMode0"].isSelected)
        app.buttons["morseKey"].press(forDuration: 0.3)
        XCTAssertTrue(app.staticTexts["morseText"].wait(for: \.label, toEqual: "T", timeout: 3))
        let manual = XCTAttachment(screenshot: app.screenshot())
        manual.name = "Mumblie-Manual"
        manual.lifetime = .keepAlways
        add(manual)
        app.buttons["morseBack"].tap()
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
