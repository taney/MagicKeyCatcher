import XCTest
@testable import MagicKeyCatcher

final class CalendarAndThemeTests: XCTestCase {
    func testCalendarStatesRespectParkFilterAndBlockouts() throws {
        let days = try AvailabilityParser.parse(json: Fixtures.publicCalendar)
        let dcaOnly = try XCTUnwrap(days.first { $0.date == "2027-01-09" })
        let soldOut = try XCTUnwrap(days.first { $0.date == "2027-01-10" })
        let both = try XCTUnwrap(days.first { $0.date == "2027-01-11" })
        let blocked = DayAvailability(
            date: "2027-01-12",
            parks: [
                "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: false, blocked: true, fullyBooked: false),
                "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: false, blocked: true, fullyBooked: false)
            ]
        )

        XCTAssertEqual(
            CalendarAvailability.kind(date: dcaOnly.date, day: dcaOnly, preference: .either, verified: nil, loading: false, today: "2026-12-23"),
            .available(parks: .californiaAdventure)
        )
        XCTAssertEqual(
            CalendarAvailability.kind(date: dcaOnly.date, day: dcaOnly, preference: .disneylandPark, verified: nil, loading: false, today: "2026-12-23"),
            .soldOut
        )
        XCTAssertEqual(
            CalendarAvailability.kind(date: both.date, day: both, preference: .either, verified: nil, loading: false, today: "2026-12-23"),
            .available(parks: .both)
        )
        XCTAssertEqual(
            CalendarAvailability.kind(date: soldOut.date, day: soldOut, preference: .either, verified: nil, loading: false, today: "2026-12-23"),
            .soldOut
        )
        XCTAssertEqual(
            CalendarAvailability.kind(date: blocked.date, day: blocked, preference: .either, verified: nil, loading: false, today: "2026-12-23"),
            .blockedOut
        )
        XCTAssertEqual(
            CalendarAvailability.kind(date: "2026-12-01", day: both, preference: .either, verified: nil, loading: false, today: "2026-12-23"),
            .past
        )
    }

    func testThemeDefaultsToCastleNightAndPersistsSelection() {
        let suite = "mkc.theme.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)

        XCTAssertEqual(ParkTheme.stored(in: defaults), .castleNight)
        ParkTheme.tomorrowland.persist(in: defaults)
        XCTAssertEqual(ParkTheme.stored(in: defaults), .tomorrowland)
        XCTAssertEqual(ParkTheme.default, .castleNight)
        defaults.removePersistentDomain(forName: suite)
    }
}
