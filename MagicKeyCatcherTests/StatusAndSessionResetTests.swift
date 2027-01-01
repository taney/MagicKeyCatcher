import XCTest
@testable import MagicKeyCatcher

@MainActor
final class StatusAndSessionResetTests: XCTestCase {
    private func makeModel() -> (AppModel, UserDefaults, String) {
        let suite = "mkc.v209.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let model = AppModel(store: PersistenceStore(defaults: defaults), liveSession: false, activityLog: ActivityLog(defaults: defaults))
        return (model, defaults, suite)
    }

    private func signInWithPasses(_ model: AppModel) {
        model.session.ingestDetectionJSON("""
        {"signedIn": true, "loginRequired": false, "loginPage": false, "pageURL": "https://disneyland.disney.go.com/entry-reservation/add/select-party", "passes": [
          {"visualId": "998877667868", "sku": "81058R", "displayName": "Guest A", "passType": "imagine-key-pass"},
          {"visualId": "998877667869", "sku": "81058R", "displayName": "Guest B", "passType": "imagine-key-pass"},
          {"visualId": "998877667870", "sku": "81058R", "displayName": "Guest C", "passType": "imagine-key-pass"},
          {"visualId": "998877667416", "sku": "81058R", "displayName": "Guest D", "passType": "imagine-key-pass"}
        ]}
        """)
        model.mergeDetectedPasses()
    }

    func testWatchTodayAddsPacificTodayAndReportsFeedback() {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        let today = ParkCalendar.todayString()

        model.watchToday()

        XCTAssertTrue(model.watchlist.contains { $0.date == today }, "Watch Today must add today's Pacific date")
        XCTAssertEqual(model.watchTodayMessage?.contains("Added today"), true, model.watchTodayMessage ?? "nil")
    }

    func testWatchTodayTwiceDoesNotDuplicateAndSaysAlreadyWatched() {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        let today = ParkCalendar.todayString()

        model.watchToday()
        model.watchToday()

        XCTAssertEqual(model.watchlist.filter { $0.date == today }.count, 1)
        XCTAssertEqual(model.watchTodayMessage?.contains("already on your watchlist"), true, model.watchTodayMessage ?? "nil")
    }

    func testSessionActiveButtonRequestOpensBrowserEveryTap() {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        model.openDisneySession()
        XCTAssertTrue(model.isBrowserPresented)
        let first = model.browserPresentationRequest

        // A second tap while the flag is already true must still ask the presenter to show the sheet.
        model.openDisneySession()
        XCTAssertTrue(model.isBrowserPresented)
        XCTAssertEqual(model.browserPresentationRequest, first + 1)
    }

    func testClearSessionResetsPassesSessionAndErrorState() async {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        signInWithPasses(model)
        XCTAssertEqual(model.passes.count, 4)
        XCTAssertTrue(model.hasActiveDisneySession)
        model.lastCheckOutcome = .failed
        model.lastCheckDetail = "Verified Pass Availability failed: HTTP 401 from availability v3 (authentication required, NSURLError -1013)."
        model.statusMessage = "Signed-in availability check failed. Public calendar remains unverified."
        model.watchToday()

        await model.clearSessionAndCookies(openSignIn: false)

        XCTAssertTrue(model.passes.isEmpty)
        XCTAssertTrue(model.session.detectedPasses.isEmpty)
        XCTAssertFalse(model.session.isSignedIn)
        XCTAssertFalse(model.hasActiveDisneySession)
        XCTAssertEqual(model.sessionActiveLabel, "Sign In")
        XCTAssertEqual(model.lastCheckOutcome, .notChecked)
        XCTAssertNil(model.lastCheckDetail)
        XCTAssertNil(model.snapshot)
        XCTAssertFalse(model.statusMessage.localizedCaseInsensitiveContains("failed"))
        XCTAssertEqual(model.watchlist.count, 1, "Clearing the session keeps the watchlist")
        XCTAssertTrue(PersistenceStore(defaults: defaults).loadPasses().isEmpty)
        XCTAssertEqual(model.settings.selectedVisualIds.count, 4, "Pass selection is kept for the next sign-in")
    }

