import XCTest
@testable import MagicKeyCatcher

@MainActor
final class V210RegressionTests: XCTestCase {
    private func makeModel() -> (AppModel, UserDefaults, String) {
        let suite = "mkc.v210.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let model = AppModel(store: PersistenceStore(defaults: defaults), liveSession: false, activityLog: ActivityLog(defaults: defaults))
        return (model, defaults, suite)
    }

    private func signInWithPasses(_ model: AppModel) {
        model.session.ingestDetectionJSON("""
        {"signedIn": true, "loginRequired": false, "loginPage": false, "pageURL": "https://disneyland.disney.go.com/entry-reservation/add/select-party", "passes": [
          {"visualId": "pass-a", "sku": "81058R", "displayName": "Guest A", "passType": "imagine-key-pass"},
          {"visualId": "pass-b", "sku": "81058R", "displayName": "Guest B", "passType": "imagine-key-pass"},
          {"visualId": "pass-c", "sku": "81058R", "displayName": "Guest C", "passType": "imagine-key-pass"},
          {"visualId": "pass-d", "sku": "81058R", "displayName": "Guest D", "passType": "imagine-key-pass"}
        ]}
        """)
        model.mergeDetectedPasses()
    }

    private func partyCalendars(for passes: [MagicKeyPass], date: String, available: Bool) -> [PassCalendar] {
        PartyAvailability.calendars(
            from: [
                DayAvailability(
                    date: date,
                    parks: [
                        "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: available, blocked: false, fullyBooked: !available),
                        "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: available, blocked: false, fullyBooked: !available)
                    ]
                )
            ],
            passes: passes
        )
    }

    func testResetKeepsPassSelectionAndDoesNotRestoreSignedInState() async {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        signInWithPasses(model)
        model.setPassSelected("pass-d", isSelected: false)
        XCTAssertEqual(model.selectedPasses.map(\.visualId), ["pass-a", "pass-b", "pass-c"])

        await model.clearSessionAndCookies(openSignIn: false)

        XCTAssertTrue(model.passes.isEmpty)
        XCTAssertFalse(model.hasActiveDisneySession)
        XCTAssertEqual(model.sessionActiveLabel, "Sign In")
        XCTAssertEqual(Set(model.settings.selectedVisualIds), Set(["pass-a", "pass-b", "pass-c"]))
        XCTAssertFalse(model.settings.selectAllPasses)

        model.presentBrowser()
        signInWithPasses(model)
        XCTAssertEqual(model.selectedPasses.map(\.visualId).sorted(), ["pass-a", "pass-b", "pass-c"])
        XCTAssertEqual(model.passes.first { $0.visualId == "pass-d" }?.isSelected, false)
    }

    func testStaleCheckAfterResetIsDiscardedAndEmptyPartyIsNotVerified() async {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        signInWithPasses(model)
        model.addWatch(date: "2027-01-04", park: .either)
        model.session.availabilityFetchOverride = { passes, _, _ in
            try await Task.sleep(nanoseconds: 250_000_000)
            return PartyAvailability.calendars(
                from: [
                    DayAvailability(
                        date: "2027-01-04",
                        parks: [
                            "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: true, blocked: false, fullyBooked: false),
                            "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: true, blocked: false, fullyBooked: false)
                        ]
                    )
                ],
                passes: passes
            )
        }

        async let check: Void = model.checkNow(reason: "foreground")
        try? await Task.sleep(nanoseconds: 50_000_000)
        await model.clearSessionAndCookies(openSignIn: false)
        await check

        XCTAssertNotEqual(model.lastCheckOutcome, .verified)
        XCTAssertFalse(model.pollDetail.contains("Verified (0 passes)"), model.pollDetail)
        XCTAssertTrue(model.passes.isEmpty)
        XCTAssertNotEqual(model.watchlist.first?.lastVerifiedAvailable, true)
    }

    func testDeselectingAllPassesDoesNotCheckTheWholeParty() async {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        signInWithPasses(model)
        model.selectAllPasses(false)
        XCTAssertTrue(model.selectedPasses.isEmpty)
        XCTAssertTrue(model.needsPassSelection)

        var fetchedCount = 0
        model.session.availabilityFetchOverride = { passes, _, _ in
            fetchedCount = passes.count
            return []
        }
        await model.checkNow(reason: "check-now")

        XCTAssertEqual(fetchedCount, 0)
        XCTAssertNotEqual(model.lastCheckOutcome, .verified)
        XCTAssertEqual(model.pollDetail, "No passes selected")
    }

