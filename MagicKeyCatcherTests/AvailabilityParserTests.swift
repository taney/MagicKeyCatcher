import XCTest
@testable import MagicKeyCatcher

final class AvailabilityParserTests: XCTestCase {
    func testParsesPublicCalendarArray() throws {
        let days = try AvailabilityParser.parse(json: Fixtures.publicCalendar)
        XCTAssertEqual(days.count, 3)

        let soldOut = try XCTUnwrap(days.first { $0.date == "2027-01-10" })
        XCTAssertFalse(soldOut.isAvailable(for: .either))

        let dcaOnly = try XCTUnwrap(days.first { $0.date == "2027-01-09" })
        XCTAssertTrue(dcaOnly.isAvailable(for: .californiaAdventure))
        XCTAssertFalse(dcaOnly.isAvailable(for: .disneylandPark))
        XCTAssertTrue(dcaOnly.isAvailable(for: .either))

        let both = try XCTUnwrap(days.first { $0.date == "2027-01-11" })
        XCTAssertTrue(both.isAvailable(for: .disneylandPark))
        XCTAssertTrue(both.isAvailable(for: .californiaAdventure))
    }

    func testParsesV2CalendarAvailabilitiesObject() throws {
        let days = try AvailabilityParser.parse(json: Fixtures.v2Response)
        let day = try XCTUnwrap(days.first { $0.date == "2027-02-01" })
        XCTAssertTrue(day.isAvailable(for: .disneylandPark))
        XCTAssertFalse(day.parks["DLR_CA"]?.available ?? true)
    }

    func testParsesV3SlotRows() throws {
        let days = try AvailabilityParser.parse(json: Fixtures.v3Response)
        XCTAssertEqual(days.count, 2)

        let open = try XCTUnwrap(days.first { $0.date == "2027-03-04" })
        XCTAssertTrue(open.isAvailable(for: .either))
        XCTAssertEqual(open.availableParkIds, ["DLR_CA", "DLR_DP"])

        let closed = try XCTUnwrap(days.first { $0.date == "2027-03-05" })
        XCTAssertFalse(closed.isAvailable(for: .either))
        XCTAssertEqual(closed.parks["DLR_DP"]?.fullyBooked, true)
    }
}
