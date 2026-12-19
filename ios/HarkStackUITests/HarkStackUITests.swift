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

    private func launch(accounts: Bool = false, dark: Bool = false, fixtures: [String] = [],
                        environment: [String: String] = [:]) {
        app?.terminate()
        app = XCUIApplication()
        app.launchArguments = ["--uitesting", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if accounts { app.launchArguments.append("--fixture-accounts") }
        app.launchArguments += fixtures
        app.launchEnvironment["UI_TEST_STYLE"] = dark ? "dark" : "light"
        app.launchEnvironment.merge(environment) { _, new in new }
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

    private func authenticationLink(provider: String, context: String,
                                    file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let title = provider == "apple" ? "Continue Apple" : "Continue Google"
        let link = app.links[title]
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // The permission prompt and remote browser arrive asynchronously.
        // Observe both for the same bounded wait instead of checking consent
        // only once before beginning a separate page-load timeout.
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            if link.exists && link.isHittable { return true }
            for owner in [springboard, self.app!] {
                let allow = owner.alerts.buttons.matching(
                    NSPredicate(format: "label IN %@", ["Continue", "继续"])).firstMatch
                if allow.exists && allow.isHittable {
                    allow.tap()
                    break
                }
            }
            return false
        }, object: nil)
        let result = XCTWaiter.wait(for: [ready], timeout: 30)
        if result != .completed {
            capture("login-browser-missing-\(context)")
        }
        let diagnostic = XCTAttachment(string: "App:\n\(app.debugDescription)\nSystem:\n\(springboard.debugDescription)")
        diagnostic.name = "login-browser-startup-\(context)"
        diagnostic.lifetime = .keepAlways
        add(diagnostic)
        XCTAssertEqual(result, .completed, "System authorization page did not become usable", file: file, line: line)
        return link
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func emailFixture(_ path: String, method: String = "GET") throws -> [String: Any] {
        let completed = expectation(description: "Email fixture " + path)
        var received: (Data?, URLResponse?, Error?)?
        var request = URLRequest(url: URL(string: "https://127.0.0.1:8765/email/" + path)!)
        request.httpMethod = method
        request.timeoutInterval = 10
        URLSession.shared.dataTask(with: request) { data, response, error in
            received = (data, response, error)
            completed.fulfill()
        }.resume()
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 12), .completed)
        let value = try XCTUnwrap(received)
        if let error = value.2 { throw error }
        let response = try XCTUnwrap(value.1 as? HTTPURLResponse)
        XCTAssertEqual(response.statusCode, 200)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(value.0)) as? [String: Any])
    }

    func testEmailLoginSerializesEnterAndRecoversAfterFailure() throws {
        _ = try emailFixture("reset", method: "POST")
        launch(fixtures: ["--fixture-email-single-submit"])
        tap(app.buttons["login.email"])
        let web = app.webViews["login.webView"]
        let email = web.textFields["邮箱"]
        let password = web.secureTextFields["密码"]
        tap(email)
        email.typeText("ui@example.invalid")
        tap(password)
        password.typeText("simulator-password")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))

        // These are real WebKit key events, not injected calls to submit().
        // The loopback server holds each response until explicitly released.
        password.typeText("\n")
        XCTAssertTrue(web.buttons["登录中…"].waitForExistence(timeout: 5))
        password.typeText("\n\n\n")
        let pending = try emailFixture("observation")
        XCTAssertEqual(pending["requests"] as? Int, 1)
        XCTAssertEqual(pending["pending"] as? Int, 1)
        XCTAssertFalse(web.buttons["登录中…"].isEnabled)
        capture("login-email-pending-single-submit")

        _ = try emailFixture("release?status=401", method: "POST")
        XCTAssertTrue(web.staticTexts["邮箱或密码不正确"].waitForExistence(timeout: 10))
        XCTAssertTrue(web.buttons["登录"].isEnabled)
        XCTAssertEqual(email.value as? String, "ui@example.invalid")
        XCTAssertTrue((password.value as? String)?.isEmpty == false, "A failed request must preserve the password")
        capture("login-email-single-submit-failed")

        password.typeText("\n\n\n")
        XCTAssertTrue(web.buttons["登录中…"].waitForExistence(timeout: 5))
        let retried = try emailFixture("observation")
        XCTAssertEqual(retried["requests"] as? Int, 2)
        XCTAssertEqual(retried["pending"] as? Int, 1)
        capture("login-email-single-submit-retry")
        _ = try emailFixture("release?status=200", method: "POST")
        XCTAssertTrue(app.buttons["chat.header"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.alerts["登录失败"].exists)
        XCTAssertEqual(try emailFixture("observation")["requests"] as? Int, 2)
        capture("login-email-single-submit-complete")

        let observation = XCTAttachment(string: "Held first request: \(pending)\nExplicit retry: \(retried)")
        observation.name = "email-single-submit-observation"
        observation.lifetime = .keepAlways
        add(observation)
    }

    func testStalledEmailSessionTimesOutAndAllowsExplicitRetry() throws {
        launch(fixtures: ["--fixture-email-probe-timeout"])
        tap(app.buttons["login.email"])
        let web = app.webViews["login.webView"]
        XCTAssertTrue(web.staticTexts["Session probe held"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(web.textFields["邮箱"].exists)
        XCTAssertFalse(app.alerts["登录失败"].exists)
        capture("login-email-session-pending")

        // Only this Debug Simulator fixture accelerates the same native timer
        // to 12 seconds. Unit tests exercise the production 600-second edge.
        let failure = app.alerts["登录失败"]
        XCTAssertTrue(failure.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(failure.staticTexts["登录超时，未检测到登录会话，请重试"].exists)
        XCTAssertFalse(web.exists)
        capture("login-email-session-timeout")
        tap(failure.buttons["重试"])
        XCTAssertTrue(web.textFields["邮箱"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts["登录失败"].exists)
        capture("login-email-session-retry")
        tap(app.buttons["login.cancel"])
        XCTAssertTrue(app.buttons["login.email"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts["登录失败"].exists)
        capture("login-email-session-cancelled")
    }

    func testStalledOAuthBrowserExpiresAndExplicitRetryCompletesLogin() {
        launch(fixtures: ["--fixture-oauth-browser-timeout"])
        tap(app.buttons["login.google"])
        let firstLink = authenticationLink(provider: "google", context: "timeout-first")
        XCTAssertTrue(firstLink.isHittable)
        capture("login-oauth-timeout-pending")
        // Use the real ASWebAuthenticationSession and leave the provider link
        // untouched. Only Debug Simulator shortens the production 600s wait.
        let failure = app.alerts["登录失败"]
        XCTAssertTrue(failure.waitForExistence(timeout: 55), app.debugDescription)
        XCTAssertTrue(failure.staticTexts["授权已超时，请重试"].exists)
        XCTAssertFalse(app.links["Continue Google"].exists)
        capture("login-oauth-timeout-expired")
        tap(failure.buttons["重试"])
        let retryLink = authenticationLink(provider: "google", context: "timeout-retry")
        XCTAssertFalse(app.alerts["登录失败"].exists)
        capture("login-oauth-timeout-retry")
        tap(retryLink)
        XCTAssertTrue(app.buttons["chat.header"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.alerts["登录失败"].exists)
        tap(app.textViews["chat.input"])
        app.textViews["chat.input"].typeText("After OAuth timeout")
        tap(app.buttons["chat.send"])
        let reply = app.textViews.matching(NSPredicate(format: "value == %@", "UI reply: After OAuth timeout")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 20), app.debugDescription)
        capture("login-oauth-timeout-complete")
    }

    func testReauthenticationKeepsQuotaWhenBillingFailsThenRefreshesAndSends() {
        launch(accounts: true, fixtures: ["--fixture-expired", "--fixture-reauth-quota-unavailable"])
        tap(app.buttons["tabs.settings"])
        tap(app.tables["settings.list"].cells.containing(.staticText, identifier: "UI 会话 01").firstMatch)
        XCTAssertTrue(app.navigationBars["账号信息"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["已使用 25%"].exists)
        XCTAssertTrue(app.staticTexts["登录已过期，重新登录后可继续对话。"].exists)
        capture("reauth-quota-expired")
        tap(app.cells.containing(.staticText, identifier: "重新登录").firstMatch)
        tap(app.buttons["login.google"])
        let link = authenticationLink(provider: "google", context: "quota-preservation")
        tap(link)
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.app.navigationBars["账号信息"].exists
                && !self.app.staticTexts["登录已过期，重新登录后可继续对话。"].exists
                && !self.app.links["Continue Google"].exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 20), .completed)
        XCTAssertTrue(app.navigationBars["账号信息"].exists, "Settings reauthentication must stay on account info")
        XCTAssertTrue(app.staticTexts["已使用 25%"].exists, "Unavailable optional billing must keep the previous quota")
        XCTAssertFalse(app.staticTexts["登录已过期，重新登录后可继续对话。"].exists)
        XCTAssertFalse(app.alerts["登录失败"].exists)
        capture("reauth-quota-preserved")
        tap(app.cells.containing(.staticText, identifier: "刷新额度").firstMatch)
        XCTAssertTrue(app.staticTexts["已使用 60%"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["已使用 25%"].exists)
        capture("reauth-quota-refreshed")
        tap(app.navigationBars["账号信息"].buttons.firstMatch)
        tap(app.buttons["tabs.chats"])
        let account = app.tables["accounts.list"].cells["account.00000000-0000-4000-8000-000000000000"]
        XCTAssertFalse((account.value as? String ?? "").contains("登录已过期"))
        tap(account)
        let input = app.textViews["chat.input"]
        tap(input)
        input.typeText("Quota preserved")
        tap(app.buttons["chat.send"])
        let reply = app.textViews.matching(NSPredicate(format: "value == %@", "UI reply: Quota preserved")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.buttons["login.google"].exists)
        capture("reauth-quota-sent")
    }

    func testInterruptedPendingRecoversOriginalMessageAndPreservesDraft() throws {
        for delivered in [false, true] {
            let original = delivered ? "Original already delivered" : "Original interrupted send"
            let storeID = UUID().uuidString
            launch(accounts: true, fixtures: ["--fixture-pending-recovery", "--fixture-pending-hold-send"],
                   environment: ["UI_TEST_STORE_ID": storeID])
            tap(app.tables["accounts.list"].cells["account.00000000-0000-4000-8000-000000000000"])
            let input = app.textViews["chat.input"]
            tap(input)
            input.typeText(original)
            tap(app.buttons["chat.send"])
            let transcript = app.tables["chat.messages"]
            func observation() throws -> [String: Any] {
                let text = try XCTUnwrap(transcript.value as? String)
                return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            }
            let waiting = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                (try? observation()["sendRequests"] as? Int) == 1
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [waiting], timeout: 15), .completed)
            XCTAssertEqual(app.buttons["chat.send"].label, "停止等待")
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "message.recovery.")).firstMatch.exists)
            if !delivered { capture("pending-live-before-termination") }
            app.terminate()
            app.launchArguments.removeAll { $0 == "--fixture-pending-hold-send" }
            app.launchArguments.append("--fixture-pending-offline")
            app.launch()
            tap(app.tables["accounts.list"].cells["account.00000000-0000-4000-8000-000000000000"])
            let recovery = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "message.recovery.")).firstMatch
            XCTAssertTrue(recovery.waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts["notice.message"].waitForExistence(timeout: 15))
            let pending = try observation()
            XCTAssertEqual(pending["sendRequests"] as? Int, 0, "Relaunch must never automatically resend")
            let key = try XCTUnwrap(pending["originalKey"] as? String)
            XCTAssertNotNil(UUID(uuidString: key))
            XCTAssertEqual(recovery.identifier, "message.recovery." + key)
            tap(app.buttons["notice.close"])
            if !delivered {
                tap(input)
                input.typeText("Keep my new draft")
                capture("pending-reopened-uncertain")
                tap(recovery)
                XCTAssertTrue(app.staticTexts["这条消息未确认送达"].exists)
                XCTAssertTrue(app.buttons["重试发送"].isEnabled)
                capture("pending-recovery-sheet")
                tap(app.buttons["重试发送"])
                let notice = app.staticTexts["notice.message"]
                XCTAssertTrue(notice.waitForExistence(timeout: 15))
                XCTAssertTrue(notice.label.contains("本次没有重新发送"), notice.label)
                XCTAssertEqual(try observation()["sendRequests"] as? Int, 0)
                XCTAssertEqual(input.value as? String, "Keep my new draft")
                XCTAssertTrue(recovery.exists)
                capture("pending-preflight-unavailable")

                for (fixture, screenshot) in [
                    ("--fixture-pending-no-updates", "pending-preflight-no-updates"),
                    ("--fixture-pending-malformed-history", "pending-preflight-malformed-history"),
                ] {
                    app.terminate()
                    app.launchArguments.removeAll {
                        ["--fixture-pending-offline", "--fixture-pending-no-updates", "--fixture-pending-malformed-history"].contains($0)
                    }
                    app.launchArguments.append(fixture)
                    app.launch()
                    tap(app.tables["accounts.list"].cells["account.00000000-0000-4000-8000-000000000000"])
                    XCTAssertTrue(recovery.waitForExistence(timeout: 15))
                    let idle = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                        guard let value = try? observation() else { return false }
                        return value["syncing"] as? Bool == false && value["busy"] as? String == ""
                            && (value["snapshotRequests"] as? Int ?? 0) >= 1
                    }, object: nil)
                    XCTAssertEqual(XCTWaiter.wait(for: [idle], timeout: 15), .completed)
                    tap(input)
                    input.typeText("Keep my new draft")
                    let before = try observation()
                    tap(recovery)
                    tap(app.buttons["重试发送"])
                    XCTAssertTrue(notice.waitForExistence(timeout: 15))
                    XCTAssertTrue(notice.label.contains("尚未取得可核对的完整对话记录"), notice.label)
                    let after = try observation()
                    XCTAssertEqual(after["sendRequests"] as? Int, 0)
                    XCTAssertEqual(after["postedKeys"] as? [String], [])
                    XCTAssertGreaterThan(after["snapshotRequests"] as? Int ?? 0,
                                         before["snapshotRequests"] as? Int ?? 0)
                    XCTAssertEqual(after["originalKey"] as? String, key)
                    XCTAssertEqual(input.value as? String, "Keep my new draft")
                    XCTAssertTrue(recovery.exists)
                    let report = XCTAttachment(string: "Before: \(before)\nAfter: \(after)\nDraft: \(input.value ?? "")")
                    report.name = screenshot + "-observation"
                    report.lifetime = .keepAlways
                    add(report)
                    capture(screenshot)
                }
            }

            app.terminate()
            app.launchArguments.removeAll {
                ["--fixture-pending-offline", "--fixture-pending-no-updates", "--fixture-pending-malformed-history"].contains($0)
            }
            if delivered { app.launchArguments.append("--fixture-pending-delivered") }
            app.launch()
            tap(app.tables["accounts.list"].cells["account.00000000-0000-4000-8000-000000000000"])
            XCTAssertTrue(recovery.waitForExistence(timeout: 15))
            // The non-delivered variant's automatic snapshot succeeds. The
            // delivered variant fails once, then succeeds at explicit preflight.
            let available = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard let value = try? observation() else { return false }
                return recovery.isHittable && (value["snapshotRequests"] as? Int ?? 0) >= 1
                    && value["syncing"] as? Bool == false && value["busy"] as? String == ""
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [available], timeout: 15), .completed)
            if app.buttons["notice.close"].exists { tap(app.buttons["notice.close"]) }
            tap(input)
            input.typeText("Keep my new draft")
            tap(recovery)
            tap(app.buttons["重试发送"])
            let replyText = delivered ? "UI original already delivered" : "UI reply: " + original
            XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value == %@", replyText)).firstMatch.waitForExistence(timeout: 20))
            XCTAssertEqual(input.value as? String, "Keep my new draft")
            XCTAssertFalse(recovery.exists)
            let settled = try observation()
            XCTAssertEqual(settled["sendRequests"] as? Int, delivered ? 0 : 1)
            XCTAssertEqual(settled["postedKeys"] as? [String], delivered ? [] : [key])
            let originalCells = app.textViews.matching(NSPredicate(format: "value == %@", original))
            XCTAssertEqual(originalCells.count, 1)
            let report = XCTAttachment(string: "Pending before explicit retry: \(pending)\nSettled: \(settled)\nDraft: \(input.value ?? "")")
            report.name = delivered ? "pending-confirmed-observation" : "pending-retried-observation"
            report.lifetime = .keepAlways
            add(report)
            capture(delivered ? "pending-server-confirmed" : "pending-retry-complete")
        }
    }

    func testMalformedSessionResponseCanRefreshAndSendWithoutReauthentication() {
        launch(accounts: true, fixtures: ["--fixture-session-response-recovery"])
        tap(app.buttons["tabs.settings"])
        tap(app.tables["settings.list"].cells.containing(.staticText, identifier: "UI 会话 01").firstMatch)
        XCTAssertTrue(app.navigationBars["账号信息"].waitForExistence(timeout: 10))
        let quota = app.staticTexts["已使用 25%"].firstMatch
        XCTAssertTrue(quota.exists)
        let refresh = app.cells.containing(.staticText, identifier: "刷新额度").firstMatch
        tap(refresh)
        let reason = app.staticTexts["notice.message"]
        XCTAssertTrue(reason.waitForExistence(timeout: 10))
        XCTAssertTrue(reason.label.contains("暂时无法确认登录"), reason.label)
        XCTAssertTrue(quota.exists, "Unverified response must retain the last quota")
        XCTAssertFalse(app.staticTexts["登录已过期，重新登录后可继续对话。"].exists)
        capture("session-response-unconfirmed")
        tap(app.buttons["notice.close"])

        // The same visible account action must remain usable without login.
        tap(refresh)
        XCTAssertTrue(app.staticTexts["已使用 40%"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["登录已过期，重新登录后可继续对话。"].exists)
        XCTAssertFalse(app.alerts["登录失败"].exists)
        capture("session-response-recovered-quota")
        tap(app.navigationBars["账号信息"].buttons.firstMatch)
        tap(app.buttons["tabs.chats"])
        let account = app.tables["accounts.list"].cells["account.00000000-0000-4000-8000-000000000000"]
        XCTAssertFalse((account.value as? String ?? "").contains("登录已过期"))
        capture("session-response-recovered-account")
        tap(account)
        let input = app.textViews["chat.input"]
        tap(input)
        input.typeText("Session recovery")
        tap(app.buttons["chat.send"])
        let reply = app.textViews.matching(NSPredicate(format: "value == %@", "UI reply: Session recovery")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.buttons["login.google"].exists)
        capture("session-response-recovered-send")
    }

    func testStatusCookieRenewalSupportsConsecutiveRefreshesAndSending() {
        launch(accounts: true, fixtures: ["--fixture-status-cookie-renewal"])
        tap(app.buttons["tabs.settings"])
        tap(app.tables["settings.list"].cells.containing(.staticText, identifier: "UI 会话 01").firstMatch)
        XCTAssertTrue(app.navigationBars["账号信息"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["已使用 25%"].exists)
        let refresh = app.cells.containing(.staticText, identifier: "刷新额度").firstMatch
        tap(refresh)
        // The fixture immediately rejects the old Cookie at billing. A second
        // refresh additionally requires the first response to be persisted.
        XCTAssertTrue(app.staticTexts["已使用 40%"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["notice.message"].exists)
        capture("status-cookie-renewed-first")
        tap(refresh)
        XCTAssertTrue(app.staticTexts["已使用 60%"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["notice.message"].exists)
        XCTAssertFalse(app.staticTexts["登录已过期，重新登录后可继续对话。"].exists)
        capture("status-cookie-renewed-second")
        tap(app.navigationBars["账号信息"].buttons.firstMatch)
        tap(app.buttons["tabs.chats"])
        let account = app.tables["accounts.list"].cells["account.00000000-0000-4000-8000-000000000000"]
        XCTAssertFalse((account.value as? String ?? "").contains("登录已过期"))
        tap(account)
        let input = app.textViews["chat.input"]
        tap(input)
        input.typeText("Cookie renewal")
        tap(app.buttons["chat.send"])
        let reply = app.textViews.matching(NSPredicate(format: "value == %@", "UI reply: Cookie renewal")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.buttons["login.google"].exists)
        capture("status-cookie-renewed-send")
    }

    private func refreshObservation(_ scroll: XCUIElement) -> [String: Any] {
        guard let text = scroll.value as? String, let data = text.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return value
    }

    func testPullRefreshWaitsForReleaseAndCancelsShortPull() {
        for chat in [false, true] {
            launch(accounts: true)
            let name = chat ? "chat" : "accounts"
            if chat { tap(app.tables["accounts.list"].cells["account.00000000-0000-4000-8000-000000000000"]) }
            let scroll = app.tables[chat ? "chat.messages" : "accounts.list"]
            XCTAssertTrue(scroll.waitForExistence(timeout: 15))
            if chat {
                XCTAssertTrue(element("message.text.fixture-assistant").waitForExistence(timeout: 15))
            }
            // Start below the navigation/search area, not on a tappable control.
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 35)),
                        withVelocity: .slow, thenHoldForDuration: 1)
            let short = refreshObservation(scroll)
            XCTAssertEqual(short["whileHeld"] as? Int, 0)
            XCTAssertEqual(short["thresholdSamples"] as? Int, 0)
            let noRefresh = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                let value = self.refreshObservation(scroll)
                return (value["requests"] as? Int ?? -1) > (short["before"] as? Int ?? -1)
            }, object: nil)
            noRefresh.isInverted = true
            XCTAssertEqual(XCTWaiter.wait(for: [noRefresh], timeout: 1.5), .completed)
            capture("refresh-short-\(name)")
            let longStart = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
            longStart.press(forDuration: 0.1, thenDragTo: longStart.withOffset(CGVector(dx: 0, dy: 330)),
                            withVelocity: .slow, thenHoldForDuration: 2)
            let released = refreshObservation(scroll)
            XCTAssertEqual(released["dragging"] as? Bool, false)
            XCTAssertGreaterThanOrEqual(released["thresholdSamples"] as? Int ?? 0, 10,
                                        "Must actually hold past the threshold for at least 0.5 seconds")
            XCTAssertEqual(released["whileHeld"] as? Int, 0, "No service requests while finger is held")
            XCTAssertGreaterThanOrEqual(released["releaseDistance"] as? Double ?? 0, 100)
            let startsAfterRelease = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                let value = self.refreshObservation(scroll)
                return (value["requests"] as? Int ?? -1) > (released["before"] as? Int ?? -1)
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [startsAfterRelease], timeout: 20), .completed)
            let observation = XCTAttachment(string: String(describing: refreshObservation(scroll)))
            observation.name = "refresh-release-\(name)-observation"
            observation.lifetime = .keepAlways
            add(observation)
            capture("refresh-released-\(name)")
        }
    }

    func testFloatingGlassTabsAndExpiredAccountReauthentication() {
        for dark in [false, true] {
            let style = dark ? "dark" : "light"
            launch(accounts: true, dark: dark, fixtures: ["--fixture-expired"])
            let capsule = element("tabs.glass")
            let chats = app.buttons["tabs.chats"], settings = app.buttons["tabs.settings"]
            XCTAssertTrue(capsule.waitForExistence(timeout: 15))
            XCTAssertEqual(capsule.frame.height, 64, accuracy: 1)
            XCTAssertGreaterThanOrEqual(capsule.frame.minX, 16)
            XCTAssertLessThanOrEqual(capsule.frame.maxX, app.frame.maxX - 16)
            XCTAssertLessThan(capsule.frame.maxY, app.frame.maxY - 8)
            XCTAssertTrue(chats.isSelected)
            XCTAssertGreaterThanOrEqual(chats.frame.height, 44)
            let list = app.tables["accounts.list"]
            XCTAssertGreaterThan(list.frame.maxY, capsule.frame.maxY, "List must extend behind the glass")
            capture("tabs-glass-chats-\(style)")
            list.swipeUp()
            capture("tabs-glass-scrolled-\(style)")
            tap(settings)
            XCTAssertTrue(settings.isSelected)
            XCTAssertFalse(chats.isSelected)
            XCTAssertTrue(app.tables["settings.list"].waitForExistence(timeout: 5))
            capture("tabs-glass-settings-\(style)")
            tap(chats)
            // Use a fresh root position after the scroll / tab round trip.
            launch(accounts: true, dark: dark, fixtures: ["--fixture-expired"])
            tap(app.tables["accounts.list"].cells["account.00000000-0000-4000-8000-000000000000"])
            XCTAssertFalse(app.buttons["tabs.chats"].isHittable, "Chat push must hide the overlay")
            tap(app.buttons["chat.send"])
            tap(app.buttons["login.google"])
            let link = authenticationLink(provider: "google", context: "expired-\(style)")
            tap(link)
            let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                let send = self.app.buttons["chat.send"]
                return !send.exists || !send.isHittable
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 20), .completed)
            XCTAssertFalse(app.alerts["登录失败"].exists)
            tap(app.textViews["chat.input"])
            app.textViews["chat.input"].typeText("Reauthenticated")
            XCTAssertEqual(app.buttons["chat.send"].label, "发送")
            capture("login-expired-recovered-\(style)")
        }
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
            let link = authenticationLink(provider: provider, context: "welcome-\(provider)")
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
            // Keyboard events can finish before the accessibility value has
            // published its last characters. Observe completion without
            // retyping, then retain the exact draft/send/reply assertions.
            let completedInput = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                (input.value as? String) == "Hello from UI"
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [completedInput], timeout: 5), .completed)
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