    func testPartyRequestAsksForEverySelectedPassTogether() {
        let passes = [
            MagicKeyPass(visualId: "pass-a", sku: "81058R", displayName: "Guest A", passType: "imagine-key-pass", isSelected: true),
            MagicKeyPass(visualId: "pass-b", sku: "81058R", displayName: "Guest B", passType: "imagine-key-pass", isSelected: true),
            MagicKeyPass(visualId: "pass-c", sku: "81058R", displayName: "Guest C", passType: "imagine-key-pass", isSelected: true),
            MagicKeyPass(visualId: "pass-d", sku: "81058R", displayName: "Guest D", passType: "imagine-key-pass", isSelected: true)
        ]
        let payload = AvailabilityRequestFactory.v3Payload(passes: passes, startDate: "2027-01-04", endDate: "2027-01-04")
        XCTAssertEqual(payload["visualIds"] as? [String], ["pass-a", "pass-b", "pass-c", "pass-d"])
        let products = payload["products"] as? [[String: Any]]
        XCTAssertEqual(products?.first?["quantity"] as? Int, 4)
        let query = AvailabilityRequestFactory.v2Query(passes: passes, startDate: "2027-01-04", endDate: "2027-01-04")
        XCTAssertTrue(query.contains("visual-ids=pass-a"))
        XCTAssertTrue(query.contains("visual-ids=pass-d"))
        XCTAssertTrue(query.contains("start-date=2027-01-04"))
        XCTAssertFalse(query.contains("availabilitiesStartDate"))
    }

    func testEitherParkRequiresOneCommonParkForTheWholeParty() {
        let calendars = [
            Fixtures.calendar(visualId: "a", date: "2027-04-02", dl: true, dca: false),
            Fixtures.calendar(visualId: "b", date: "2027-04-02", dl: false, dca: true)
        ]
        XCTAssertFalse(
            AvailabilityIntersection.verifiedAvailable(
                perPassDays: [
                    "a": calendars[0].days["2027-04-02"]!,
                    "b": calendars[1].days["2027-04-02"]!
                ],
                selectedVisualIds: ["a", "b"],
                preference: .either
            ),
            "Either Park must be the same park for every selected pass"
        )
    }

    func testChangingSelectionInvalidatesPreviousVerifiedResults() async {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        signInWithPasses(model)
        model.addWatch(date: "2027-01-04", park: .either)
        model.session.availabilityFetchOverride = { passes, _, _ in
            PartyAvailability.calendars(
                from: [
                    DayAvailability(
                        date: "2027-01-04",
                        parks: [
                            "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: true, blocked: false, fullyBooked: false),
                            "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: true, blocked: false, fullyBooked: false)
                        ]
                    )
                ],
                passes: passes
            )
        }
        let started = Date()
        await model.checkNow(reason: "check-now")
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "A verified check must not wait on notification delivery")
        XCTAssertEqual(model.lastCheckOutcome, .verified, model.lastCheckDetail ?? "nil")

