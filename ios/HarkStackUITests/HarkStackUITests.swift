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

    private func launch(accounts: Bool = false, dark: Bool = false, fixtures: [String] = []) {
        app?.terminate()
        app = XCUIApplication()
        app.launchArguments = ["--uitesting", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if accounts { app.launchArguments.append("--fixture-accounts") }
        app.launchArguments += fixtures
        app.launchEnvironment["UI_TEST_STYLE"] = dark ? "dark" : "light"
        app.launch()
        XCTAssertEqual(app.state, .runningForeground)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let app {
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = name + "-hierarchy"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
        }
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
            XCTAssertEqual(header.frame.height, 44, accuracy: 1)
            XCTAssertEqual(header.frame.width, 184, accuracy: 1)
            XCTAssertTrue(app.buttons["chat.avatar"].isHittable)
            XCTAssertTrue(app.buttons["chat.search"].isHittable)
            let incoming = element("message.text.fixture-assistant")
            let outgoing = element("message.text.fixture-user")
            XCTAssertTrue(incoming.waitForExistence(timeout: 10))
            XCTAssertTrue(outgoing.exists)
            XCTAssertGreaterThan(incoming.frame.height, 20)
            XCTAssertGreaterThan(outgoing.frame.width, 20)
            XCTAssertLessThanOrEqual(incoming.frame.width, app.frame.width * 0.68)
            let input = app.textViews["chat.input"]
            let send = app.buttons["chat.send"]
            XCTAssertFalse(send.exists && send.isHittable, "Empty draft must hide send")
            capture("chat-bubbles-\(style)")
            // Exercise the real info push and native back navigation, keeping
            // the chat's glass appearance scoped to its own navigation item.
            tap(header)
            XCTAssertTrue(app.navigationBars["账号信息"].waitForExistence(timeout: 5))
            capture("account-info-\(style)")
            // UIKit does not copy the preceding UIBarButtonItem's identifier
            // onto its native back control. Its explicit accessibility title
            // is stable, while retaining the system edge-swipe navigation.
            tap(app.navigationBars["账号信息"].buttons["返回"])
            XCTAssertTrue(header.waitForExistence(timeout: 5))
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

            launch(accounts: true, dark: dark, fixtures: ["--fixture-long-title"])
            tap(app.tables["accounts.list"].cells["account.00000000-0000-4000-8000-000000000000"])
            let longHeader = app.buttons["chat.header"]
            XCTAssertTrue(longHeader.waitForExistence(timeout: 15))
            XCTAssertTrue((longHeader.value as? String)?.contains("A long account title") == true)
            XCTAssertEqual(longHeader.frame.height, 44, accuracy: 1)
            XCTAssertEqual(longHeader.frame.width, 184, accuracy: 1)
            XCTAssertLessThanOrEqual(longHeader.frame.maxX, app.buttons["chat.search"].frame.minX)
            XCTAssertTrue(app.buttons["chat.search"].isHittable)
            XCTAssertTrue(app.buttons["chat.avatar"].isHittable)
            capture("chat-title-long-\(style)")
            tap(app.buttons["chat.search"])
            let finder = app.alerts["搜索当前对话"]
            XCTAssertTrue(finder.waitForExistence(timeout: 5))
            tap(finder.buttons["取消"])
            tap(app.buttons["chat.avatar"])
            XCTAssertTrue(app.navigationBars["账号信息"].waitForExistence(timeout: 5))
            tap(app.navigationBars["账号信息"].buttons["返回"])
            XCTAssertTrue(longHeader.waitForExistence(timeout: 5))
        }
    }

    func testLongHistoryComposerGrowthKeepsLatestMessageVisible() {
        for dark in [false, true] {
            let style = dark ? "dark" : "light"
            launch(accounts: true, dark: dark, fixtures: ["--fixture-long-history"])
            tap(app.tables["accounts.list"].cells["account.00000000-0000-4000-8000-000000000000"])
            let table = app.tables["chat.messages"]
            let latestCell = table.cells["message.fixture-assistant"]
            let latest = latestCell.textViews["message.text.fixture-assistant"]
            XCTAssertTrue(latest.waitForExistence(timeout: 15))
            let input = app.textViews["chat.input"]
            tap(input)
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            var observations: [String] = []
            let latestFits = NSPredicate { _, _ in
                // Check the row's hit surface: XCTest can fail to resolve an
                // activation point on a noneditable UITextView even when its
                // full frame is visible. Also require the entire row and text
                // to fit, so a hittable fragment cannot hide clipped content.
                let started = Date()
                let messageFrame = latest.frame
                let cellFrame = latestCell.frame
                let tableFrame = table.frame
                let hittable = latestCell.isHittable
                let fits = hittable && messageFrame.minY >= tableFrame.minY - 1
                    && messageFrame.maxY <= tableFrame.maxY + 1
                    && cellFrame.minY >= tableFrame.minY - 1
                    && cellFrame.maxY <= tableFrame.maxY + 1
                observations.append("elapsed=\(Date().timeIntervalSince(started)) message=\(messageFrame) cell=\(cellFrame) transcript=\(tableFrame) cellHittable=\(hittable) fits=\(fits)")
                return fits
            }
            let atBottom = XCTNSPredicateExpectation(predicate: latestFits, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [atBottom], timeout: 15), .completed,
                           observations.joined(separator: "\n"))
            let originalMessageHeight = latest.frame.height
            let singleLineHeight = input.frame.height
            input.typeText("First line\nSecond line\nThird line\nFourth line\nFifth line\nSixth line")
            let expanded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                input.frame.height > singleLineHeight && (input.value as? String) ==
                    "First line\nSecond line\nThird line\nFourth line\nFifth line\nSixth line"
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [expanded], timeout: 5), .completed)
            observations.append("After six-line input:")
            let latestVisible = XCTNSPredicateExpectation(predicate: latestFits, object: nil)
            let visibility = XCTWaiter.wait(for: [latestVisible], timeout: 15)
            capture("chat-multiline-\(style)")
            let diagnostic = XCTAttachment(string: observations.joined(separator: "\n"))
            diagnostic.name = "chat-multiline-\(style)-visibility-observations"
            diagnostic.lifetime = .keepAlways
            add(diagnostic)
            XCTAssertEqual(visibility, .completed,
                           "Growing the composer must keep the latest message above it\n" + observations.joined(separator: "\n"))
            let messageFrame = latest.frame
            let cellFrame = latestCell.frame
            let tableFrame = table.frame
            XCTAssertTrue(latestCell.isHittable)
            XCTAssertGreaterThanOrEqual(messageFrame.minY, tableFrame.minY - 1)
            XCTAssertLessThanOrEqual(messageFrame.maxY, tableFrame.maxY + 1)
            XCTAssertGreaterThanOrEqual(cellFrame.minY, tableFrame.minY - 1)
            XCTAssertLessThanOrEqual(cellFrame.maxY, tableFrame.maxY + 1)
            XCTAssertEqual(messageFrame.height, originalMessageHeight, accuracy: 1)
            XCTAssertLessThanOrEqual(input.frame.height, 132)
            XCTAssertLessThanOrEqual(tableFrame.maxY, element("chat.composer").frame.minY)
            XCTAssertLessThanOrEqual(input.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        }
    }

    func testGeneratingStopAndSyncFailureLayout() {
        for dark in [false, true] {
            let style = dark ? "dark" : "light"
            launch(accounts: true, dark: dark, fixtures: ["--fixture-generation"])
            tap(app.tables["accounts.list"].cells["account.00000000-0000-4000-8000-000000000000"])
            let input = app.textViews["chat.input"]
            tap(input)
            input.typeText("Please keep generating")
            let send = app.buttons["chat.send"]
            tap(send)
            let stopping = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "停止等待"), object: send)
            XCTAssertEqual(XCTWaiter.wait(for: [stopping], timeout: 10), .completed)
            let streaming = app.staticTexts["正在整理你的计划…"]
            XCTAssertTrue(streaming.waitForExistence(timeout: 10))
            XCTAssertTrue(send.isEnabled && send.isHittable)
            XCTAssertEqual(send.frame.width, 44, accuracy: 1)
            XCTAssertEqual(send.frame.height, 45, accuracy: 1)
            XCTAssertLessThanOrEqual(input.frame.maxX, send.frame.minX + 2)
            XCTAssertLessThanOrEqual(send.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
            let transcript = app.tables["chat.messages"]
            XCTAssertLessThanOrEqual(transcript.frame.maxY, input.frame.minY)
            capture("chat-generating-stop-\(style)")
            tap(send)
            let stopped = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                !send.exists || send.label != "停止等待"
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [stopped], timeout: 10), .completed)
            capture("chat-stopped-\(style)")

            launch(accounts: true, dark: dark, fixtures: ["--fixture-sync-failure"])
            tap(app.tables["accounts.list"].cells["account.00000000-0000-4000-8000-000000000000"])
            let notice = element("notice.banner")
            let close = app.buttons["notice.close"]
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["notice.message"].label.contains("同步失败"))
            XCTAssertGreaterThanOrEqual(notice.frame.height, 43.5)
            XCTAssertLessThanOrEqual(notice.frame.height, 60)
            let table = app.tables["chat.messages"]
            XCTAssertLessThanOrEqual(notice.frame.maxY, table.frame.minY)
            for date in app.staticTexts.matching(identifier: "chat.date").allElementsBoundByIndex {
                if date.isHittable { XCTAssertLessThanOrEqual(notice.frame.maxY, date.frame.minY) }
            }
            capture("chat-sync-failure-\(style)")
            let previousTop = table.frame.minY
            tap(close)
            XCTAssertFalse(close.exists)
            XCTAssertLessThan(table.frame.minY, previousTop)
            capture("chat-sync-dismissed-\(style)")
        }
    }
}
