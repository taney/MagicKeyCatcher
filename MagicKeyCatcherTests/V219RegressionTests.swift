import XCTest
@testable import MagicKeyCatcher

@MainActor
final class V219RegressionTests: XCTestCase {
    private func makeModel() -> (AppModel, UserDefaults, String) {
        let suite = "mkc.v219.tests.\(UUID().uuidString)"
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

    func testResetLeavesSessionSignedOutAndCheckerCannotVerify() async {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        signInWithPasses(model)
        model.lastCheckOutcome = .verified
        model.statusMessage = "Verified against 4 signed-in passes."
        model.snapshot = AvailabilitySnapshot(
            fetchedAt: Date(),
            source: .verifiedSignedIn,
            signedIn: true,
            resultsByDate: [:],
            errorMessage: nil
        )
        XCTAssertEqual(model.passes.count, 4)
        XCTAssertTrue(model.hasActiveDisneySession)

        await model.clearSessionAndCookies(openSignIn: false)

        XCTAssertTrue(model.passes.isEmpty)
        XCTAssertTrue(model.session.detectedPasses.isEmpty)
        XCTAssertFalse(model.session.isSignedIn)
        XCTAssertTrue(model.session.loginRequired)
        XCTAssertFalse(model.hasActiveDisneySession)
        XCTAssertEqual(model.sessionActiveLabel, "Sign In")
        XCTAssertNil(model.snapshot)
        XCTAssertNotEqual(model.lastCheckOutcome, .verified)
        XCTAssertTrue(PersistenceStore(defaults: defaults).loadPasses().isEmpty)

        // A leftover scan must not restore the old party or a verified check.
        model.session.ingestDetectionJSON("""
        {"signedIn": true, "loginRequired": false, "loginPage": false, "pageURL": "https://disneyland.disney.go.com/entry-reservation/add/select-party", "passes": [
          {"visualId": "998877667868", "sku": "81058R", "displayName": "Guest A", "passType": "imagine-key-pass"}
        ]}
        """)
        model.mergeDetectedPasses()
        await model.refresh(reason: "poll")
        await model.checkNow(reason: "check-now")

        XCTAssertTrue(model.passes.isEmpty, "Passes returned after reset: \(model.passes.map(\.visualId))")
        XCTAssertFalse(model.hasActiveDisneySession)
        XCTAssertNotEqual(model.lastCheckOutcome, .verified)
        XCTAssertFalse(model.statusMessage.localizedCaseInsensitiveContains("Verified against"))
    }

    func testResetOpensSignInAndDoesNotResumeChecks() async {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        signInWithPasses(model)

        await model.clearSessionAndCookies()

        XCTAssertTrue(model.isBrowserPresented)
        XCTAssertNil(model.bookingDate)
        XCTAssertFalse(model.hasActiveDisneySession)
        XCTAssertTrue(model.session.expectsFreshSignIn)
    }

    func testClosingQuickBookClearsTheJumpAndDoesNotRestoreTheSheet() {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        model.presentBrowser(bookingDate: "2027-01-04")
        let generation = model.currentQuickBookGeneration
        XCTAssertTrue(model.quickBookStillPresented(generation: generation))

        model.dismissBrowserFromUser()
        model.handleBrowserDismissedByUser()

        XCTAssertFalse(model.isBrowserPresented)
        XCTAssertNil(model.bookingDate)
        XCTAssertFalse(model.quickBookStillPresented(generation: generation))
    }

    func testDoneDismissesQuickBookBeforeALateJumpCanReopenIt() async {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        model.presentBrowser(bookingDate: "2027-01-04")

        await model.finishBrowserSession()

        XCTAssertFalse(model.isBrowserPresented)
        XCTAssertNil(model.bookingDate)
    }

    func testBlockedOrStaleDateDoesNotOfferBook() throws {
        let blocked = DayAvailability(
            date: "2027-01-04",
            parks: [
                "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: false, blocked: true, fullyBooked: false),
                "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: false, blocked: true, fullyBooked: false)
            ]
        )
        let staleAvailable = DateAvailabilityResult(
            date: "2027-01-04",
            parkPreference: .either,
            verifiedAvailable: true,
            publicCalendarAvailable: false,
            source: .verifiedSignedIn,
            availableParks: ["DLR_DP", "DLR_CA"],
            perPassAvailability: [:],
            selectedPassCount: 4,
            isStale: true
        )
        let freshAvailable = DateAvailabilityResult(
            date: "2027-01-04",
            parkPreference: .either,
            verifiedAvailable: true,
            publicCalendarAvailable: true,
            source: .verifiedSignedIn,
            availableParks: ["DLR_DP", "DLR_CA"],
            perPassAvailability: [:],
            selectedPassCount: 4,
            isStale: false
        )

        XCTAssertFalse(CalendarAvailability.canBook(date: "2027-01-04", day: blocked, preference: .either, result: freshAvailable))
        XCTAssertFalse(CalendarAvailability.canBook(date: "2027-01-04", day: blocked, preference: .either, result: staleAvailable))
        XCTAssertEqual(
            CalendarAvailability.kind(date: "2027-01-04", day: blocked, preference: .either, verified: freshAvailable, loading: false, today: "2026-12-23"),
            .blockedOut
        )

        let soldOutJSON = """
        {"date":"2027-01-04","availability":"cms-key-no-availability","facilities":[
          {"facilityName":"DLR_CA","available":false,"blocked":false,"fullyBooked":true},
          {"facilityName":"DLR_DP","available":false,"blocked":false,"fullyBooked":true}
        ]}
        """
        let parsed = try AvailabilityParser.parse(json: soldOutJSON)
        let day = try XCTUnwrap(parsed.first)
        XCTAssertFalse(day.isAvailable(for: .either))
        XCTAssertFalse(day.isAvailable(for: .disneylandPark))
        XCTAssertFalse(CalendarAvailability.canBook(date: day.date, day: day, preference: .either, result: staleAvailable))
    }

    func testBlockedSlotReasonIsNotAvailable() throws {
        let json = """
        {"availabilities":[
          {"date":"2027-01-04","facilityId":"DLR_DP","slots":[{"available":false,"blocked":false,"unavailableReason":"BLOCKED"}]},
          {"date":"2027-01-04","facilityId":"DLR_CA","slots":[{"available":true,"blocked":false,"unavailableReason":"NONE"}]}
        ]}
        """
        let day = try XCTUnwrap(try AvailabilityParser.parse(json: json).first)
        XCTAssertEqual(day.parks["DLR_DP"]?.blocked, true)
        XCTAssertFalse(day.isAvailable(for: .disneylandPark))
        XCTAssertTrue(day.isAvailable(for: .californiaAdventure))
    }
}