        model.setPassSelected("pass-d", isSelected: false)
        XCTAssertNil(model.snapshot)
        XCTAssertEqual(model.lastCheckOutcome, .notChecked)
        XCTAssertTrue(model.watchlist.first?.lastResultStale == true)
    }

    func testLaunchRestoresLastVerifiedResultAndTime() async {
        let suite = "mkc.v210.relaunch.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = PersistenceStore(defaults: defaults)
        var item = WatchlistItem(date: "2027-01-04", parkPreference: .either)
        item.lastCheckedAt = Date(timeIntervalSince1970: 1_800_000_000)
        item.lastSource = .verifiedSignedIn
        item.lastVerifiedAvailable = true
        item.lastSelectedPassCount = 4
        store.saveWatchlist([item])
        store.saveLastCheck(
            LastCheckRecord(
                checkedAt: item.lastCheckedAt,
                outcome: CheckOutcome.verified.rawValue,
                detail: "Verified against 4 signed-in passes",
                statusMessage: "Verified against 4 signed-in passes.",
                pollDetail: "Verified (4 passes)",
                snapshot: nil
            )
        )

        let model = AppModel(store: store, liveSession: false, activityLog: ActivityLog(defaults: defaults))
        XCTAssertEqual(model.lastCheckOutcome, .verified)
        XCTAssertEqual(model.lastCheckAt, item.lastCheckedAt)
        let restored = model.result(for: "2027-01-04", park: .either)
        XCTAssertEqual(restored?.badgeTitle, "Verified Available")
        XCTAssertEqual(restored?.verifiedAvailable, true)
        defaults.removePersistentDomain(forName: suite)
    }

    func testFailedCheckKeepsLastVerifiedResultMarkedStale() async {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        signInWithPasses(model)
        model.addWatch(date: "2027-01-04", park: .either)
        model.session.availabilityFetchOverride = { passes, _, _ in
            PartyAvailability.calendars(
                from: [
                    DayAvailability(
                        date: "2027-01-04",
                        parks: [
                            "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: true, blocked: false, fullyBooked: false),
                            "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: true, blocked: false, fullyBooked: false)
                        ]
                    )
                ],
                passes: passes
            )
        }
        await model.checkNow(reason: "check-now")
        XCTAssertEqual(model.watchlist.first?.lastVerifiedAvailable, true)

        model.session.availabilityFetchOverride = { _, _, _ in
            throw AvailabilityCheckError.authenticationRequired(endpoint: "availability v2", status: 401)
        }
        await model.checkNow(reason: "check-now")

        XCTAssertEqual(model.lastCheckOutcome, .failed)
        XCTAssertEqual(model.sessionActiveLabel, "Session expired")
        XCTAssertFalse(model.hasActiveDisneySession)
        XCTAssertEqual(model.watchlist.first?.lastVerifiedAvailable, true)
        XCTAssertEqual(model.watchlist.first?.lastResultStale, true)
        XCTAssertEqual(model.result(for: "2027-01-04", park: .either)?.isStale, true)
        XCTAssertTrue(WatchlistMatcher.newlyVerified(previous: model.watchlist, updated: model.watchlist).isEmpty)
    }

    func testFailedCheckDoesNotResetAlertHistory() {
        let previous = [
            WatchlistItem(
                date: "2027-01-04",
                parkPreference: .either,
                lastVerifiedAvailable: true,
                lastCheckedAt: Date(),
                lastSource: .verifiedSignedIn,
                lastResultStale: true
            )
        ]
        XCTAssertTrue(WatchlistMatcher.newlyVerified(previous: previous, updated: previous).isEmpty)
    }

    func testTimeoutHelperFailsFast() async {
        do {
            _ = try await AsyncTimeout.run(seconds: 0.2, label: "unit") {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                return true
            }
            XCTFail("Expected timeout")
        } catch let error as AsyncTimeout.TimedOut {
            XCTAssertEqual(error.label, "unit")
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testDiagnosticLogOmitsSecretsAndIncludesRequiredFields() {
        let line = AvailabilityDiagnostic(
            endpoint: "availability v2 via Disney session",
            status: 401,
            tokenSource: .clientToken,
            date: "2027-01-04"
        ).redactedLogLine(appVersion: "2.1.0", build: "29")
        XCTAssertTrue(line.contains("endpoint availability v2 via Disney session"))
        XCTAssertTrue(line.contains("HTTP 401"))
        XCTAssertTrue(line.contains("tokenSource client-token"))
        XCTAssertTrue(line.contains("path n/a"))
        XCTAssertTrue(line.contains("bytes 0"))
        XCTAssertTrue(line.contains("app 2.1.0 (29)"))
        XCTAssertTrue(line.contains("date 2027-01-04"))
        XCTAssertFalse(line.localizedCaseInsensitiveContains("bearer"))
        XCTAssertEqual(LogRedactor.redact("Authorization: Bearer secret-token").contains("secret-token"), false)
    }

    func testQuickBookScriptOnlyTicksSelectedPasses() {
        let script = DisneySessionScripts.quickBook(visualIdsJSON: "[\"pass-a\"]", date: "2027-01-04")
        XCTAssertTrue(script.contains("if (!match) { return; }"))
        XCTAssertTrue(script.contains("if (!checked(box)) { box.click(); }"))
        XCTAssertFalse(script.contains("looksLikePass"))
        XCTAssertTrue(script.contains("The party page did not finish loading"))
        XCTAssertTrue(script.contains("shadowRoot"))
        XCTAssertTrue(script.contains("com-checkbox"))
    }

    func testClientTokenGETPathIsUnchanged() {
        let script = DisneySessionScripts.fetchAvailability(payloadJSON: "{}", v2Query: "")
        XCTAssertTrue(script.contains("method: 'GET'"))
        XCTAssertTrue(script.contains("get-client-token"))
        XCTAssertTrue(script.contains("XMLHttpRequest"))
    }

    func testPublicCalendarProductTypeFollowsImagineKeyPass() {
        let (model, defaults, suite) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        signInWithPasses(model)
        XCTAssertEqual(model.calendarProductType, "imagine-key-pass")
        XCTAssertEqual(model.settings.publicCalendarProductType, "inspire-key-pass")
    }

    func testEmptyPartyIsNeverVerifiedAvailable() {
        XCTAssertFalse(
            AvailabilityIntersection.verifiedAvailable(
                perPassDays: [:],
                selectedVisualIds: [],
                preference: .either
            )
        )
        XCTAssertTrue(
            AvailabilityIntersection.intersect(
                calendars: Fixtures.fourPassCalendars(),
                selectedVisualIds: [],
                preference: .either
            ).allSatisfy { $0.verifiedAvailable == false }
        )
    }
}
