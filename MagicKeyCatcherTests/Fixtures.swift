import Foundation
@testable import MagicKeyCatcher

enum Fixtures {
    static let publicCalendar = """
    [{
      "calendar-availabilities": [
        {
          "date": "2027-01-09",
          "availability": "cms-key-at-least-one-availability",
          "facilities": [
            {"facilityName": "DLR_CA", "available": true, "blocked": false, "fullyBooked": false},
            {"facilityName": "DLR_DP", "available": false, "blocked": false, "fullyBooked": true}
          ]
        },
        {
          "date": "2027-01-10",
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
        }
      ]
    }]
    """

    static let v2Response = """
    {
      "calendar-availabilities": [
        {
          "date": "2027-02-01",
          "availability": "cms-key-at-least-one-availability",
          "facilities": [
            {"facilityName": "DLR_DP", "available": true, "blocked": false, "fullyBooked": false},
            {"facilityName": "DLR_CA", "available": false, "blocked": false, "fullyBooked": true}
          ]
        }
      ]
    }
    """

    static let v3Response = """
    {
      "availabilities": [
        {
          "date": "2027-03-04",
          "facilityId": "DLR_DP",
          "slots": [{"name": "DAILY", "available": true, "blocked": false, "unavailableReason": "NONE"}]
        },
        {
          "date": "2027-03-04",
          "facilityId": "DLR_CA",
          "slots": [{"name": "DAILY", "available": true, "blocked": false, "unavailableReason": "NONE"}]
        },
        {
          "date": "2027-03-05",
          "facilityId": "DLR_DP",
          "slots": [{"name": "DAILY", "available": false, "blocked": false, "unavailableReason": "NO_INV"}]
        },
        {
          "date": "2027-03-05",
          "facilityId": "DLR_CA",
          "slots": [{"name": "DAILY", "available": false, "blocked": false, "unavailableReason": "EXCEED_SOFT_LIMIT"}]
        }
      ]
    }
    """

    static func calendar(visualId: String, date: String, dl: Bool, dca: Bool) -> PassCalendar {
        let day = DayAvailability(
            date: date,
            parks: [
                "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: dl, blocked: false, fullyBooked: !dl),
                "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: dca, blocked: false, fullyBooked: !dca)
            ]
        )
        return PassCalendar(visualId: visualId, sku: "SKU", days: [date: day])
    }

    static func fourPassCalendars() -> [PassCalendar] {
        let sharedOpen = { (id: String) -> PassCalendar in
            let day11 = DayAvailability(
                date: "2027-01-11",
                parks: [
                    "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: true, blocked: false, fullyBooked: false),
                    "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: true, blocked: false, fullyBooked: false)
                ]
            )
            let day12Open = id != "pass-4"
            let day12 = DayAvailability(
                date: "2027-01-12",
                parks: [
                    "DLR_DP": ParkDayStatus(parkId: "DLR_DP", available: day12Open, blocked: false, fullyBooked: !day12Open),
                    "DLR_CA": ParkDayStatus(parkId: "DLR_CA", available: true, blocked: false, fullyBooked: false)
                ]
            )
            return PassCalendar(visualId: id, sku: "SKU", days: ["2027-01-11": day11, "2027-01-12": day12])
        }
        return ["pass-1", "pass-2", "pass-3", "pass-4"].map(sharedOpen)
    }
}
