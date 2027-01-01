import XCTest
@testable import MagicKeyCatcher

final class V215RegressionTests: XCTestCase {
    func testHTTPZeroDoesNotCountAsVerified() throws {
        let days = try AvailabilityParser.parse(json: Fixtures.v2Response)
        XCTAssertFalse(VerifiedAvailabilityGate.accepts(status: 0, days: days))
        XCTAssertFalse(VerifiedAvailabilityGate.accepts(status: 401, days: days))
        XCTAssertTrue(VerifiedAvailabilityGate.accepts(status: 200, days: days))
        XCTAssertFalse(VerifiedAvailabilityGate.accepts(status: 200, days: []))
    }

    func testDisneylandFilterShowsDLAndCaliforniaAdventureShowsDCA() throws {
        let party = ["pass-a", "pass-b", "pass-c", "pass-d"].map { id in
            PassCalendar(
                visualId: id,
                sku: "81058R",
                days: [
                    "2027-01-05": DayAvailability(date: "2027-01-05", parks: [
                        "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: true, blocked: false, fullyBooked: false),
                        "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: false, blocked: false, fullyBooked: true)
                    ]),
                    "2027-01-11": DayAvailability(date: "2027-01-11", parks: [
                        "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: false, blocked: false, fullyBooked: true),
                        "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: true, blocked: false, fullyBooked: false)
                    ]),
                    "2027-01-12": DayAvailability(date: "2027-01-12", parks: [
                        "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: true, blocked: false, fullyBooked: false),
                        "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: true, blocked: false, fullyBooked: false)
                    ])
                ]
            )
        }
        var stored: [String: DateAvailabilityResult] = [:]
        for preference in ParkPreference.allCases {
            let results = AvailabilityIntersection.intersect(
                calendars: party,
                selectedVisualIds: party.map(\.visualId),
                preference: preference
            )
            for result in results {
                stored["\(result.date)|\(preference.rawValue)"] = result
            }
        }

        let dlOnly = try XCTUnwrap(CalendarAvailability.verifiedResult(day: "2027-01-05", park: .disneylandPark, results: stored))
        let dcaOnDLDay = try XCTUnwrap(CalendarAvailability.verifiedResult(day: "2027-01-05", park: .californiaAdventure, results: stored))
        XCTAssertEqual(dlOnly.parkPreference, .disneylandPark)
        XCTAssertTrue(dlOnly.verifiedAvailable)
        XCTAssertFalse(dcaOnDLDay.verifiedAvailable)
        XCTAssertEqual(
            CalendarAvailability.kind(date: "2027-01-05", day: nil, preference: .disneylandPark, verified: dlOnly, loading: false, today: "2027-01-01"),
            .notChecked
        )

        let publicDLDay = DayAvailability(date: "2027-01-05", parks: [
            "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: false, blocked: false, fullyBooked: true),
            "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: false, blocked: false, fullyBooked: true)
        ])
        XCTAssertEqual(
            CalendarAvailability.kind(date: "2027-01-05", day: publicDLDay, preference: .disneylandPark, verified: dlOnly, loading: false, today: "2027-01-01"),
            .available(parks: .disneyland)
        )
        XCTAssertEqual(
            CalendarAvailability.kind(date: "2027-01-05", day: publicDLDay, preference: .californiaAdventure, verified: dcaOnDLDay, loading: false, today: "2027-01-01"),
            .soldOut
        )

        let dcaOnly = try XCTUnwrap(CalendarAvailability.verifiedResult(day: "2027-01-11", park: .californiaAdventure, results: stored))
        let dlOnDCADay = try XCTUnwrap(CalendarAvailability.verifiedResult(day: "2027-01-11", park: .disneylandPark, results: stored))
        XCTAssertEqual(dcaOnly.parkPreference, .californiaAdventure)
        XCTAssertTrue(dcaOnly.verifiedAvailable)
        XCTAssertFalse(dlOnDCADay.verifiedAvailable)
        XCTAssertEqual(
            CalendarAvailability.kind(date: "2027-01-11", day: publicDLDay, preference: .californiaAdventure, verified: dcaOnly, loading: false, today: "2027-01-01"),
            .available(parks: .californiaAdventure)
        )
        XCTAssertEqual(
            CalendarAvailability.kind(date: "2027-01-11", day: publicDLDay, preference: .disneylandPark, verified: dlOnDCADay, loading: false, today: "2027-01-01"),
            .soldOut
        )

        let bothDL = try XCTUnwrap(CalendarAvailability.verifiedResult(day: "2027-01-12", park: .disneylandPark, results: stored))
        let bothDCA = try XCTUnwrap(CalendarAvailability.verifiedResult(day: "2027-01-12", park: .californiaAdventure, results: stored))
        let bothEither = try XCTUnwrap(CalendarAvailability.verifiedResult(day: "2027-01-12", park: .either, results: stored))
        XCTAssertEqual(
            CalendarAvailability.kind(date: "2027-01-12", day: publicDLDay, preference: .disneylandPark, verified: bothDL, loading: false, today: "2027-01-01"),
            .available(parks: .disneyland)
        )
        XCTAssertEqual(
            CalendarAvailability.kind(date: "2027-01-12", day: publicDLDay, preference: .californiaAdventure, verified: bothDCA, loading: false, today: "2027-01-01"),
            .available(parks: .californiaAdventure)
        )
        XCTAssertEqual(
            CalendarAvailability.kind(date: "2027-01-12", day: publicDLDay, preference: .either, verified: bothEither, loading: false, today: "2027-01-01"),
            .available(parks: .both)
        )

        // A Disneyland lookup must not return the California Adventure record.
        XCTAssertNil(CalendarAvailability.verifiedResult(day: "2027-01-12", park: .disneylandPark, results: [
            "2027-01-12|DLR_CA": bothDCA
        ]))
    }