    func testClearSessionOpensFreshSignIn() async {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        signInWithPasses(model)

        await model.clearSessionAndCookies()

        XCTAssertTrue(model.isBrowserPresented)
        XCTAssertFalse(model.hasActiveDisneySession)
    }

    func testCheckNowRunsImmediatelyAndRecordsOutcome() async {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        signInWithPasses(model)
        model.watchToday()
        let before = model.browserPresentationRequest

        await model.checkNow(reason: "pull-to-refresh")

        XCTAssertNotNil(model.lastCheckAt)
        XCTAssertNotNil(model.nextPollAt, "Check Now restarts the countdown")
        XCTAssertNotEqual(model.lastCheckOutcome, .notChecked)
        XCTAssertFalse(model.isRefreshing)
        XCTAssertEqual(model.browserPresentationRequest, before)
    }

    func testCheckNowClearsStaleBrowserFlagSoChecksAreNotSkipped() async {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        signInWithPasses(model)
        model.presentBrowser()
        XCTAssertTrue(model.isBrowserPresented)

        await model.checkNow(reason: "check-now")

        XCTAssertFalse(model.isBrowserPresented, "No Disney sheet is on screen in tests, so the stale flag is cleared")
        XCTAssertNotNil(model.lastCheckAt)
    }

    func testFailedCheckIsNotLabeledVerifiedInStatusBar() {
        let now = Date()
        let line = PollStatusFormatter.line(
            checking: false,
            dateCount: 1,
            verified: false,
            passCount: 4,
            lastCheck: now,
            nextPoll: now.addingTimeInterval(42),
            now: now,
            detail: "Check failed · Public Calendar fallback"
        )
        XCTAssertFalse(line.contains("Verified (4 passes)"), line)
        XCTAssertTrue(line.contains("Check failed"), line)
    }

    func testAuthenticationFailureDetailIsRecognized() {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        model.lastCheckOutcome = .failed
        model.lastCheckDetail = "Verified Pass Availability failed: HTTP 401 from availability v3 (authentication required, NSURLError -1013)."
        XCTAssertTrue(model.lastCheckFailedAuthentication)

        model.lastCheckDetail = "Verified Pass Availability failed on signed-in availability: The Internet connection appears to be offline."
        XCTAssertFalse(model.lastCheckFailedAuthentication)
    }

    func testClientTokenRequestUsesGET() {
        // Disney answers POST /profile-api/authentication/get-client-token/ with HTTP 405.
        let script = DisneySessionScripts.fetchAvailability(payloadJSON: "{}", v2Query: "")
        XCTAssertTrue(script.contains("get-client-token"))
        XCTAssertTrue(script.contains("method: 'GET'"))
        XCTAssertFalse(script.contains("get-client-token/', {\n                method: 'POST'"))
    }

    func testPassDeduplicationStillKeepsFourPasses() {
        let passes = [
            MagicKeyPass(visualId: "998877667868", sku: "81058R", displayName: "Imagine Key Pass", passType: "imagine-key-pass", isSelected: true),
            MagicKeyPass(visualId: "998877667869", sku: "81058R", displayName: "Imagine Key Pass", passType: "imagine-key-pass", isSelected: true),
            MagicKeyPass(visualId: "998877667870", sku: "81058R", displayName: "Imagine Key Pass", passType: "imagine-key-pass", isSelected: true),
            MagicKeyPass(visualId: "998877667416", sku: "81058R", displayName: "Imagine Key Pass", passType: "imagine-key-pass", isSelected: true),
            MagicKeyPass(visualId: "pass-7868", sku: "", displayName: "Imagine Key Pass", passType: "Imagine Key Pass", isSelected: true),
            MagicKeyPass(visualId: "pass-7869", sku: "", displayName: "Imagine Key Pass", passType: "Imagine Key Pass", isSelected: true),
            MagicKeyPass(visualId: "pass-7870", sku: "", displayName: "Imagine Key Pass", passType: "Imagine Key Pass", isSelected: true),
            MagicKeyPass(visualId: "pass-7416", sku: "", displayName: "Imagine Key Pass", passType: "Imagine Key Pass", isSelected: true)
        ]
        XCTAssertEqual(PassCaptureParser.deduplicated(passes).count, 4)
    }
}
