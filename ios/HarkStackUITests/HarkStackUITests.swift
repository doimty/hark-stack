import XCTest

/// Drives the installed application through accessibility, with deterministic
/// service responses. Does not prove real Hark authentication or device UI.
final class HarkStackUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        capture("final-" + name)
        if let app {
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "accessibility-hierarchy"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            app.terminate()
        }
    }

    private func launch(accounts: Bool = false, dark: Bool = false) {
        app?.terminate()
        app = XCUIApplication()
        app.launchArguments = ["--uitesting", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if accounts { app.launchArguments.append("--fixture-accounts") }
        app.launchEnvironment["UI_TEST_STYLE"] = dark ? "dark" : "light"
        app.launch()
        XCTAssertEqual(app.state, .runningForeground)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), element.debugDescription, file: file, line: line)
        XCTAssertTrue(element.isHittable, element.debugDescription, file: file, line: line)
        element.tap()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func testLoginEntrancesBrowserAndEmailForm() {
        for provider in ["google", "apple"] {
            launch()
            for channel in ["email", "google", "apple"] {
                XCTAssertTrue(app.buttons["login.\(channel)"].waitForExistence(timeout: 10))
                XCTAssertTrue(app.buttons["login.\(channel)"].isHittable)
            }
            capture("login-welcome-\(provider)")
            tap(app.buttons["login.\(provider)"])
            // ASWebAuthenticationSession can ask permission before displaying
            // its real system browser. The page itself is served on loopback.
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            if springboard.alerts.firstMatch.waitForExistence(timeout: 3) {
                let alert = springboard.alerts.firstMatch
                let allow = alert.buttons.matching(NSPredicate(format: "label IN %@", ["Continue", "继续"])).firstMatch
                if allow.exists { allow.tap() }
            }
            let title = provider == "google" ? "Continue Google" : "Continue Apple"
            let link = app.links[title]
            XCTAssertTrue(link.waitForExistence(timeout: 15), app.debugDescription)
            capture("login-\(provider)-browser")
            tap(link)
            XCTAssertTrue(app.buttons["chat.header"].waitForExistence(timeout: 20))
            capture("login-\(provider)-complete")
        }

        launch()
        tap(app.buttons["login.email"])
        let web = app.webViews["login.webView"]
        XCTAssertTrue(web.waitForExistence(timeout: 15))
        let email = web.textFields["邮箱"]
        XCTAssertTrue(email.waitForExistence(timeout: 15))
        capture("login-email-form")
        tap(email)
        email.typeText("ui@example.invalid")
        let password = web.secureTextFields["密码"]
        tap(password)
        password.typeText("simulator-password")
        XCTAssertEqual(email.value as? String, "ui@example.invalid")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        capture("login-email-filled-keyboard")
        tap(web.buttons["登录"])
        XCTAssertTrue(app.buttons["chat.header"].waitForExistence(timeout: 20))
        capture("login-email-complete")
    }

    func testAccountListChatKeyboardSendAndAttachments() {
        for dark in [false, true] {
            let style = dark ? "dark" : "light"
            launch(accounts: true, dark: dark)
            let list = app.tables["accounts.list"]
            XCTAssertTrue(list.waitForExistence(timeout: 15))
            let first = list.cells["account.00000000-0000-4000-8000-000000000000"]
            XCTAssertTrue(first.isHittable)
            capture("accounts-\(style)")
            let last = list.cells["account.00000000-0000-4000-8000-000000000019"]
            for _ in 0..<8 {
                if last.exists && last.isHittable { break }
                list.swipeUp()
            }
            XCTAssertTrue(last.isHittable, "Account list must scroll to the last fixture")
            capture("accounts-scrolled-\(style)")
            tap(last)
            let header = app.buttons["chat.header"]
            XCTAssertTrue(header.waitForExistence(timeout: 15))
            XCTAssertTrue((header.value as? String)?.contains("UI 会话 20") == true)
            XCTAssertTrue(app.buttons["chat.avatar"].isHittable)
            XCTAssertTrue(app.buttons["chat.search"].isHittable)
            let incoming = element("message.text.fixture-assistant")
            let outgoing = element("message.text.fixture-user")
            XCTAssertTrue(incoming.waitForExistence(timeout: 10))
            XCTAssertTrue(outgoing.exists)
            XCTAssertGreaterThan(incoming.frame.height, 20)
            XCTAssertGreaterThan(outgoing.frame.width, 20)
            let input = app.textViews["chat.input"]
            let send = app.buttons["chat.send"]
            XCTAssertFalse(send.exists && send.isHittable, "Empty draft must hide send")
            capture("chat-bubbles-\(style)")
            tap(input)
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            input.typeText("Hello from UI")
            XCTAssertEqual(input.value as? String, "Hello from UI")
            XCTAssertTrue(send.waitForExistence(timeout: 5))
            XCTAssertTrue(send.isEnabled && send.isHittable)
            XCTAssertEqual(send.label, "发送")
            XCTAssertLessThanOrEqual(input.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
            capture("chat-input-keyboard-send-\(style)")
            tap(send)
            let reply = app.textViews.matching(NSPredicate(format: "value == %@", "UI reply: Hello from UI")).firstMatch
            XCTAssertTrue(reply.waitForExistence(timeout: 20), app.debugDescription)
            let cleared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                !send.exists || !send.isHittable
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [cleared], timeout: 5), .completed)
            XCTAssertFalse(send.exists && send.isHittable, "Successful send must clear draft")
            capture("chat-sent-\(style)")
            tap(app.buttons["chat.attach"])
            let grid = app.collectionViews["attachments.grid"]
            XCTAssertTrue(grid.waitForExistence(timeout: 10))
            XCTAssertGreaterThan(grid.cells.count, 0)
            XCTAssertTrue(app.buttons["attachments.library"].isHittable)
            XCTAssertTrue(app.buttons["attachments.files"].isHittable)
            capture("attachments-grid-\(style)")
            tap(app.buttons["attachments.cancel"])
            XCTAssertTrue(header.waitForExistence(timeout: 5))
        }
    }
}