    func testAvailabilityScriptUsesDisneyOriginTokenAndQuery() {
        let script = DisneySessionScripts.fetchAvailability(
            payloadJSON: "{\"products\":[{\"sku\":\"81058R\",\"quantity\":4}],\"visualIds\":[\"pass-a\"]}",
            v2Query: "start-date=2027-01-04&end-date=2027-01-05&sku=81058R&visual-ids=pass-a"
        )
        XCTAssertTrue(script.contains("disneyland.disney.go.com"))
        XCTAssertTrue(script.contains("XMLHttpRequest"))
        XCTAssertTrue(script.contains("BEARER"))
        XCTAssertTrue(script.contains("x-conversation-id"))
        XCTAssertTrue(script.contains("pep_jwt_token"))
        XCTAssertTrue(script.contains("visual-ids=pass-a"))
        XCTAssertTrue(script.contains("WrongOrigin"))
        XCTAssertTrue(script.contains("get-client-token"))
        XCTAssertFalse(script.contains("availabilitiesStartDate"))
    }

    func testQuickBookScriptIsBoundedAndFixtureKeepsPassesInShadowRoots() {
        let script = DisneySessionScripts.quickBook(
            visualIdsJSON: "[\"pass-1111\",\"pass-2222\",\"pass-3333\",\"pass-4444\"]",
            date: "2027-01-05"
        )
        XCTAssertTrue(Fixtures.createYourPartyShadowHTML.contains("shadowrootmode"))
        XCTAssertTrue(Fixtures.createYourPartyShadowHTML.contains("Imagine Key Pass (1111)"))
        XCTAssertTrue(Fixtures.createYourPartyShadowHTML.contains("Cassidy Imagine Key Pass (4444)"))
        XCTAssertEqual(Fixtures.createYourPartyShadowHTML.components(separatedBy: "<com-park-pass>").count - 1, 4)
        XCTAssertTrue(script.contains("MAX_NODES"))
        XCTAssertTrue(script.contains("MAX_DEPTH"))
        XCTAssertTrue(script.contains("shadowRoot"))
        XCTAssertFalse(script.contains("querySelectorAll('*')"))
        XCTAssertFalse(script.contains("MutationObserver"))
        XCTAssertTrue(script.contains("steps"))
    }
}
