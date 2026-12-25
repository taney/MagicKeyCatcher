import XCTest
@testable import MagicKeyCatcher

final class IntersectionAndWatchlistTests: XCTestCase {
    func testFourPassIntersectionRequiresEveryPass() {
        let calendars = Fixtures.fourPassCalendars()
        let selected = calendars.map(\.visualId)

        let open = AvailabilityIntersection.intersect(
            calendars: calendars,
            selectedVisualIds: selected,
            preference: .disneylandPark
        )
        let january11 = open.first { $0.date == "2027-01-11" }
        XCTAssertEqual(january11?.verifiedAvailable, true)
        XCTAssertEqual(january11?.selectedPassCount, 4)

        let january12 = open.first { $0.date == "2027-01-12" }
        XCTAssertEqual(january12?.verifiedAvailable, false, "One sold-out pass must fail the whole party")
        XCTAssertEqual(january12?.perPassAvailability["pass-4"], false)
    }

    func testEitherParkSucceedsWhenPassesShareAtLeastOnePark() {
        let calendars = [
            Fixtures.calendar(visualId: "a", date: "2027-04-01", dl: true, dca: false),
            Fixtures.calendar(visualId: "b", date: "2027-04-01", dl: true, dca: true)
        ]
        XCTAssertTrue(
            AvailabilityIntersection.verifiedAvailable(
                perPassDays: [
                    "a": calendars[0].days["2027-04-01"]!,
                    "b": calendars[1].days["2027-04-01"]!
                ],
                selectedVisualIds: ["a", "b"],
                preference: .either
            )
        )
        XCTAssertFalse(
            AvailabilityIntersection.verifiedAvailable(
                perPassDays: [
                    "a": calendars[0].days["2027-04-01"]!,
                    "b": calendars[1].days["2027-04-01"]!
                ],
                selectedVisualIds: ["a", "b"],
                preference: .californiaAdventure
            )
        )
    }

    func testPublicOpenSignedInSoldOutIsFalsePositive() throws {
        let publicDays = try AvailabilityParser.parse(json: Fixtures.publicCalendar)
        let publicOpen = try XCTUnwrap(publicDays.first { $0.date == "2027-01-11" }).isAvailable(for: .either)
        XCTAssertTrue(publicOpen)

        let signedIn = [
            Fixtures.calendar(visualId: "pass-1", date: "2027-01-11", dl: false, dca: false),
            Fixtures.calendar(visualId: "pass-2", date: "2027-01-11", dl: false, dca: false),
            Fixtures.calendar(visualId: "pass-3", date: "2027-01-11", dl: false, dca: false),
            Fixtures.calendar(visualId: "pass-4", date: "2027-01-11", dl: false, dca: false)
        ]
        let results = AvailabilityIntersection.intersect(
            calendars: signedIn,
            selectedVisualIds: signedIn.map(\.visualId),
            preference: .either,
            publicDays: publicDays
        )
        let result = try XCTUnwrap(results.first { $0.date == "2027-01-11" })
        XCTAssertEqual(result.publicCalendarAvailable, true)
        XCTAssertFalse(result.verifiedAvailable)
        XCTAssertTrue(result.isFalsePositive)
        XCTAssertTrue(AvailabilityIntersection.isFalsePositive(publicOpen: true, signedInVerifiedOpen: false))
    }

    func testPublicPreviewNeverMarksVerifiedAvailable() throws {
        let days = try AvailabilityParser.parse(json: Fixtures.publicCalendar)
        let preview = AvailabilityIntersection.publicPreview(days: days, preference: .either)
        XCTAssertTrue(preview.allSatisfy { $0.verifiedAvailable == false })
        XCTAssertTrue(preview.contains { $0.publicCalendarAvailable == true && $0.badgeTitle == "Public Calendar (Unverified)" })
    }

    func testWatchlistDateAndParkMatching() {
        let watch = WatchlistItem(date: "2027-01-11", parkPreference: .disneylandPark)
        let matching = DateAvailabilityResult(
            date: "2027-01-11",
            parkPreference: .disneylandPark,
            verifiedAvailable: true,
            publicCalendarAvailable: true,
            source: .verifiedSignedIn,
            availableParks: ["DLR_DP"],
            perPassAvailability: ["a": true],
            selectedPassCount: 1
        )
        let wrongPark = DateAvailabilityResult(
            date: "2027-01-11",
            parkPreference: .californiaAdventure,
            verifiedAvailable: true,
            publicCalendarAvailable: true,
            source: .verifiedSignedIn,
            availableParks: ["DLR_CA"],
            perPassAvailability: ["a": true],
            selectedPassCount: 1
        )
        XCTAssertTrue(WatchlistMatcher.item(watch, matches: matching))
        XCTAssertFalse(WatchlistMatcher.item(watch, matches: wrongPark))
        XCTAssertEqual(WatchlistMatcher.matchingResults(watchlist: [watch], results: [matching, wrongPark]).count, 1)
    }

    func testNewlyVerifiedIgnoresPublicCalendarFlips() {
        let previous = [WatchlistItem(date: "2027-01-11", parkPreference: .either, lastVerifiedAvailable: false, lastSource: .publicCalendarUnverified)]
        var updated = previous
        updated[0].lastVerifiedAvailable = true
        updated[0].lastSource = .publicCalendarUnverified
        XCTAssertTrue(WatchlistMatcher.newlyVerified(previous: previous, updated: updated).isEmpty)

        updated[0].lastSource = .verifiedSignedIn
        XCTAssertEqual(WatchlistMatcher.newlyVerified(previous: previous, updated: updated).count, 1)
    }
}
