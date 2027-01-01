import XCTest
@testable import MagicKeyCatcher

final class V214CalendarAndBookTests: XCTestCase {
    /// Recorded from the public Imagine Key calendar response shape: facilityName
    /// DLR_DP / DLR_CA. January 4 is sold out on that public calendar. The signed-in
    /// party check can still verify both parks, and each filter must agree.
    private let recordedPublicJanuary = """
    [{
      "calendar-availabilities": [
        {
          "date": "2027-01-04",
          "availability": "cms-key-no-availability",
          "facilities": [
            {"facilityName": "DLR_CA", "available": false, "blocked": false, "fullyBooked": true},
            {"facilityName": "DLR_DP", "available": false, "blocked": false, "fullyBooked": true}
          ]
        },
        {
          "date": "2027-01-11",
          "availability": "cms-key-all-availability",
          "facilities": [
            {"facilityName": "DLR_CA", "available": true, "blocked": false, "fullyBooked": false},
            {"facilityName": "DLR_DP", "available": true, "blocked": false, "fullyBooked": false}
          ]
        },
        {
          "date": "2027-01-09",
          "availability": "cms-key-at-least-one-availability",
          "facilities": [
            {"facilityName": "DLR_CA", "available": true, "blocked": false, "fullyBooked": false},
            {"facilityName": "DLR_DP", "available": false, "blocked": false, "fullyBooked": true}
          ]
        }
      ]
    }]
    """

    func testEitherBothMeansEachSingleParkIsAvailable() throws {
        let publicDays = try AvailabilityParser.parse(json: recordedPublicJanuary)
        let january4Public = try XCTUnwrap(publicDays.first { $0.date == "2027-01-04" })
        XCTAssertFalse(january4Public.isAvailable(for: .disneylandPark))
        XCTAssertFalse(january4Public.isAvailable(for: .californiaAdventure))

        let verifiedBoth = DateAvailabilityResult(
            date: "2027-01-04",
            parkPreference: .either,
            verifiedAvailable: true,
            publicCalendarAvailable: false,
            source: .verifiedSignedIn,
            availableParks: ["DLR_CA", "DLR_DP"],
            perPassAvailability: ["pass-a": true, "pass-b": true, "pass-c": true, "pass-d": true],
            selectedPassCount: 4
        )

        XCTAssertEqual(
            CalendarAvailability.kind(date: "2027-01-04", day: january4Public, preference: .either, verified: verifiedBoth, loading: false, today: "2027-01-01"),
            .available(parks: .both)
        )
        XCTAssertEqual(
            CalendarAvailability.kind(date: "2027-01-04", day: january4Public, preference: .disneylandPark, verified: verifiedBoth, loading: false, today: "2027-01-01"),
            .available(parks: .disneyland)
        )
        XCTAssertEqual(
            CalendarAvailability.kind(date: "2027-01-04", day: january4Public, preference: .californiaAdventure, verified: verifiedBoth, loading: false, today: "2027-01-01"),
            .available(parks: .californiaAdventure)
        )
    }

    func testRecordedPublicCalendarAgreesAcrossParkFilters() throws {
        let days = try AvailabilityParser.parse(json: recordedPublicJanuary)
        let both = try XCTUnwrap(days.first { $0.date == "2027-01-11" })
        let dcaOnly = try XCTUnwrap(days.first { $0.date == "2027-01-09" })

        XCTAssertEqual(
            CalendarAvailability.kind(date: both.date, day: both, preference: .either, verified: nil, loading: false, today: "2027-01-01"),
            .available(parks: .both)
        )
        XCTAssertEqual(
            CalendarAvailability.kind(date: both.date, day: both, preference: .disneylandPark, verified: nil, loading: false, today: "2027-01-01"),
            .available(parks: .disneyland)
        )
        XCTAssertEqual(
            CalendarAvailability.kind(date: both.date, day: both, preference: .californiaAdventure, verified: nil, loading: false, today: "2027-01-01"),
            .available(parks: .californiaAdventure)
        )
        XCTAssertEqual(
            CalendarAvailability.kind(date: dcaOnly.date, day: dcaOnly, preference: .disneylandPark, verified: nil, loading: false, today: "2027-01-01"),
            .soldOut
        )
        XCTAssertEqual(
            CalendarAvailability.kind(date: dcaOnly.date, day: dcaOnly, preference: .californiaAdventure, verified: nil, loading: false, today: "2027-01-01"),
            .available(parks: .californiaAdventure)
        )
    }

    func testQuickBookScriptSearchesShadowRootsAndRetriesSlowPartyPages() {
        let script = DisneySessionScripts.quickBook(
            visualIdsJSON: "[\"pass-1001\",\"pass-1002\",\"pass-1003\",\"pass-1004\"]",
            date: "2027-01-04"
        )
        XCTAssertTrue(script.contains("shadowRoot"))
        XCTAssertTrue(script.contains("com-checkbox"))
        XCTAssertTrue(script.contains("attempt < 16"))
        XCTAssertTrue(script.contains("MAX_DEPTH"))
        XCTAssertFalse(script.contains("querySelectorAll('*')"))
        XCTAssertTrue(script.contains("matchesPass"))
    }
}
